-- CD15-wet_threshold_mm_scale_test.lua
--
-- Soil #1249 rule 3: the CD-15 disease "wet" threshold on SCS's millimetre scale.
-- Water part A made getMoisture a millimetre store (0 = wilting point, 0.80 = field capacity,
-- 1 = saturation). On that scale the old 0.75 is nearly always open; the proposal's value is 0.7.
-- An SCS that publishes getFieldWater is on the new scale (the detection Soil #1245 uses); without
-- it today's 0.75 stays. The weather fallback is unchanged.
--
-- Entry: the real onEnvironmentUpdate new day and update(dt), through production's
-- SoilFertilitySystem.new, as CD15-1a's P10 does. Groups: S spread admission, O onset's disease
-- pick, X edges (old scale, getFieldWater raising or nil, grain, weather fallback).
--
--!load: tools/test/lua/SF-995-engine_model.lua, src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/DiseaseSystem.lua, src/utils/SoilUtils.lua, src/utils/SoilContextInput.lua, src/OrganicCertification.lua, src/config/SettingsSchema.lua, src/FieldSentry.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/hooks/HookManager.lua, src/disease/CD15Grid.lua, src/disease/CD15Day.lua, src/disease/CD15Model.lua

local INFO, WARN = {}, {}
SoilLogger.info = function(fmt, ...) INFO[#INFO + 1] = string.format(fmt, ...) end
SoilLogger.warning = function(fmt, ...) WARN[#WARN + 1] = string.format(fmt, ...) end
SoilLogger.debug = function() end

local G, D, M = CD15Grid, CD15Day, CD15Model
local dp = SoilConstants.DISEASE_PRESSURE

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end
local function num(x)
    if type(x) ~= "number" then return tostring(x) end
    local r = math.floor(x * 1000000 + 0.5) / 1000000
    if r == math.floor(r) then return string.format("%d", math.floor(r)) end
    return tostring(r)
end
local function count(list, pattern) local n = 0 for _, l in ipairs(list) do if l:find(pattern, 1, true) then n = n + 1 end end return n end

-- ── the engine surface beside SF-995's model ────────────────────────────────
local NATIVE_PLANE, NATIVE_SIZE = 7, 4096
function getDensityMapSize(id) if id == NATIVE_PLANE then return NATIVE_SIZE end return nil end
g_fruitTypeManager = g_fruitTypeManager or {}
function g_fruitTypeManager:getDefaultDataPlaneId() return NATIVE_PLANE end
delete = delete or function(_id) end   -- the engine's object delete (value maps teardown)

-- ── the world ───────────────────────────────────────────────────────────────
local RAIN = { scale = 0 }
local W = { fields = {}, moisture = nil, grain = nil, scale = "old" }
--- SCS as the bench needs it. scale "old": getMoisture only (the old store). "mm": it also publishes
--- getFieldWater (the millimetre scale, as Soil #1245 detects it). "mm-raises" / "mm-nil": getFieldWater
--- is there but raises or answers nothing (still the mm scale).
function W.makeCs()
    local cs = { getMoisture = function(_, _fid, _x, _z) return W.moisture, W.grain, 1 end }
    if W.scale == "mm" then cs.getFieldWater = function() return { fieldCapacity = 0.8 } end
    elseif W.scale == "mm-raises" then cs.getFieldWater = function() error("no record") end
    elseif W.scale == "mm-nil" then cs.getFieldWater = function() return nil end end
    return cs
end
local SETTINGS = { enabled = true, diseasePressure = true, diseaseMoisture = 2, diseaseDifficulty = 2, cropRotation = true, tuningDiseaseGrowth = 3 }

--- Production's system on a fresh engine. opts: day, dpp, season, client, timeGuard, settings.
local function world(opts)
    opts = opts or {}
    INFO, WARN = {}, {}
    g_server = (not opts.client) and {} or nil
    g_timeGuard = nil
    W.env = { currentMonotonicDay = opts.day, currentDay = 1, daysPerPeriod = opts.dpp or 3, currentSeason = opts.season or 1,
              weather = { getRainFallScale = function() return RAIN.scale end } }
    W.fields, W.moisture, W.grain = {}, nil, nil
    g_currentMission = { environment = W.env, missionInfo = {}, timeGuard = opts.timeGuard,
        cropStressManager = W.makeCs() }
    local settings = {}
    for k, v in pairs(SETTINGS) do settings[k] = v end
    for k, v in pairs(opts.settings or {}) do settings[k] = v end
    g_SoilFertilityManager = { settings = settings }
    local sys = SoilFertilitySystem.new(settings)
    g_SoilFertilityManager.soilSystem = sys
    sys.valueMaps:initialize(nil)
    -- The native field lookup (HookManager:getFieldIdAtWorldPosition), from the bench's field map.
    sys.hookManager.getFieldIdAtWorldPosition = function(_, x, z) return W.fieldAt ~= nil and W.fieldAt(x, z) or 1 end
    FieldSentry_Core.FieldState = {}
    W.sys = sys
    return sys, sys.cd15
end
--- The existing daily settlement: a new calendar day through onEnvironmentUpdate.
local function newDay(sys, monoDay)
    W.env.currentMonotonicDay = monoDay
    W.env.currentDay = (W.env.currentDay or 0) + 1
    sys:onEnvironmentUpdate(W.env, 16)
end
local function tick(sys, n) for _ = 1, (n or 1) do sys:update(16) end end
--- Bind the grid through a first day with nothing in it.
local function bound(opts)
    local sys, m = world(opts)
    newDay(sys, (opts and opts.day) or 100)
    tick(sys)
    return sys, m
end
--- A bench-made cell (the one hand-populated fixture: no writer exists before 1c).
local function cell(m, fields)
    local c = G.baselineCell(m.geometry.fingerprint)
    for k, v in pairs(fields or {}) do c[k] = v end
    return c
end
local function put(m, gx, gz, fields) local ok, why = m.store:put(gx, gz, cell(m, fields)) if not ok then error("put " .. tostring(why)) end return m.store:get(gx, gz) end
local function meadow(fieldId) FieldSentry_Core.FieldState[fieldId] = { evaluatedBlacklist = FieldSentry_Core.BLACKLIST.NONE, meadowToggle = true } end
local function disabled(fieldId) FieldSentry_Core.FieldState[fieldId] = { evaluatedBlacklist = FieldSentry_Core.BLACKLIST.CONTRACT or 1, meadowToggle = false } end

local WHEAT = SoilDiseaseSystem.cropDiseases("wheat")
local X = WHEAT[1]
local LIVE = { cropName = "wheat", cropOccurrence = "o1" }
local function live(extra) local t = {} for k, v in pairs(LIVE) do t[k] = v end for k, v in pairs(extra or {}) do t[k] = v end return t end

--- A diseased source beside a clean living wheat cell on a DRY weather day; SCS says `moisture`.
--- Returns whether the destination caught the disease.
local function spreads(scale, moisture, grain)
    W.scale = scale
    local sys, m = bound({ day = 100 })
    if grain == nil then grain = 0.05 end
    W.moisture, W.grain = moisture, grain
    put(m, 10, 10, live({ diseaseName = X, pressure = 50 }))
    local dest = put(m, 11, 10, live())
    RAIN.scale = 0
    newDay(sys, 101)
    tick(sys)
    local got = dest.diseaseName == X
    W.scale, W.moisture, W.grain = "old", nil, nil
    return got
end

--- Onset: a clean living wheat cell with pressure to start a disease, dry weather, SCS says `moisture`.
--- Returns the isWet value SoilDiseaseSystem.selectDisease was given.
local function onsetWet(scale, moisture, grain, rain)
    local seen = {}
    local real = SoilDiseaseSystem.selectDisease
    SoilDiseaseSystem.selectDisease = function(crop, season, isWet, isCool, seed)
        seen[#seen + 1] = tostring(isWet)
        return real(crop, season, isWet, isCool, seed)
    end
    W.scale = scale
    local sys, m = bound({ day = 100, season = 1 })
    if grain == nil then grain = 0.05 end
    W.moisture, W.grain = moisture, grain
    put(m, 5, 5, { cropName = "wheat", pressure = dp.LOW * 0.5 - 0.001, cropOccurrence = "o1" })
    RAIN.scale = rain or 0
    newDay(sys, 101)
    tick(sys)
    SoilDiseaseSystem.selectDisease = real
    W.scale, W.moisture, W.grain = "old", nil, nil
    return table.concat(seen, ",")
end

group("S", function()
    T.eq("S1 mm scale 0.72, dry weather: wet at 0.7, the disease spreads", tostring(spreads("mm", 0.72)), "true")
    T.eq("S2 mm scale 0.70 exactly: wet (>= 0.7)", tostring(spreads("mm", 0.70)), "true")
    T.eq("S3 mm scale 0.69: not wet, nothing spreads", tostring(spreads("mm", 0.69)), "false")
    T.eq("S4 mm scale 0.80 (field capacity): wet, spreads", tostring(spreads("mm", 0.80)), "true")
    T.eq("S5 mm scale 0.5: not wet", tostring(spreads("mm", 0.5)), "false")
end)

group("O", function()
    T.eq("O1 onset, mm scale 0.72 on a dry-weather day: the cell is wet, the pick is made as wet", onsetWet("mm", 0.72), "true")
    T.eq("O2 onset, mm scale 0.69 on a wet-weather day: the cell is dry, the pick is made as dry", onsetWet("mm", 0.69, 0.05, 1.0), "false")
    T.eq("O3 onset, mm scale 0.70 exactly: wet", onsetWet("mm", 0.70), "true")
end)

group("X", function()
    T.eq("X1 old scale (no getFieldWater) 0.72: today's 0.75 stays, not wet", tostring(spreads("old", 0.72)), "false")
    T.eq("X2 old scale 0.74: not wet", tostring(spreads("old", 0.74)), "false")
    T.eq("X3 old scale 0.75: wet", tostring(spreads("old", 0.75)), "true")
    T.eq("X4 old scale onset at 0.72 on a dry day: dry pick", onsetWet("old", 0.72), "false")
    T.eq("X5 old scale onset at 0.75 on a dry day: wet pick", onsetWet("old", 0.75), "true")
    T.eq("X6 getFieldWater raises: still the mm scale, 0.72 is wet", tostring(spreads("mm-raises", 0.72)), "true")
    T.eq("X7 getFieldWater answers nil: still the mm scale, 0.72 is wet", tostring(spreads("mm-nil", 0.72)), "true")
    T.eq("X8 getFieldWater raises, 0.69: not wet", tostring(spreads("mm-raises", 0.69)), "false")
    -- Production reads (SCS ships with its 2 m map gated off): a store cell answers at 10 m or more, a point with
    -- no cell answers at nil grain. On the mm scale both are the cell's wetness; before this fix both fell to the weather flag.
    T.eq("X9 mm scale, SCS store cell grain 10 m (coarser than the 2 m cell), 0.72: wet from SCS", tostring(spreads("mm", 0.72, 10)), "true")
    T.eq("X9b mm scale, no grain at all (aggregate read), 0.72: wet from SCS", tostring(spreads("mm", 0.72, false)), "true")
    T.eq("X9c mm scale, coarse grain, 0.69: not wet", tostring(spreads("mm", 0.69, 10)), "false")
    T.eq("X9d onset, mm scale, coarse grain, 0.69 on a wet-weather day: the SCS read wins, dry pick", onsetWet("mm", 0.69, 10, 1.0), "false")
    T.eq("X9e OLD scale, coarse grain 10 m, 0.9: still no fine fact, the dry weather flag decides", tostring(spreads("old", 0.9, 10)), "false")
    T.eq("X9f OLD scale, no grain, 0.9: weather flag", (function()
        W.scale = "old"
        local sys, m = bound({ day = 100 })
        W.moisture, W.grain = 0.9, false
        local wet, source = m:wetAt({ fieldId = 1, x = 0, z = 0 }, { isWet = false })
        W.scale, W.moisture, W.grain = "old", nil, nil
        return tostring(wet) .. "/" .. tostring(source)
    end)(), "false/WEATHER")
    T.eq("X9g mm scale, no grain, wetAt returns SCS source", (function()
        W.scale = "mm"
        local sys, m = bound({ day = 100 })
        W.moisture, W.grain = 0.72, nil
        local wet, source = m:wetAt({ fieldId = 1, x = 0, z = 0 }, { isWet = false })
        W.scale, W.moisture, W.grain = "old", nil, nil
        return tostring(wet) .. "/" .. tostring(source)
    end)(), "true/SCS")
    T.eq("X13 mm scale, grain 2 m (the fine map): wet from SCS at 0.72", tostring(spreads("mm", 0.72, 2)), "true")
    T.eq("X14 mm scale, a point with no field (fieldId nil): the weather flag, source WEATHER", (function()
        W.scale = "mm"
        local sys, m = bound({ day = 100 })
        W.moisture, W.grain = 0.9, 0.05
        local wet, source = m:wetAt({ fieldId = nil, x = 0, z = 0 }, { isWet = false })
        W.scale, W.moisture, W.grain = "old", nil, nil
        return tostring(wet) .. "/" .. tostring(source)
    end)(), "false/WEATHER")
    T.eq("X15 mm scale, SCS answers a value out of range (1.5): the weather flag", (function()
        W.scale = "mm"
        local sys, m = bound({ day = 100 })
        W.moisture, W.grain = 1.5, 10
        local wet, source = m:wetAt({ fieldId = 1, x = 0, z = 0 }, { isWet = false })
        W.scale, W.moisture, W.grain = "old", nil, nil
        return tostring(wet) .. "/" .. tostring(source)
    end)(), "false/WEATHER")
    T.eq("X10 mm scale, no moisture fact (nil), dry weather: the weather flag, nothing spreads", tostring(spreads("mm", nil)), "false")
    T.eq("X11 the weather fallback is unchanged: no SCS, a wet-weather day spreads",
        (function()
            g_currentMission = nil
            local sys, m = bound({ day = 100 })
            put(m, 10, 10, live({ diseaseName = X, pressure = 50 }))
            local dest = put(m, 11, 10, live())
            g_currentMission.cropStressManager = nil
            RAIN.scale = 1.0
            newDay(sys, 101)
            tick(sys)
            return tostring(dest.diseaseName == X)
        end)(), "true")
    T.eq("X12 the model's own reader: mm scale 0.72 returns wet from SCS", (function()
        W.scale = "mm"
        local sys, m = bound({ day = 100 })
        W.scale, W.moisture, W.grain = "mm", 0.72, 0.05
        local wet, source = m:wetAt({ fieldId = 1, x = 0, z = 0 }, { isWet = false })
        W.scale, W.moisture, W.grain = "old", nil, nil
        return tostring(wet) .. "/" .. tostring(source)
    end)(), "true/SCS")
end)
