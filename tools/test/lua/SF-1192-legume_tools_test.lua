-- SF-1192-legume_tools_test.lua
--
-- #1192 (soybean and pea fix their own nitrogen): the player tools that judge N need treat
-- N as met at any point where soybean or pea stands. "Stands" is NExempt.isStanding (growth
-- state 2 to the last harvest-ready state), read with the fruit and the growth state the
-- engine gives at the tool's OWN point, never the field centre:
--   S  Smart Sensor (HookManager installSectionControlHook): an N-only product turns the
--      section off; P and K products keep today's rule. Point: the section's own centre.
--   V  Variable rate (installVariableRateHook): an N-only product gets MIN_RATE; a product
--      with N, P and K follows min(P, K). Point: the section's own centre.
--   N  See and Spray's nutrient pass (SFNozzleEffects:sfUpdateNozzleEffectState, pass 3): the
--      N criterion counts as adequate; P, K, pH and OM are unchanged. The closed nozzle cuts
--      the usage (getSprayerUsage) and switches the section's work area off
--      (getIsWorkAreaActive). Point: the read point ahead of the nozzle (pass3ReadPoint).
--   D  The legacy auto-rate index (SoilFertilityManager:calculateAutoRateIndex, driven from
--      updateAutoRates): on a field whose getFieldInfo says nitrogenExempt, N leaves the
--      weights; an N-only product has no term left and the index set now is held (nil),
--      not reset to 1.0x. The flag is the one #1192 publishes in getFieldInfo (PR #1200);
--      this file hands it in as getFieldInfo returns it.
--
-- THE ENTRY POINTS. S and V install the REAL hooks in production's order and drive the class
-- Sprayer.onStartWorkAreaProcessing (as MAINT-232's bar does). N runs the specialization's real
-- onUpdate, then asks the real getIsWorkAreaActive and getSprayerUsage what the engine asks.
-- D calls calculateAutoRateIndex with a getFieldInfo-shaped table, and drives updateAutoRates.
--
-- What the fixture supplies is what the engine supplies: the fruit type and growth state at
-- each world point (FSDensityMapUtil.getFruitTypeIndexAtWorldPos), the fruit descriptors
-- (soybean 7 and pea 5 are the last harvest-ready states, the base-game values), which field
-- or farmland a point is on, the boom's nodes and the soil store's values.
--
-- Not proved here: the engine's paint and drain, frame cost, a real map's foliage.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/NExempt.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/SoilContextInput.lua, src/SoilSensorManager.lua, src/specializations/SFNozzleEffects.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/SprayerRateManager.lua, src/ui/SoilHUD.lua, src/SoilFertilityManager.lua

SoilLogger.debug = function() end
SoilLogger.info = function() end
SoilLogger.warning = function() end

local SAVED_NAMES = { "Sprayer", "Utils", "g_fillTypeManager", "g_currentMission", "g_SoilFertilityManager",
    "g_fieldManager", "g_farmlandManager", "g_fruitTypeManager", "FSDensityMapUtil", "getWorldTranslation",
    "localToLocal", "localToWorld", "worldToLocal", "getWorldRotation", "localDirectionToWorld", "g_server", "g_time" }
local saved = {
    Sprayer = Sprayer, Utils = Utils, g_fillTypeManager = g_fillTypeManager,
    g_currentMission = g_currentMission, g_SoilFertilityManager = g_SoilFertilityManager,
    g_fieldManager = g_fieldManager, g_farmlandManager = g_farmlandManager,
    g_fruitTypeManager = g_fruitTypeManager, FSDensityMapUtil = FSDensityMapUtil,
    getWorldTranslation = getWorldTranslation, localToLocal = localToLocal, localToWorld = localToWorld,
    worldToLocal = worldToLocal, getWorldRotation = getWorldRotation,
    localDirectionToWorld = localDirectionToWorld, g_server = g_server, g_time = g_time,
}

Utils = {
    appendedFunction = function(orig, new)
        return function(...)
            local r = orig and { orig(...) } or {}
            new(...)
            return unpack(r)
        end
    end,
    prependedFunction = function(orig, new)
        return function(...)
            new(...)
            if orig then return orig(...) end
        end
    end,
}

-- ── fill types ───────────────────────────────────────────────────────────────
local FT = { INSECTICIDE = 61, UAN32 = 63, UREA = 64, LIQUIDFERTILIZER = 65, POTASH = 66, MAP = 67, MANURE = 68 }
local FT_NAME = {}
for n, i in pairs(FT) do FT_NAME[i] = n end
g_fillTypeManager = {
    getFillTypeIndexByName = function(_, name) return FT[name and string.upper(name)] end,
    getFillTypeByName = function(_, n)
        n = n and string.upper(n)
        return FT[n] and { index = FT[n], name = n } or nil
    end,
    getFillTypeByIndex = function(_, i) return FT_NAME[i] and { index = i, name = FT_NAME[i] } or nil end,
}

-- ── fruit: the engine's descriptors and its point read ───────────────────────
-- maxHarvestingGrowthState: soybean 7, pea 5 (base game soybean.xml, pea.xml); wheat 8.
local FRUIT = {
    [1] = { index = 1, name = "WHEAT", maxHarvestingGrowthState = 8 },
    [10] = { index = 10, name = "SOYBEAN", maxHarvestingGrowthState = 7 },
    [11] = { index = 11, name = "PEA", maxHarvestingGrowthState = 5 },
}
local FRUIT_IDX = { WHEAT = 1, SOYBEAN = 10, PEA = 11 }
g_fruitTypeManager = {
    getFruitTypeByIndex = function(_, i) return FRUIT[i] end,
    getFruitTypeByName = function(_, n) return n and FRUIT[FRUIT_IDX[string.upper(n)]] or nil end,
    getFillTypeIndexByName = function() return nil end,
}
-- The ground: a list of { test(x, z), fruitName, growthState }; the first match wins. No
-- match: no fruit (the engine's UNKNOWN index, 0, state 0).
local GROUND = {}
local READS = 0
FSDensityMapUtil = {
    getFruitTypeIndexAtWorldPos = function(x, z)
        READS = READS + 1
        for _, g in ipairs(GROUND) do
            if g[1](x, z) then return FRUIT_IDX[g[2]], g[3] end
        end
        return 0, 0
    end,
}
local function everywhere(name, state) GROUND = { { function() return true end, name, state } } end

-- ═════════════════════════════════════════════════════════════════════════════
-- PART 1: the section hooks (Smart Sensor, variable rate). The world of MAINT-232's bar:
-- the vehicle root at x = 25, z = 50, heading +Z; the boom line 2 m behind (z = 48); twelve
-- 3 m sections, tips 3 to 18 m either side. A section's centre is its tip minus 1.5 m out.
-- ═════════════════════════════════════════════════════════════════════════════
local ROOT = { x = 25, z = 50 }
local LOCAL = {}
local function worldOf(lat, fwd) return ROOT.x + lat, ROOT.z + fwd end
local function boomNodes()
    getWorldTranslation = function(n)
        local l = LOCAL[n]
        if l == nil then error("no such node " .. tostring(n)) end
        local x, z = worldOf(l[1], l[2])
        return x, 0, z
    end
    localToLocal = function(n, frame) local l, f = LOCAL[n], LOCAL[frame]; return l[1] - f[1], 0, l[2] - f[2] end
    localToWorld = function(frame, lx, _ly, lz) local f = LOCAL[frame]; local x, z = worldOf(f[1] + lx, f[2] + lz); return x, 0, z end
    worldToLocal = function(frame, wx, _wy, wz) local f = LOCAL[frame]; return wx - ROOT.x - f[1], 0, wz - ROOT.z - f[2] end
    getWorldRotation = function() return 0, 0, 0 end
end
local FIELD_END_X = math.huge
local function fieldAt(x, _z) if x >= FIELD_END_X then return 0 end return 7 end

local TIPS = { 18, 15, 12, 9, 6, 3, -3, -6, -9, -12, -15, -18 }
local ALL = "18,15,12,9,6,3,-3,-6,-9,-12,-15,-18"
local function boom(fillName)
    local v = {
        isServer = true, id = "boom", rootNode = "boom.root", components = { { node = "boom.frame" } },
        spec_sprayer = { fillUnitIndex = 1, workAreaParameters = { sprayFillType = FT[fillName] } },
        spec_workArea = { workAreas = { { start = "boom.waS", width = "boom.waW", height = "boom.waH" } } },
        spec_variableWorkWidth = { sections = {} },
    }
    LOCAL[v.rootNode], LOCAL[v.components[1].node] = { 0, 0 }, { 0, 0 }
    LOCAL["boom.waS"], LOCAL["boom.waW"], LOCAL["boom.waH"] = { 18, -2 }, { -18, -2 }, { 18, -2.5 }
    for i, lat in ipairs(TIPS) do
        local n = "boom.tip" .. i
        LOCAL[n] = { lat, -2 }
        v.spec_variableWorkWidth.sections[i] = { isActive = true, effects = {}, lat = lat, maxWidthNode = n }
    end
    return v
end

local function install(field)
    boomNodes()
    Sprayer = { onStartWorkAreaProcessing = function() end, onEndWorkAreaProcessing = function() end }
    g_currentMission = { time = 0, missionInfo = {} }
    field.zoneData = field.zoneData or {}
    field.pestPressure, field.diseasePressure, field.weedPressure = field.pestPressure or 0, 0, 0
    local sensorMgr = SoilSensorManager.new()
    g_SoilFertilityManager = {
        soilSystem = { fieldData = { [7] = field } },
        sensorManager = sensorMgr,
        settings = { smartSensorEnabled = true, variableRateEnabled = true, fieldBoundaryControl = false },
    }
    local hookMgr = setmetatable({
        hooks = {}, register = function() end, registerCleanup = function() end,
        getFieldIdAtWorldPosition = function(_, x, z) return fieldAt(x, z) end,
        getTargetApplication = function() return nil end,
        _sectionScratch = {},
    }, { __index = HookManager })
    HookManager.installSectionControlHook(hookMgr)
    HookManager.installSeeAndSprayHook(hookMgr)
    HookManager.installVariableRateHook(hookMgr)
    HookManager.installSectionStatePreserver(hookMgr)
    return sensorMgr
end
local function tick(v)
    g_currentMission.time = g_currentMission.time + 100
    Sprayer.onStartWorkAreaProcessing(v, 100)
end
local function spraying(v)
    local on = {}
    for _, s in ipairs(v.spec_variableWorkWidth.sections) do
        if s.isActive then on[#on + 1] = string.format("%g", s.lat) end
    end
    return table.concat(on, ",")
end
local function section(v, lat)
    for _, s in ipairs(v.spec_variableWorkWidth.sections) do if s.lat == lat then return s end end
end

-- Smart Sensor with the nutrient sensor on: which sections stay on after one tick.
local function smartSensor(fillName, field)
    local sensorMgr = install(field)
    sensorMgr:toggleNutrient("boom")
    local v = boom(fillName)
    tick(v)
    return spraying(v)
end

-- ── S: SMART SENSOR ──────────────────────────────────────────────────────────
-- N 10 everywhere (far below the sensor's 70): today every N-only section sprays.
do
    everywhere("SOYBEAN", 4)
    T.eq("S1 NAMED: UREA, N 10, soybean state 4 under every section: every section off",
         smartSensor("UREA", { nitrogen = 10, phosphorus = 10, potassium = 10 }), "")
    T.eq("S1b UAN32 the same", smartSensor("UAN32", { nitrogen = 10, phosphorus = 10, potassium = 10 }), "")
    everywhere("SOYBEAN", 1)
    T.eq("S2 soybean sown, not up (state 1): as development, every section sprays",
         smartSensor("UREA", { nitrogen = 10 }), ALL)
    everywhere("WHEAT", 4)
    T.eq("S3 wheat: every section sprays", smartSensor("UREA", { nitrogen = 10 }), ALL)
    everywhere("SOYBEAN", 7)
    T.eq("S4a soybean harvest-ready (state 7, the last standing state): off", smartSensor("UREA", { nitrogen = 10 }), "")
    everywhere("SOYBEAN", 8)
    T.eq("S4b soybean withered (state 8): sprays", smartSensor("UREA", { nitrogen = 10 }), ALL)
    everywhere("SOYBEAN", 9)
    T.eq("S4c soybean cut (state 9): sprays", smartSensor("UREA", { nitrogen = 10 }), ALL)
    everywhere("PEA", 3)
    T.eq("S5 pea state 3: off", smartSensor("UREA", { nitrogen = 10 }), "")
    everywhere("PEA", 6)
    T.eq("S5b pea withered (state 6): sprays", smartSensor("UREA", { nitrogen = 10 }), ALL)
end
do
    -- A boom across two crops: soybean at world x below 34 (section centres at lateral 7.5 and
    -- less), wheat beyond (the sections with tips 12, 15 and 18).
    GROUND = { { function(x) return x < 34 end, "SOYBEAN", 4 }, { function() return true end, "WHEAT", 4 } }
    T.eq("S6 NAMED: a boom across soybean and wheat: only the soybean sections close, each by its own point",
         smartSensor("UREA", { nitrogen = 10 }), "18,15,12")
    -- The reverse: wheat at the field centre side, soybean at the outer end. A field-centre read
    -- would see one crop for the whole boom.
    GROUND = { { function(x) return x >= 34 end, "SOYBEAN", 4 }, { function() return true end, "WHEAT", 4 } }
    T.eq("S6b the reverse split: only the outer soybean sections close",
         smartSensor("UREA", { nitrogen = 10 }), "9,6,3,-3,-6,-9,-12,-15,-18")
end
do
    everywhere("SOYBEAN", 4)
    T.eq("S7 POTASH (K only) on soybean, K 30: unchanged, every section sprays",
         smartSensor("POTASH", { nitrogen = 10, potassium = 30 }), ALL)
    T.eq("S7b POTASH on soybean, K 80: unchanged, every section off (K at target)",
         smartSensor("POTASH", { nitrogen = 10, potassium = 80 }), "")
    T.eq("S8 MAP (P with some N) on soybean, P 30: unchanged, every section sprays",
         smartSensor("MAP", { nitrogen = 10, phosphorus = 30 }), ALL)
    T.eq("S9 UREA on soybean with N already 80: off, as today",
         smartSensor("UREA", { nitrogen = 80 }), "")
end
do
    -- A section whose point is on no field: the tool has no record there and leaves it as it
    -- was (unchanged), soybean or not.
    everywhere("SOYBEAN", 4)
    FIELD_END_X = 40     -- the outermost section's centre (x 41.5) is off the field
    T.eq("S10 a section over no field record: left as it was; the rest close over soybean",
         smartSensor("UREA", { nitrogen = 10 }), "18")
    FIELD_END_X = math.huge
end
do
    -- The point read is skipped when the answer cannot change: N already at target.
    everywhere("SOYBEAN", 4)
    READS = 0
    smartSensor("UREA", { nitrogen = 80 })
    T.eq("S11 N at target: no fruit read at all (the read only happens when N would ask for product)", READS, 0)
end

-- ── V: VARIABLE RATE ─────────────────────────────────────────────────────────
local VR = SoilConstants.VARIABLE_RATE
local function near(a, b) return a ~= nil and math.abs(a - b) < 1e-9 end
-- The hook blends 0.6 of the section's earlier rate with 0.4 of the new one. On a cleared tick the
-- earlier rate is 1.0 on development (blend 1.0*0.6 + rate*0.4) and the new rate itself once #1226
-- is in (a section blends from its own earlier rate for the product, and has none: rate*0.6 + rate*0.4).
-- The bar accepts either, so it holds before and after that PR; the legume rows under test (which
-- rate is asked for) are the same in both.
local function stored(rate) return { old = 1.0 * 0.6 + rate * 0.4, new = rate } end
local function nearStored(a, st) return near(a, st.old) or near(a, st.new) end
local function rateFor(val) return VR.MIN_RATE + math.max(0, VR.NUTRIENT_TARGET - val) / VR.NUTRIENT_TARGET * (VR.MAX_RATE - VR.MIN_RATE) end
local function vrRates(fillName, field)
    local sensorMgr = install(field)
    sensorMgr:toggleVariableRate("boom")
    local v = boom(fillName)
    tick(v)
    return sensorMgr.sectionRates.boom or {}, v
end
local function fmt(x) return string.format("%.4f", x or -1) end
do
    everywhere("SOYBEAN", 4)
    local rates, v = vrRates("UAN32", { nitrogen = 10, phosphorus = 20, potassium = 30 })
    T.ok("V1 NAMED: UAN32 at a point with soybean state 4 and N 10: MIN_RATE (" .. fmt(rates[section(v, 9)]) .. ")",
         nearStored(rates[section(v, 9)], stored(VR.MIN_RATE)))
    everywhere("WHEAT", 4)
    rates, v = vrRates("UAN32", { nitrogen = 10, phosphorus = 20, potassium = 30 })
    T.ok("V2 UAN32 over wheat, N 10: the rate for N 10, as today (" .. fmt(rates[section(v, 9)]) .. ")",
         nearStored(rates[section(v, 9)], stored(rateFor(10))))
    everywhere("SOYBEAN", 1)
    rates, v = vrRates("UAN32", { nitrogen = 10 })
    T.ok("V3 soybean state 1 (not up): the rate for N 10, as development", nearStored(rates[section(v, 9)], stored(rateFor(10))))
end
do
    everywhere("SOYBEAN", 4)
    local rates, v = vrRates("LIQUIDFERTILIZER", { nitrogen = 10, phosphorus = 35, potassium = 60 })
    T.ok("V4 NAMED: LIQUIDFERTILIZER (N, P and K) over soybean: the rate from min(P, K) = 35, not from N 10 ("
         .. fmt(rates[section(v, 9)]) .. " want " .. fmt(rateFor(35)) .. ")",
         nearStored(rates[section(v, 9)], stored(rateFor(35))))
    rates, v = vrRates("LIQUIDFERTILIZER", { nitrogen = 10, phosphorus = 80, potassium = 90 })
    T.ok("V4b LIQUIDFERTILIZER over soybean, P and K at target: MIN_RATE", nearStored(rates[section(v, 9)], stored(VR.MIN_RATE)))
    rates, v = vrRates("LIQUIDFERTILIZER", { nitrogen = 50, phosphorus = 35, potassium = 60 })
    T.ok("V4c N above P: min(P, K) = 35 sets it, as today", nearStored(rates[section(v, 9)], stored(rateFor(35))))
    everywhere("WHEAT", 4)
    rates, v = vrRates("LIQUIDFERTILIZER", { nitrogen = 10, phosphorus = 35, potassium = 60 })
    T.ok("V5 LIQUIDFERTILIZER over wheat: min(N, P, K) = 10, as today", nearStored(rates[section(v, 9)], stored(rateFor(10))))
end
do
    everywhere("SOYBEAN", 4)
    local rates, v = vrRates("POTASH", { nitrogen = 10, potassium = 30 })
    T.ok("V6 POTASH over soybean: the rate for K 30, unchanged", nearStored(rates[section(v, 9)], stored(rateFor(30))))
    rates, v = vrRates("MAP", { nitrogen = 10, phosphorus = 30 })
    T.ok("V6b MAP over soybean: the rate for P 30, unchanged", nearStored(rates[section(v, 9)], stored(rateFor(30))))
end
do
    GROUND = { { function(x) return x < 34 end, "SOYBEAN", 4 }, { function() return true end, "WHEAT", 4 } }
    local rates, v = vrRates("UAN32", { nitrogen = 10 })
    T.ok("V7 NAMED: a boom across soybean and wheat: the soybean section MIN_RATE, the wheat section the rate for N 10",
         nearStored(rates[section(v, 9)], stored(VR.MIN_RATE)) and nearStored(rates[section(v, 15)], stored(rateFor(10))))
end

-- ═════════════════════════════════════════════════════════════════════════════
-- PART 2: See and Spray's nutrient pass. A sprayer with Soil's nozzles and See & Spray
-- bought: the centre nozzle (lateral 0) and one nozzle per section (section 1 at lateral -6,
-- section 2 at +6). The boom centre at x 0, z -20, heading +Z; the read point is 1 m ahead
-- (no value-map grid). Farmland 7 is x -16..16, z -24..24. Field values only (no value maps).
-- ═════════════════════════════════════════════════════════════════════════════
local SPEC = SFNozzleEffects.SPEC_TABLE_NAME
local VEH = { bx = 0, bz = -20 }
local ROOT_NODE = 1
local NOZZLE = { [201] = 0, [202] = -6, [203] = 6 }
local function farmAt(x, z) if math.abs(x) <= 16 and z >= -24 and z <= 24 then return 7 end return 0 end
local SS
local function nozzleWorld(field)
    getWorldTranslation = function(node)
        if node == ROOT_NODE then return VEH.bx, 0, VEH.bz + 2 end
        local lat = NOZZLE[node]
        if lat == nil then return 0, 0, 0 end
        return VEH.bx + lat, 0, VEH.bz
    end
    localToWorld = function(node, lx, _, lz) local x, _, z = getWorldTranslation(node); return x + lx, 0, z + lz end
    localDirectionToWorld = function(node) if node == ROOT_NODE then return 0, 0, 1 end return 0, 0, 0 end
    g_farmlandManager = {
        getFarmlandIdAtWorldPosition = function(_, x, z) return farmAt(x, z) end,
        getFarmlandAtWorldPosition = function(_, x, z) local id = farmAt(x, z) return id > 0 and { id = id } or nil end,
    }
    g_fieldManager = { getFieldAtWorldPosition = function(_, x, z) local id = farmAt(x, z) return id > 0 and { farmland = { id = id } } or nil end }
    g_server, g_time = {}, 100000
    g_currentMission = { time = 100000 }
    field.pH = field.pH or 6.5
    field.organicMatter = field.organicMatter or 3.0
    SS = { fieldData = { [7] = field }, settings = { enabled = true } }
    g_SoilFertilityManager = { settings = SS.settings, soilSystem = SS }
    Sprayer = nil
end
local function newSprayer(fillName)
    local v = { id = 4242, isServer = true, rootNode = ROOT_NODE, movingDirection = 1, turnedOn = true, speed = 8 }
    v.getIsTurnedOn = function(self) return self.turnedOn end
    v.getLastSpeed = function(self) return self.speed end
    v.sfGetNumNozzleEffectsActive = SFNozzleEffects.sfGetNumNozzleEffectsActive
    v.sfUpdateNozzleEffectsState = SFNozzleEffects.sfUpdateNozzleEffectsState
    v.sfUpdateNozzleEffectState = SFNozzleEffects.sfUpdateNozzleEffectState
    v.spec_sprayer = { workAreaParameters = { lastSprayTime = -math.huge, sprayFillType = FT[fillName] } }
    v.spec_variableWorkWidth = { sections = { [1] = { isActive = true }, [2] = { isActive = true } } }
    local function effect(sec, node)
        return { probeNode = node, fadeCur = { 1, -1 }, fadeDir = SFNozzleEffects.FADE_DIR_OFF,
                 state = 0, sectionIndex = sec, isActive = false }
    end
    v[SPEC] = { hasCustomEffects = true, hasRealEffects = false, numCustomEffects = 3,
                sprayerEffects = { effect(0, 201), effect(1, 202), effect(2, 203) },
                sprayerEffectsBySection = {}, _effectsPending = false, _sfFieldTimer = 0,
                seeSprayWeed = true, _sfFieldId = 7, centerSectionIndex = nil }
    return v
end
-- One frame of the specialization, then what the engine asks: the open nozzles (centre,
-- section 1, section 2), the work area of sections 1 and 2, and the usage share.
local function nozzles(fillName, field)
    nozzleWorld(field)
    local v = newSprayer(fillName)
    SFNozzleEffects.onUpdate(v, 16, false, false, false)
    local e = v[SPEC].sprayerEffects
    local open = (e[1].isActive and "C" or "-") .. (e[2].isActive and "L" or "-") .. (e[3].isActive and "R" or "-")
    local wa1 = SFNozzleEffects.getIsWorkAreaActive(v, function() return true end, { sectionIndex = 1 })
    local wa2 = SFNozzleEffects.getIsWorkAreaActive(v, function() return true end, { sectionIndex = 2 })
    local usage = SFNozzleEffects.getSprayerUsage(v, function() return 3.0 end, FT[fillName], 16)
    return open, wa1, wa2, usage
end
do
    everywhere("SOYBEAN", 4)
    local open, wa1, wa2, usage = nozzles("UAN32", { nitrogen = 10, phosphorus = 20, potassium = 30 })
    T.eq("N1 NAMED: UAN32, N 10, soybean state 4 ahead of every nozzle: every nozzle closed", open, "---")
    T.eq("N1b and the closed sections' work areas are off (no ground deposit)", tostring(wa1) .. "/" .. tostring(wa2), "false/false")
    T.eq("N1c and the product used is 0 (usage scales by the open share)", usage, 0)
    everywhere("WHEAT", 4)
    open, wa1, wa2, usage = nozzles("UAN32", { nitrogen = 10, phosphorus = 20, potassium = 30 })
    T.eq("N2 UAN32 over wheat: every nozzle open, as today", open .. "|" .. tostring(wa1) .. "/" .. tostring(wa2) .. "|" .. string.format("%g", usage), "CLR|true/true|3")
    everywhere("SOYBEAN", 1)
    open = nozzles("UAN32", { nitrogen = 10 })
    T.eq("N3 soybean state 1 (sown, not up): every nozzle open, as development", open, "CLR")
    everywhere("SOYBEAN", 8)
    open = nozzles("UAN32", { nitrogen = 10 })
    T.eq("N3b soybean withered: every nozzle open", open, "CLR")
end
do
    everywhere("SOYBEAN", 4)
    READS = 0
    local open, wa1, _, usage = nozzles("LIQUIDFERTILIZER", { nitrogen = 10, phosphorus = 20, potassium = 90 })
    T.eq("N4 NAMED: LIQUIDFERTILIZER over soybean where P is short (P 20): every nozzle stays open",
         open .. "|" .. tostring(wa1) .. "|" .. string.format("%g", usage), "CLR|true|3")
    T.eq("N4b and no fruit read: with P short the crop cannot change the answer", READS, 0)
    open = nozzles("LIQUIDFERTILIZER", { nitrogen = 10, phosphorus = 60, potassium = 90 })
    T.eq("N5 LIQUIDFERTILIZER over soybean, P and K adequate, N 10: closed (N counts as met)", open, "---")
    everywhere("WHEAT", 4)
    open = nozzles("LIQUIDFERTILIZER", { nitrogen = 10, phosphorus = 60, potassium = 90 })
    T.eq("N5b the same over wheat: open, N 10 is short", open, "CLR")
    everywhere("SOYBEAN", 4)
    open = nozzles("POTASH", { nitrogen = 10, potassium = 30 })
    T.eq("N6 POTASH over soybean, K 30: open, unchanged", open, "CLR")
end
do
    -- Across soybean and wheat: soybean at x < 3 (the centre and the left nozzle), wheat beyond
    -- (the right nozzle, section 2).
    GROUND = { { function(x) return x < 3 end, "SOYBEAN", 4 }, { function() return true end, "WHEAT", 4 } }
    local open, wa1, wa2, usage = nozzles("UAN32", { nitrogen = 10 })
    T.eq("N7 NAMED: a boom across soybean and wheat: only the wheat nozzle stays open, each by its own point",
         open .. "|" .. tostring(wa1) .. "/" .. tostring(wa2), "--R|false/true")
    T.ok("N7b the usage is the open share, 1 of 3 nozzles (" .. tostring(usage) .. ")", math.abs(usage - 1.0) < 1e-9)
end
do
    -- The read point is ahead of the boom (z -19 for a boom at z -20). Soybean only from z -19.5
    -- on: the ground ahead is soybean, the strip under the nozzle wheat.
    GROUND = { { function(_, z) return z >= -19.5 end, "SOYBEAN", 4 }, { function() return true end, "WHEAT", 4 } }
    local open = nozzles("UAN32", { nitrogen = 10 })
    T.eq("N8 the decision reads the point ahead (soybean ahead, wheat under the nozzle): closed", open, "---")
    GROUND = { { function(_, z) return z >= -19.5 end, "WHEAT", 4 }, { function() return true end, "SOYBEAN", 4 } }
    open = nozzles("UAN32", { nitrogen = 10 })
    T.eq("N8b wheat ahead, soybean under the nozzle: open", open, "CLR")
end
do
    everywhere("SOYBEAN", 4)
    READS = 0
    nozzles("UAN32", { nitrogen = 90 })
    T.eq("N9 N already adequate: no fruit read (the read only happens when N would ask for product)", READS, 0)
end

-- ═════════════════════════════════════════════════════════════════════════════
-- PART 3: the legacy auto-rate index. fieldData is getFieldInfo's shape; nitrogenExempt is
-- the field flag #1192 publishes there. No crop targets: AUTO_RATE_TARGETS N 80, P 50, K 75,
-- OM 5. The map: multiplier 0.20 + deficit * 1.00, nearest STEPS index.
-- The index is not only a display: AUTO-off does not reset it and the manual rate then
-- applies it. So an N-only product on an exempt field has no term left to size it by, and
-- the index set now is HELD (nil: nothing set, nothing sent, the SF-79 D path), not moved.
-- ═════════════════════════════════════════════════════════════════════════════
local STEPS = SoilConstants.SPRAYER_RATE.STEPS
local function info(n, p, k, om, exempt)
    return { nitrogen = { value = n }, phosphorus = { value = p }, potassium = { value = k },
             pH = 6.5, organicMatter = om, nitrogenExempt = exempt }
end
local function idx(fillName, fd)
    return SoilFertilityManager.calculateAutoRateIndex({}, fd, { name = fillName })
end
local function step(i) return i and STEPS[i] end
do
    T.eq("D1 NAMED: UREA on an exempt field, N 10: no index (held), not the 1.0x fallback and not a forced low step",
         idx("UREA", info(10, 50, 75, 5, true)), nil)
    T.eq("D1b UAN32 the same", idx("UAN32", info(10, 50, 75, 5, true)), nil)
    T.eq("D2 UREA, the same field not exempt: 1.10x (deficit 0.875), as today",
         step(idx("UREA", info(10, 50, 75, 5, false))), 1.10)
    T.eq("D2b UREA, no flag at all (a getFieldInfo without it): as today",
         step(idx("UREA", info(10, 50, 75, 5, nil))), 1.10)
    -- LIQUIDFERTILIZER N 79.2, P 53.5 (#1263; was 198), K 44.5. P 25: deficit 0.5; K 75: 0.
    -- exempt: 0.5 * 53.5 / 98 = 0.273 -> 0.473 -> 0.50x; not: (0.875 * 79.2 + 26.75) / 177.2 = 0.542 -> 0.70x
    T.eq("D3 LIQUIDFERTILIZER on an exempt field: sized by P and K only (0.50x)",
         step(idx("LIQUIDFERTILIZER", info(10, 25, 75, 5, true))), 0.50)
    T.eq("D3b the same not exempt: N counts (0.70x)", step(idx("LIQUIDFERTILIZER", info(10, 25, 75, 5, false))), 0.70)
    -- MANURE (organic, OM-primary): OM 5 no deficit; P 50, K 75 none. exempt: 0.20x; not: N
    -- deficit 0.875 * 0.53 / 1.23 = 0.377 -> 0.577 -> 0.60x
    T.eq("D4 MANURE on an exempt field, P and K met: 0.20x", step(idx("MANURE", info(10, 50, 75, 5, true))), 0.20)
    T.eq("D4b MANURE not exempt: 0.60x", step(idx("MANURE", info(10, 50, 75, 5, false))), 0.60)
    T.eq("D5 POTASH on an exempt field, K 30: unchanged by the flag",
         step(idx("POTASH", info(10, 50, 30, 5, true))), step(idx("POTASH", info(10, 50, 30, 5, false))))
end

-- The entry point: SoilFertilityManager:updateAutoRates, past its 5 s throttle, with the player
-- in a vehicle that has AUTO on. The fixture supplies the player's vehicle, the HUD's field id and
-- product, getFieldInfo's table and the network send (recorded, not performed).
do
    local SENDS = {}
    local savedSend, savedPlayer = SoilNetworkEvents_SendSprayerRate, g_localPlayer
    SoilNetworkEvents_SendSprayerRate = function(vehicle, i) SENDS[#SENDS + 1] = { id = vehicle.id, idx = i } end
    local veh = { id = 77 }
    veh.rootVehicle = veh
    g_localPlayer = { getIsInVehicle = function() return true end, getCurrentVehicle = function() return veh end }
    local function run(fillName, fd, startIdx)
        SENDS = {}
        g_currentMission = { getIsClient = function() return true end }
        local rm = SprayerRateManager.new()
        rm:setAutoMode(veh.id, true)
        rm:setIndex(veh.id, startIdx)
        local mgr = setmetatable({
            settings = { autoRateControl = true }, _autoRateTimer = 5000, sprayerRateManager = rm,
            soilHUD = { cachedFieldId = 7, getSprayerFillType = function() return { name = fillName } end },
            soilSystem = { getFieldInfo = function() return fd end },
        }, { __index = SoilFertilityManager })
        mgr:updateAutoRates(16)
        return rm:getIndex(veh.id), #SENDS
    end
    local held, sent = run("UREA", info(10, 50, 75, 5, true), 14)
    T.eq("D6 NAMED: AUTO on, UREA on an exempt field: the index set now (1.40x) is held and nothing is sent",
         string.format("%g|%d", STEPS[held], sent), "1.4|0")
    local moved, sent2 = run("UREA", info(10, 50, 75, 5, false), 14)
    T.eq("D6b the same field not exempt: AUTO moves it to 1.10x and sends it, as today",
         string.format("%g|%d", STEPS[moved], sent2), "1.1|1")
    local lf, sent3 = run("LIQUIDFERTILIZER", info(10, 25, 75, 5, true), 14)
    T.eq("D6c LIQUIDFERTILIZER on an exempt field: AUTO sizes it by P and K (0.50x) and sends it",
         string.format("%g|%d", STEPS[lf], sent3), "0.5|1")
    SoilNetworkEvents_SendSprayerRate, g_localPlayer = savedSend, savedPlayer
end

-- restore
for _, k in ipairs(SAVED_NAMES) do _G[k] = saved[k] end
