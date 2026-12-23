-- =========================================================
-- FS25 Realistic Soil & Fertilizer (Settings GUI)
-- =========================================================
-- Author: TisonK (modified)
-- =========================================================
---@class SoilSettingsGUI

SoilSettingsGUI = SoilSettingsGUI or {}
local SoilSettingsGUI_mt = Class(SoilSettingsGUI)

-- Route a setting change through the network layer so all MP clients are notified.
-- Falls back to direct mutation only when the network layer is not yet ready.
local function requestSettingChange(settingId, value)
    if SoilNetworkEvents_RequestSettingChange then
        SoilNetworkEvents_RequestSettingChange(settingId, value)
    else
        local settings = g_SoilFertilityManager.settings
        if type(settings.noteExplicitChange) == "function" then settings:noteExplicitChange(settingId) end
        settings[settingId] = value
        settings:save()
    end
end

-- Returns a refusal message when bypass/soften console commands are locked at the current
-- difficulty (Realistic/Hardcore), or nil when allowed (Simple). Mirrors the settings-panel
-- lock so no surface (panel, console, hotkey) can soften the sim above Simple. Policy lives
-- in Settings:allowsBypassTools().
local function bypassLockedMsg()
    local s = g_SoilFertilityManager and g_SoilFertilityManager.settings
    if s and s.allowsBypassTools and not s:allowsBypassTools() then
        return string.format("Locked on %s difficulty. Available on Simple only.", s:getDifficultyName())
    end
    return nil
end

function SoilSettingsGUI.new()
    local self = setmetatable({}, SoilSettingsGUI_mt)
    return self
end

function SoilSettingsGUI:registerConsoleCommands()
    addConsoleCommand("SoilSetDifficulty", "Set difficulty (1=Simple, 2=Realistic, 3=Hardcore)", "consoleCommandSetDifficulty", self)
    addConsoleCommand("SoilEnable", "Enable Soil Mod", "consoleCommandSoilEnable", self)
    addConsoleCommand("SoilDisable", "Disable Soil Mod", "consoleCommandSoilDisable", self)
    addConsoleCommand("SoilSetFertility", "Enable/disable fertility system (true/false)", "consoleCommandSetFertility", self)
    addConsoleCommand("SoilSetNutrients", "Enable/disable nutrient cycles (true/false)", "consoleCommandSetNutrients", self)
    addConsoleCommand("SoilSetFertilizerCosts", "Enable/disable fertilizer costs (true/false)", "consoleCommandSetFertilizerCosts", self)
    addConsoleCommand("SoilSetNotifications", "Enable/disable notifications (true/false)", "consoleCommandSetNotifications", self)
    addConsoleCommand("SoilSetSeasonalEffects", "Enable/disable seasonal effects (true/false)", "consoleCommandSetSeasonalEffects", self)
    addConsoleCommand("SoilSetRainEffects", "Enable/disable rain effects (true/false)", "consoleCommandSetRainEffects", self)
    addConsoleCommand("SoilSetPlowingBonus", "Enable/disable plowing bonus (true/false)", "consoleCommandSetPlowingBonus", self)
    addConsoleCommand("SoilShowSettings", "Show current settings", "consoleCommandShowSettings", self)
    addConsoleCommand("SoilFieldInfo", "Show field soil information (fieldId)", "consoleCommandFieldInfo", self)
    addConsoleCommand("SoilFieldForecast", "Show yield forecast for field", "consoleCommandFieldForecast", self)
    addConsoleCommand("SoilListFields", "List all fields with soil data", "consoleCommandListFields", self)
    addConsoleCommand("SoilResetSettings", "Reset all settings to defaults", "consoleCommandResetSettings", self)
    addConsoleCommand("SoilSaveData", "Force save soil data", "consoleCommandSaveData", self)
    addConsoleCommand("SoilDebug", "Toggle debug mode", "consoleCommandDebug", self)
    addConsoleCommand("SoilDrainVehicle", "Drain custom fertilizer from current vehicle/implements (50% refund)", "consoleCommandDrainVehicle", self)
    addConsoleCommand("soilSetState", "Set field state: soilSetState <fieldId> <N> <P> <K> <pH> <OM>", "consoleCommandSetState", self)
    addConsoleCommand("soilRecoverField", "Recover field to default values: soilRecoverField [fieldId]", "consoleCommandRecoverField", self)
    addConsoleCommand("SoilRerollFields", "Re-roll starting soil (N/P/K/pH/OM) for all fields with the new regional variation (#632)", "consoleCommandRerollFields", self)
    addConsoleCommand("SoilReliefCheck", "SF-20: run the relief acceptance checks on a field (direction/magnitude/conservation)", "consoleCommandReliefCheck", self)
    addConsoleCommand("SoilRerollUnownedFields", "Re-roll starting soil only for fields no farm owns (keeps every farm's soil) (#632)", "consoleCommandRerollUnownedFields", self)
    addConsoleCommand("SoilBlacklistField", "FieldSentry: sleep/wake a field's soil sim: SoilBlacklistField <fieldId> [true|false] (#651)", "consoleCommandBlacklistField", self)
    addConsoleCommand("SoilFieldSentry", "FieldSentry: show a field's sim status, or list all slept fields: SoilFieldSentry [fieldId] (#651)", "consoleCommandFieldSentry", self)
    addConsoleCommand("SoilMeadowField", "FieldSentry: flag/clear a field as meadow (grassland profile): SoilMeadowField <fieldId> [true|false] (#651)", "consoleCommandMeadowField", self)
    addConsoleCommand("SoilDecoField", "FieldSentry: flag/clear a field as decorative/fake (sim frozen): SoilDecoField <fieldId> [true|false] (#651)", "consoleCommandDecoField", self)
    addConsoleCommand("SoilScout", "Scout a field for disease: SoilScout [fieldId] (defaults to current field)", "consoleCommandScout", self)
    addConsoleCommand("SoilBlendCheck", "CD-12: verify all 28 tank mixes registered correctly in the engine", "consoleCommandBlendCheck", self)
    addConsoleCommand("SoilResistance", "Show per-MOA fungicide resistance + CD-11 bands: SoilResistance [fieldId]", "consoleCommandResistance", self)
    addConsoleCommand("SoilResistanceTest", "TEST the F66 per-pass meter: SoilResistanceTest [chemical] [passes] [fieldId]", "consoleCommandResistanceTest", self)
    addConsoleCommand("SoilTreat", "Apply a fungicide: SoilTreat <chemical> [fieldId]  (e.g. SoilTreat AZOXYSTROBIN)", "consoleCommandTreat", self)
    addConsoleCommand("SoilFungicides", "List fungicides, or recommendations for a disease: SoilFungicides [diseaseId]", "consoleCommandFungicides", self)
    addConsoleCommand("SoilSetDisease", "TEST: force disease on the current field: SoilSetDisease <pressure 0-100> [diseaseId]", "consoleCommandSetDisease", self)
    addConsoleCommand("SoilSetDiseaseDifficulty", "Set disease difficulty (1=Easy, 2=Normal, 3=Hard)", "consoleCommandSetDiseaseDifficulty", self)
    addConsoleCommand("SoilAddCrop", "Add a custom crop to the tuning table (seeded from generic defaults): SoilAddCrop <name> (#717)", "consoleCommandAddCrop", self)
    -- REFINED: per-pixel value map debug commands
    addConsoleCommand("SoilVmStats", "REFINED: show per-pixel value map status (resolution, layers)", "consoleCommandVmStats", self)
    addConsoleCommand("SoilMaterialBench", "SF-43/49: time ms per engine call for the ground-material passes: SoilMaterialBench [fieldId] [iterations]", "consoleCommandMaterialBench", self)
    addConsoleCommand("SoilVersionShow", "Show the version / What's New dialog (preview the changelog UI)", "consoleCommandShowVersion", self)
    addConsoleCommand("SoilVmRead", "REFINED: read value map layers at a position: SoilVmRead [x z] (defaults to player/vehicle position)", "consoleCommandVmRead", self)
    addConsoleCommand("SoilVmPaint", "REFINED: paint a value at a position: SoilVmPaint <layer> <value> [radius] [x z] (layer: nitrogen|phosphorus|potassium|pH|organicMatter|compaction)", "consoleCommandVmPaint", self)
    addConsoleCommand("SoilVmReseed", "REFINED: force-reseed all fields into the value maps from field averages (+noise)", "consoleCommandVmReseed", self)
    addConsoleCommand("SoilProbe741", "TEMP #741: dump HarvestMission methods + a live instance to log.txt", "consoleProbe741", self)
    addConsoleCommand("SoilProbeWeather", "TEMP WeatherGuard: dump the base weather + forecast API to log.txt (run on HOST and CLIENT, then diff)", "consoleProbeWeather", self)
    addConsoleCommand("soilfertility", "Show all soil commands", "consoleCommandHelp", self)
    addConsoleCommand("soilStatus", "Show mod status (mode, role, enabled, settings, ground)", "consoleCommandStatus", self)

    SoilLogger.info("Console commands registered")
end

-- ── TEMP #741 PROBE (remove after we capture the HarvestMission hook) ──────
-- HarvestMission is withheld from the SDK dump, so introspect the live global
-- class + a live instance to find the deposit/success method and the liters fields.
function SoilSettingsGUI:consoleProbe741()
    local function P(...)
        local t = {}
        for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end
        print("SF741PROBE: " .. table.concat(t, "  "))
    end
    local H = HarvestMission
    if not H then P("no HarvestMission global"); return "SF741PROBE: no HarvestMission global" end

    -- Source file:line of the key methods (tells us where the bodies live).
    if debug and debug.getinfo then
        for _, n in ipairs({ "fillSold", "getMaxCutLiters", "getCompletion", "finish", "validate", "getStealingCosts" }) do
            local f = H[n]
            if type(f) == "function" then
                local ok, info = pcall(debug.getinfo, f, "S")
                if ok and info then P("src", n, "=", (info.short_src or info.source), ":", info.linedefined) end
            end
        end
    end

    -- Enumerate EVERY active mission so we SEE what is present (no guessing on the type string).
    local target
    local mm = g_missionManager
    if mm and mm.missions then
        P("-- all active missions (", #mm.missions, ") --")
        for i, m in ipairs(mm.missions) do
            local tn, isHarv = "?", false
            pcall(function() tn = (m.getMissionTypeName and m:getMissionTypeName()) or "?" end)
            pcall(function() isHarv = (m.isa and m:isa(H)) or false end)
            local hasMax = type(m.getMaxCutLiters) == "function"
            P("  mission", i, "type=", tn, "isaHarvest=", isHarv, "hasGetMaxCutLiters=", hasMax)
            if not target and (isHarv or tn == "HarvestMission" or hasMax) then target = m end
        end
    else
        P("no g_missionManager.missions")
    end

    if not target then
        P("(no harvest mission found -- accept a Harvesting contract, keep it RUNNING, then re-run)")
        P("=== end probe ==="); return "SF741PROBE: no harvest mission (see log)"
    end

    P("-- TARGET harvest mission instance fields --")
    for k, v in pairs(target) do
        local ty = type(v)
        P("  field", k, "=", (ty == "table" or ty == "function") and ty or v)
    end
    if type(target.harvest) == "table" then
        for k, v in pairs(target.harvest) do P("  harvest.", k, "=", (type(v) == "table") and "table" or v) end
    end
    local ok1, maxLit = pcall(function() return target.getMaxCutLiters and target:getMaxCutLiters() end)
    P("  eval getMaxCutLiters() =", ok1 and tostring(maxLit) or "err")
    local ok2, comp = pcall(function() return target.getCompletion and target:getCompletion() end)
    P("  eval getCompletion() =", ok2 and tostring(comp) or "err")
    P("=== end probe ===")
    return "SF741PROBE written to log.txt"
end

-- ── TEMP WeatherGuard PROBE (the WG-1 build-gating confirm) ───────────────
-- Weather / WeatherForecast are withheld from the SDK dump, the LUADOC and
-- lua-scripting (exactly like HarvestMission was for #741), so introspect the
-- live objects instead of guessing.
--
-- HOW TO ANSWER THE MP SYNC QUESTION: run this on the DEDICATED SERVER and on
-- a joined CLIENT at the same in-game time, then diff the two FINGERPRINT
-- lines. Identical fingerprint = the forecast is engine-replicated and the
-- WeatherGuard forecast getters are safe to advertise on all peers. Divergent
-- fingerprint = the forecast is per-peer and WeatherGuard has to read it
-- server-side and sync it.
function SoilSettingsGUI:consoleProbeWeather()
    local function P(...)
        local t = {}
        for i = 1, select("#", ...) do t[i] = tostring(select(i, ...)) end
        print("SFWGPROBE: " .. table.concat(t, "  "))
    end

    local env = g_currentMission and g_currentMission.environment
    if not env then P("no g_currentMission.environment"); return "SFWGPROBE: no environment" end

    P("=== peer role ===")
    local dyn = g_currentMission.missionDynamicInfo
    P("  isServer=", g_currentMission.isServer, " isClient=", g_currentMission.isClient,
      " isMP=", dyn and dyn.isMultiplayer, " isDedicated=", dyn and dyn.isDedicatedServer)

    P("=== calendar (the getClimate season confirm) ===")
    P("  currentDay=", env.currentDay, " monotonicDay=", env.currentMonotonicDay,
      " dayTime=", env.dayTime, " currentPeriod=", env.currentPeriod, " daysPerPeriod=", env.daysPerPeriod)
    P("  currentSeason=", env.currentSeason, " (type ", type(env.currentSeason), ")")
    if Season then
        for _, n in ipairs({ "SPRING", "SUMMER", "AUTUMN", "WINTER", "NUM_SEASONS" }) do
            P("  Season." .. n .. " =", Season[n])
        end
    else
        P("  no Season global")
    end

    local w = env.weather
    if not w then P("no environment.weather"); P("=== end probe ==="); return "SFWGPROBE: no weather" end

    P("=== weather object: candidate methods (present/absent) ===")
    for _, n in ipairs({ "getRainFallScale", "getIsRaining", "getWeatherTypeAtTime",
                         "getWeatherObjectByIndex", "getForecastInstanceVariation",
                         "getCurrentTemperature", "getTemperature", "getIsWeatherActive" }) do
        P("  w." .. n .. " =", type(w[n]))
    end
    P("  w.currentWeather =", tostring(w.currentWeather), " (suspected no-op field)")
    P("  w.weatherType    =", tostring(w.weatherType))

    P("=== live current-sky reads ===")
    local function ev(label, fn)
        local ok, v = pcall(fn)
        P("  " .. label .. " =", ok and tostring(v) or ("ERR " .. tostring(v)))
    end
    ev("getRainFallScale()", function() return w:getRainFallScale() end)
    ev("getIsRaining()",     function() return w:getIsRaining() end)
    ev("cloudCoverage",      function() return env.cloudUpdater:getCloudCoverage() end)
    ev("temperatureAtTime",  function() return w.temperatureUpdater:getTemperatureAtTime(env.dayTime) end)
    ev("weatherTypeAtTime(now)", function()
        return w:getWeatherTypeAtTime(env.currentMonotonicDay or env.currentDay, env.dayTime)
    end)

    P("=== forecast surface ===")
    P("  w.forecast =", type(w.forecast), "  w.forecastItems =", type(w.forecastItems),
      " count=", w.forecastItems and #w.forecastItems or "n/a")
    if type(w.forecast) == "table" then
        for _, n in ipairs({ "dataForTime", "getHourlyForecast", "fillWeatherForecast", "getForecast" }) do
            P("  w.forecast." .. n .. " =", type(w.forecast[n]))
        end
        for k, v in pairs(w.forecast) do
            local ty = type(v)
            P("  forecast field", k, "=", (ty == "table" or ty == "function") and ty or v)
        end
    end

    -- The native horizon: how far ahead the base game actually fills.
    -- This is the "how many days without RealisticWeather" confirm.
    local items = w.forecastItems
    if type(items) == "table" and #items > 0 then
        local baseDay = env.currentMonotonicDay or env.currentDay or 1
        local first, last = items[1], items[#items]
        local lastEndDay = (tonumber(last.startDay) or baseDay)
            + ((tonumber(last.startDayTime) or 0) + (tonumber(last.duration) or 0)) / 86400000
        P("  NATIVE HORIZON: items=", #items, " firstStartDay=", first.startDay,
          " lastEndDay~=", string.format("%.2f", lastEndDay),
          " daysAhead~=", string.format("%.2f", lastEndDay - baseDay))

        P("  -- first 10 forecast items --")
        local fp = {}
        for i = 1, math.min(10, #items) do
            local it = items[i]
            local wt = "?"
            pcall(function()
                local obj = w:getWeatherObjectByIndex(it.season, it.objectIndex)
                wt = obj and obj.weatherType or "?"
            end)
            local rain = "?"
            pcall(function()
                local v = w:getForecastInstanceVariation(it)
                rain = v and v.rain and v.rain.rainfallScale or "?"
            end)
            P("   [", i, "] startDay=", it.startDay, " startDayTime=", it.startDayTime,
              " dur=", it.duration, " season=", it.season, " objIdx=", it.objectIndex,
              " weatherType=", wt, " rainfallScale=", rain)
            fp[i] = tostring(it.startDay) .. ":" .. tostring(it.startDayTime)
                 .. ":" .. tostring(it.objectIndex) .. ":" .. tostring(it.season)
            if i == 1 then
                for k, v in pairs(it) do
                    P("     item1 field", k, "=", (type(v) == "table") and "table" or v)
                end
            end
        end
        -- THE MP DIFF LINE: compare this single line between host and client.
        P("  FINGERPRINT day=", baseDay, " | ", table.concat(fp, " , "))
    else
        P("  no forecastItems on this map (WeatherForecastHUD guards for exactly this)")
    end

    -- The documented path, tested head-on so we can say which one is real.
    P("=== forecast:dataForTime path (documented route) ===")
    if type(w.forecast) == "table" and type(w.forecast.dataForTime) == "function" then
        local baseDay = env.currentMonotonicDay or env.currentDay or 1
        for _, d in ipairs({ 0, 1, 3, 7, 9, 14 }) do
            local ok, obj = pcall(function() return w.forecast:dataForTime(baseDay + d, env.dayTime) end)
            local rain = "?"
            if ok and obj then
                pcall(function()
                    local v = w:getForecastInstanceVariation(obj)
                    rain = v and v.rain and v.rain.rainfallScale or "?"
                end)
            end
            P("  +", d, "d -> obj=", ok and tostring(obj) or ("ERR " .. tostring(obj)), " rainfallScale=", rain)
        end
    else
        P("  forecast:dataForTime NOT present (the forecastItems path is the real one)")
    end

    P("=== end probe ===")
    return "SFWGPROBE written to log.txt -- run on HOST and CLIENT, then diff the FINGERPRINT line"
end

-- ── REFINED: value map debug commands ─────────────────────

-- World position of the local player or controlled vehicle (nil when unknown).
local function sfGetDebugPosition()
    local veh = g_currentMission and g_currentMission.controlledVehicle
    if veh and veh.rootNode then
        local ok, x, _, z = pcall(getWorldTranslation, veh.rootNode)
        if ok and x then return x, z end
    end
    local player = g_localPlayer or (g_currentMission and g_currentMission.player)
    if player then
        if player.getPosition then
            local ok, x, _, z = pcall(function() return player:getPosition() end)
            if ok and x then return x, z end
        end
        if player.rootNode then
            local ok, x, _, z = pcall(getWorldTranslation, player.rootNode)
            if ok and x then return x, z end
        end
    end
    return nil, nil
end

local function sfGetValueMapsForConsole()
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    local vm = soilSys and soilSys.valueMaps
    if not vm then return nil, "SoilValueMaps module not loaded" end
    if not vm.available then return nil, "SoilValueMaps not available (see log for init warnings)" end
    return vm, nil
end

function SoilSettingsGUI:consoleCommandVmStats()
    local vm, err = sfGetValueMapsForConsole()
    if not vm then return err end
    return vm:getDebugStats()
end

--- [SF-43 / SF-49 FAMILY GATE] Measure milliseconds per engine call for the
--- ground-material passes, against a real field polygon, in-game.
---
--- The family gate is "milliseconds per engine call on the largest supported map",
--- and no member of the package may be declared DONE until that number exists.
--- Call COUNTS are asserted in the bench; this is the other half.
---
--- Non-destructive by construction: it REFUSES on a field that already carries
--- material records, paints its own pixels, and clears them again afterwards. The
--- two material layers hold no player data, so its scratch space is its own.
---
--- Timing uses getTimeSec() (seconds, float) - the pattern proven in the reference
--- scripting corpus, `(endTime - startTime) * 1000` for milliseconds.
function SoilSettingsGUI:consoleCommandMaterialBench(fieldIdArg, iterArg)
    if g_server == nil then return "Material bench is server-only" end
    if getTimeSec == nil then return "getTimeSec() unavailable on this build - cannot time" end

    local vm, err = sfGetValueMapsForConsole()
    if not vm then return err end
    if vm.applyRawDeltaToPolygonBand == nil then
        return "This SoilValueMaps has no SF-49 banded delta (community-fork collision?)"
    end

    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if soilSys == nil then return "Soil system not available" end

    -- Resolve the field: explicit id, else the one under the player.
    local fieldId = tonumber(fieldIdArg)
    if fieldId == nil and soilSys.soilHUD ~= nil then
        local ok, cur = pcall(function() return soilSys.soilHUD:detectCurrentFieldId() end)
        if ok then fieldId = cur end
    end
    if fieldId == nil then
        return "No field: pass one (SoilMaterialBench <fieldId> [iterations]) or stand on a field"
    end

    local field = soilSys.fieldData and soilSys.fieldData[fieldId]
    local okV, verts = pcall(function() return soilSys:_getFieldPolyVerts(fieldId, field) end)
    if not okV or verts == nil or #verts < 3 then
        return string.format("Field %s has no usable polygon", tostring(fieldId))
    end

    local AGE, WET = "materialAge", "materialWetness"
    local RAW_MAX = SoilValueMaps.RAW_MAX

    -- Never clobber real records.
    local occupied = vm:hasAnyInBand(AGE, verts, 1, RAW_MAX)
    if occupied == nil then return "Band probe refused (polygon ops unavailable) - cannot bench safely" end
    if occupied then
        return string.format("Field %d already carries material records - refusing to bench on it", fieldId)
    end

    local iterations = math.max(1, math.min(200, math.floor(tonumber(iterArg) or 10)))

    local function timeIt(label, fn)
        local t0 = getTimeSec()
        for _ = 1, iterations do fn() end
        local t1 = getTimeSec()
        return { label = label, ms = ((t1 - t0) * 1000) / iterations }
    end

    -- Paint scratch pixels so every pass has real work to do.
    vm:setPolygonWhere(AGE, verts, 1, 0, 0)
    vm:setPolygonWhere(WET, verts, 153, 0, 0)   -- ~60 percent, the top phase band

    local rows = {}
    rows[#rows + 1] = timeIt("age tick (whole-layer +1, the daily call)", function()
        vm:applyRawDeltaToLayer(AGE, 1, 1, RAW_MAX - 1)
    end)
    rows[#rows + 1] = timeIt("age catch-up (+30, add + saturating pass)", function()
        vm:applyRawDeltaToLayer(AGE, 30, 1, RAW_MAX - 1)
    end)
    rows[#rows + 1] = timeIt("drying band (polygon, -64 raw)", function()
        vm:applyRawDeltaToPolygonBand(WET, verts, -64, 32, RAW_MAX, { floorTo = 32 })
    end)
    rows[#rows + 1] = timeIt("rain add (polygon, +38 raw)", function()
        vm:applyRawDeltaToPolygonBand(WET, verts, 38, 32, RAW_MAX)
    end)
    rows[#rows + 1] = timeIt("band probe (inheritance / presence)", function()
        vm:hasAnyInBand(AGE, verts, 1, RAW_MAX)
    end)
    rows[#rows + 1] = timeIt("banded average (the collector's read)", function()
        vm:readAverageRawInBand(WET, verts, 32, RAW_MAX)
    end)
    rows[#rows + 1] = timeIt("aimed write (birth / inheritance)", function()
        vm:setPolygonWhere(AGE, verts, 1, 0, 0)
    end)

    -- Put the scratch space back.
    vm:clearPolygonWhere(AGE, verts, 1, RAW_MAX)
    vm:clearPolygonWhere(WET, verts, 1, RAW_MAX)

    local out = {
        string.format("MATERIAL FAMILY GATE - field %d, %d iteration(s), %dpx / %.0fm (%.1f m/px)",
            fieldId, iterations, vm.resolution, vm.terrainSize, vm.terrainSize / vm.resolution),
        string.format("  capability: executeAdd=%s polygonOps=%s",
            tostring(vm.hasExecuteAdd), tostring(vm.hasPolygonOps)),
    }
    local worst = 0
    for _, r in ipairs(rows) do
        out[#out + 1] = string.format("  %-42s %7.3f ms/call", r.label, r.ms)
        if r.ms > worst then worst = r.ms end
    end

    -- The projected daily bill, stating the LINEAR term rather than hiding it.
    local activeFields = 0
    local md = soilSys.materialDown
    if md ~= nil and md.enumerateActiveFields ~= nil then
        activeFields = md:enumerateActiveFields(function() end)
    end
    local perField = 3   -- three drying phase bands
    out[#out + 1] = string.format(
        "  daily bill: 1 age tick + 1 rain + (%d phases x %d field(s) with material) = %d call(s)",
        perField, activeFields, 2 + perField * activeFields)
    out[#out + 1] = string.format("  worst single call: %.3f ms", worst)
    out[#out + 1] = "  NOTE: cost is linear in FIELDS CARRYING MATERIAL, not flat across soil classes."

    -- The console echoes the return value, so log a COMPACT line rather than the
    -- whole block: printing both put the same nine lines in the log twice.
    SoilLogger.info("[family gate] field %d @%dpx: ageTick=%.3fms catchUp=%.3fms dryBand=%.3fms probe=%.3fms read=%.3fms",
        fieldId, vm.resolution, rows[1].ms, rows[2].ms, rows[3].ms, rows[5].ms, rows[6].ms)
    return table.concat(out, "\n")
end

function SoilSettingsGUI:consoleCommandVmRead(xArg, zArg)
    local vm, err = sfGetValueMapsForConsole()
    if not vm then return err end

    local x, z = tonumber(xArg), tonumber(zArg)
    if not x or not z then
        x, z = sfGetDebugPosition()
        if not x then return "No position: pass coordinates (SoilVmRead <x> <z>) or enter a vehicle" end
    end

    local lines = { string.format("Value maps at (%.1f, %.1f):", x, z) }
    for _, def in ipairs(SoilValueMaps.LAYER_DEFS) do
        local v = vm:readValueAtWorld(def.key, x, z)
        lines[#lines + 1] = string.format("  %-14s = %s", def.key,
            v and string.format("%.2f", v) or "no data")
    end
    return table.concat(lines, "\n")
end

function SoilSettingsGUI:consoleCommandVmPaint(layerKey, valueArg, radiusArg, xArg, zArg)
    local vm, err = sfGetValueMapsForConsole()
    if not vm then return err end

    if not layerKey or not vm:getLayerEntry(layerKey) then
        return "Usage: SoilVmPaint <layer> <value> [radius] [x z]\nLayers: nitrogen, phosphorus, potassium, pH, organicMatter, compaction"
    end
    local value = tonumber(valueArg)
    if not value then return "Invalid value: " .. tostring(valueArg) end
    local radius = tonumber(radiusArg) or 5

    local x, z = tonumber(xArg), tonumber(zArg)
    if not x or not z then
        x, z = sfGetDebugPosition()
        if not x then return "No position: pass coordinates or enter a vehicle" end
    end

    vm:writeValueAtWorld(layerKey, x, z, value, radius)
    local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
    if minimapLayer then minimapLayer:markDirty() end
    local mapOverlay = g_SoilFertilityManager and g_SoilFertilityManager.soilMapOverlay
    if mapOverlay then mapOverlay:requestRefresh() end
    return string.format("Painted %s=%.2f at (%.1f, %.1f) r=%.1fm", layerKey, value, x, z, radius)
end

function SoilSettingsGUI:consoleCommandVmReseed()
    local soilSys = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
    if not soilSys or not soilSys.seedValueMaps then return "Soil system not ready" end
    soilSys:seedValueMaps(true)
    local minimapLayer = g_SoilFertilityManager and g_SoilFertilityManager.soilMinimapLayer
    if minimapLayer then minimapLayer:markDirty() end
    local mapOverlay = g_SoilFertilityManager and g_SoilFertilityManager.soilMapOverlay
    if mapOverlay then mapOverlay:requestRefresh() end
    return "Value maps reseeded from field data (forced)"
end

function SoilSettingsGUI:consoleCommandHelp()
    print("=== Soil & Fertilizer Mod Console Commands ===")
    print("soilfertility - Show this help")
    print("soilStatus - Show mod status (mode, role, enabled, settings, ground)")
    print("SoilEnable/Disable - Toggle mod")
    print("SoilSetDifficulty 1|2|3 - Set difficulty")
    print("SoilSetFertility true|false - Toggle fertility system")
    print("SoilSetNutrients true|false - Toggle nutrient cycles")
    print("SoilSetFertilizerCosts true|false - Toggle fertilizer costs")
    print("SoilSetNotifications true|false - Toggle notifications")
    print("SoilSetSeasonalEffects true|false - Toggle seasonal effects")
    print("SoilSetRainEffects true|false - Toggle rain effects")
    print("SoilSetPlowingBonus true|false - Toggle plowing bonus")
    print("SoilShowSettings - Show current settings")
    print("SoilFieldInfo <fieldId> - Show soil info for field")
    print("SoilFieldForecast <fieldId> - Show yield forecast for field")
    print("SoilListFields - List all fields with soil data")
    print("SoilResetSettings - Reset to defaults")
    print("SoilSaveData - Force save soil data")
    print("SoilDebug - Toggle debug mode")
    print("SoilDrainVehicle - Drain custom fertilizer from vehicle/implements (50% refund)")
    print("soilSetState <fieldId> <N> <P> <K> <pH> <OM> - Set state for a field")
    print("soilRecoverField [fieldId] - Recover field to default values")
    print("SoilVmStats - REFINED: per-pixel value map status")
    print("SoilVmRead [x z] - REFINED: read value maps at position")
    print("SoilVmPaint <layer> <value> [radius] [x z] - REFINED: paint value map")
    print("SoilVmReseed - REFINED: force-reseed value maps from field data")
    print("SoilRerollFields - Re-roll starting soil for all fields (new regional variation)")
    print("SoilRerollUnownedFields - Re-roll starting soil for fields no farm owns (keeps every farm's)")
    print("SoilBlacklistField <fieldId> [true|false] - FieldSentry: sleep/wake a field's soil sim (#651)")
    print("SoilFieldSentry [fieldId] - FieldSentry: show a field's sim status, or list slept fields (#651)")
    print("SoilMeadowField <fieldId> [true|false] - FieldSentry: flag/clear a field as meadow (#651)")
    print("SoilDecoField <fieldId> [true|false] - FieldSentry: flag/clear a field as decorative/fake (#651)")
    print("SoilAddCrop <name> - Add a custom crop to the Crop Tuning Editor (#717)")
    print("SoilBlendCheck - CD-12: verify all 28 tank mixes registered in the engine")
    print("SoilResistance [fieldId] - Per-MOA fungicide resistance + CD-11 bands")
    print("SoilResistanceTest [chemical] [passes] [fieldId] - TEST the F66 per-pass meter")
    print("==============================================")
    return "Type 'soilfertility' for more info"
end

-- =========================================================
-- FieldSentry (#651) console commands
-- =========================================================

--- SoilBlacklistField <fieldId> [true|false]
--- Manually puts a field's soil simulation to sleep (or wakes it). A slept field
--- keeps its current soil values frozen and is skipped by the daily sim.
function SoilSettingsGUI:consoleCommandBlacklistField(fieldId, state)
    if not FieldSentry_API then return "Error: FieldSentry not initialized" end

    local fid = tonumber(fieldId)
    if not fid then return "Usage: SoilBlacklistField <fieldId> [true|false]" end

    -- Field data lives on the server; toggling on a client would desync until MP sync
    -- lands (Phase 1 is server/SP only - see issue #651 rollout).
    local isServer = g_currentMission and g_currentMission:getIsServer()
    if not isServer then
        return "FieldSentry toggles must be run on the server/host (it owns the field data)."
    end

    -- Determine the target value, then apply+broadcast through the MP-aware wrapper
    -- so clients mirror it (the wrapper applies directly on the host).
    local newVal
    if state == nil then
        newVal = not FieldSentry_API.isFieldManual(fid)
    else
        local s = tostring(state):lower()
        newVal = (s == "true" or s == "1" or s == "on")
    end
    SoilNetworkEvents_SendFieldSentryToggle(fid, newVal)

    return string.format("Field %d soil sim is now %s.", fid,
        newVal and "ASLEEP (manual blacklist) - values frozen" or "ACTIVE")
end

--- SoilFieldSentry [fieldId]
--- With a fieldId: print that field's FieldSentry status + reason.
--- Without one: list every manually slept field.
function SoilSettingsGUI:consoleCommandFieldSentry(fieldId)
    if not FieldSentry_API then return "Error: FieldSentry not initialized" end

    local fid = tonumber(fieldId)
    if fid then
        local s = FieldSentry_API.getUIStatus(fid)
        print(string.format(
            "=== FieldSentry: Field %d ===\nSim disabled: %s\nReason: %s\nMeadow: %s\n============================",
            fid,
            s.isSimulationDisabled and "yes" or "no",
            s.reasonName,
            s.isMeadow and "yes" or "no"))
        return string.format("Field %d: %s (%s)", fid,
            s.isSimulationDisabled and "asleep" or "active", s.reasonName)
    end

    local list = FieldSentry_API.getManualBlacklist()
    if #list == 0 then return "FieldSentry: no fields are manually slept." end
    return "FieldSentry: slept fields -> " .. table.concat(list, ", ")
end

--- SoilMeadowField <fieldId> [true|false]
--- Flags a field as a meadow (or clears it). A meadow still simulates, but on grassland
--- rules: gentle nutrient regrowth, slow pH drift, no rotation/seasonal-harvest penalties.
function SoilSettingsGUI:consoleCommandMeadowField(fieldId, state)
    if not FieldSentry_API then return "Error: FieldSentry not initialized" end

    local fid = tonumber(fieldId)
    if not fid then return "Usage: SoilMeadowField <fieldId> [true|false]" end

    local isServer = g_currentMission and g_currentMission:getIsServer()
    if not isServer then
        return "FieldSentry toggles must be run on the server/host (it owns the field data)."
    end

    local newVal
    if state == nil then
        newVal = not FieldSentry_API.isFieldMeadow(fid)
    else
        local s = tostring(state):lower()
        newVal = (s == "true" or s == "1" or s == "on")
    end
    SoilNetworkEvents_SendFieldMeadowToggle(fid, newVal)

    return string.format("Field %d is now %s.", fid,
        newVal and "a MEADOW (grassland profile)" or "normal cropland")
end

--- SoilDecoField <fieldId> [true|false]
--- Flags a field as decorative / fake (or clears it). A deco field is masked: its soil
--- freezes and the daily sim skips it. Deterministic author/player intent.
function SoilSettingsGUI:consoleCommandDecoField(fieldId, state)
    if not FieldSentry_API then return "Error: FieldSentry not initialized" end

    local fid = tonumber(fieldId)
    if not fid then return "Usage: SoilDecoField <fieldId> [true|false]" end

    local isServer = g_currentMission and g_currentMission:getIsServer()
    if not isServer then
        return "FieldSentry toggles must be run on the server/host (it owns the field data)."
    end

    local newVal
    if state == nil then
        newVal = not FieldSentry_API.isFieldDeco(fid)
    else
        local s = tostring(state):lower()
        newVal = (s == "true" or s == "1" or s == "on")
    end
    FieldSentry_API.markDecoField(fid, newVal)

    return string.format("Field %d is now %s.", fid,
        newVal and "DECORATIVE (sim frozen)" or "a normal field")
end

function SoilSettingsGUI:consoleCommandSetDifficulty(difficulty)
    local diff = tonumber(difficulty)
    if not diff or diff < 1 or diff > 3 then
        SoilLogger.warning("Invalid difficulty. Use 1 (Simple), 2 (Realistic), or 3 (Hardcore)")
        return "Invalid difficulty"
    end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        requestSettingChange("difficulty", diff)
        local diffNames = {[1]="Simple", [2]="Realistic", [3]="Hardcore"}
        return string.format("Difficulty set to: %s", diffNames[diff] or tostring(diff))
    end
    return "Error: Soil Mod not initialized"
end

-- ── Disease & chemical console commands ──────────────────────────────────

-- Resolve a target field id from an optional argument, falling back to the field
-- the player is currently standing on (via the HUD's detector).
local function resolveDiseaseFieldId(arg)
    local fid = tonumber(arg)
    if fid then return fid end
    local hud = g_SoilFertilityManager and g_SoilFertilityManager.soilHUD
    if hud then
        if hud.detectCurrentFieldId then
            local ok, cur = pcall(function() return hud:detectCurrentFieldId() end)
            if ok and cur and cur > 0 then return cur end
        end
        if hud.cachedFieldId and hud.cachedFieldId > 0 then return hud.cachedFieldId end
    end
    return nil
end

-- Localized display name for a disease id (falls back to a readable id).
local function diseaseDisplayName(id)
    if not id then return "none" end
    local key = "sf_dis_" .. id
    if g_i18n and g_i18n:hasText(key) then return g_i18n:getText(key) end
    return (id:gsub("_", " "))
end

-- #1261: the line shown in place of a product name when no product controls the disease.
function SoilSettingsGUI.noControlText()
    if g_i18n and g_i18n:hasText("sf_scout_no_control") then return g_i18n:getText("sf_scout_no_control") end
    return "No product controls this: rotate"
end

-- Localized display name for a chemical id (chemical names are international).
local function chemDisplayName(id)
    if not id then return "?" end
    local key = "sf_chem_" .. id
    if g_i18n and g_i18n:hasText(key) then return g_i18n:getText(key) end
    return (id:gsub("_", " "))
end

function SoilSettingsGUI:consoleCommandSetDiseaseDifficulty(difficulty)
    local diff = tonumber(difficulty)
    if not diff or diff < 1 or diff > 3 then
        return "Usage: SoilSetDiseaseDifficulty 1|2|3  (1=Easy, 2=Normal, 3=Hard)"
    end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        requestSettingChange("diseaseDifficulty", diff)
        local names = {[1]="Easy", [2]="Normal", [3]="Hard"}
        return string.format("Disease difficulty set to: %s", names[diff] or tostring(diff))
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetDisease(pressure, diseaseId)
    local locked = bypassLockedMsg(); if locked then return locked end
    local sfm = g_SoilFertilityManager
    if not (sfm and sfm.soilSystem) then return "Error: Soil Mod not initialized" end
    if not sfm.settings.diseasePressure then
        return "Disease Pressure is disabled in settings - enable it first."
    end
    local p = tonumber(pressure)
    if not p then return "Usage: SoilSetDisease <pressure 0-100> [diseaseId]  (acts on the field you're standing on)" end
    local fid = resolveDiseaseFieldId(nil)
    if not fid then return "Stand on a field first (or no field detected here)." end

    if diseaseId and not SoilConstants.DISEASE_DEFS[diseaseId] then
        local ids = {}
        for _, id in ipairs(SoilConstants.DISEASE_REGISTRY_DEFAULT) do ids[#ids+1] = id end
        return string.format("Unknown diseaseId '%s'. Omit it to auto-pick, or use one from SoilFungicides/the registry (e.g. %s).",
            diseaseId, table.concat(ids, ", "))
    end

    local ok, dinfo = sfm.soilSystem:debugSetDisease(fid, p, diseaseId)
    if not ok then return string.format("Could not set disease on field %d", fid) end
    dinfo = dinfo or {}
    -- Leave it UNSCOUTED on purpose so the discovery gate is testable: the Soil Monitor
    -- now shows "Disease: ?" for this field until you scout it. Scout to reveal + treat.
    return string.format(
        "TEST: Field %d set to %.0f%% pressure (disease=%s), hidden until scouted. "
        .. "Check the Soil Monitor (shows '?'), then run SoilScout %d (or the Scout hotkey) to reveal.",
        fid, dinfo.pressure or p or 0, tostring(dinfo.disease or "none"), fid)
end

-- ── CD-12: tank mix registration self-check ──────────────────────────────
--
-- Registration for a crop-protection fill type spans nine sites across two files, and
-- MISSING ONE IS INVISIBLE IN GAME: an uncalibrated rate looks like it works, and a missed
-- density-map remap means the blend sprays, drains the tank, costs the money and never
-- writes ground state. None of that is observable on a bench -- the brief says so itself
-- and assigns it to a person. This command is that person's instrument: it asks the live
-- engine what actually got registered instead of asking the source what it intended.
-- Force-show the version / What's New dialog (it otherwise only appears once per
-- version on load), so the changelog UI can be previewed on demand.
function SoilSettingsGUI:consoleCommandShowVersion()
    if not (SoilVersionDialog and g_gui) then return "Version dialog not loaded" end
    local mgr     = g_SoilFertilityManager
    local modName = (mgr and mgr.modName) or SoilFertilizerModName
    local modInfo = g_modManager and modName and g_modManager:getModByName(modName)
    local version = (modInfo and modInfo.version) or "dev"
    SoilVersionDialog.show(version)
    return "Version dialog shown (v" .. version .. ")"
end

function SoilSettingsGUI:consoleCommandBlendCheck()
    if not (g_fillTypeManager and g_sprayTypeManager) then
        return "Fill/spray type managers unavailable - run this in a loaded savegame."
    end

    local RATES = SoilConstants.SPRAYER_RATE.BASE_RATES
    local hm = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
               and g_SoilFertilityManager.soilSystem.hookManager

    -- The resolved LIQUIDFERTILIZER silo group, so we test what the game holds rather than
    -- the declaration we wrote.
    local siloIdx = {}
    if hm and hm.getResolvedSiloGroups then
        local ok, groups = pcall(function() return hm:getResolvedSiloGroups() end)
        if ok and groups then
            for _, g in pairs(groups) do
                for _, idx in ipairs(g.idxList or {}) do siloIdx[idx] = true end
            end
        end
    end

    local fungicideST = g_sprayTypeManager:getSprayTypeByName("FUNGICIDE")
    local expectGround = fungicideST and fungicideST.sprayGroundType or nil

    local counts = { fill = 0, spray = 0, rate = 0, gate = 0, ground = 0, silo = 0 }
    local problems = {}
    local total = #SoilBlends.ORDER

    for _, name in ipairs(SoilBlends.ORDER) do
        local ft = g_fillTypeManager:getFillTypeByName(name)
        if ft then
            counts.fill = counts.fill + 1
            if siloIdx[ft.index] then counts.silo = counts.silo + 1
            else problems[#problems + 1] = name .. ": not in the LIQUIDFERTILIZER silo group" end
        else
            problems[#problems + 1] = name .. ": NO FILL TYPE (fillTypes.xml did not register it)"
        end

        local st = g_sprayTypeManager:getSprayTypeByName(name)
        if st then
            counts.spray = counts.spray + 1
            local want = (RATES[name] and RATES[name].value or 0) / 36000
            if math.abs((st.litersPerSecond or 0) - want) < 1e-9 then
                counts.rate = counts.rate + 1
            else
                problems[#problems + 1] = string.format("%s: LPS %.8f, expected %.8f (uncalibrated rate)",
                    name, st.litersPerSecond or 0, want)
            end
            -- The ground-state trap: without an explicit crop-protection ground type a blend
            -- falls through to the FERTILISER state and the field reads as fertilised.
            if expectGround == nil or st.sprayGroundType == expectGround then
                counts.ground = counts.ground + 1
            else
                problems[#problems + 1] = string.format("%s: ground type %s, expected FUNGICIDE's %s",
                    name, tostring(st.sprayGroundType), tostring(expectGround))
            end
        else
            problems[#problems + 1] = name .. ": NO SPRAY TYPE (would drain at a vanilla rate)"
        end

        if SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES[name] then
            counts.gate = counts.gate + 1
        else
            problems[#problems + 1] = name .. ": absent from FUNGICIDE_TYPES (sprays and does NOTHING)"
        end
    end

    -- The negative requirements. A blend in either of these is actively harmful.
    for _, name in ipairs(SoilBlends.ORDER) do
        if SoilConstants.FERTILIZER_PROFILES[name] ~= nil then
            problems[#problems + 1] = name .. ": IN FERTILIZER_PROFILES - would double-apply as fertiliser"
        end
        if SoilConstants.PHYSICAL_FUNGICIDES[name] ~= nil then
            problems[#problems + 1] = name .. ": IN PHYSICAL_FUNGICIDES - catalog-keyed UI will nil-index"
        end
    end

    local approved = 0
    for _, name in ipairs(SoilBlends.ORDER) do
        if SoilConstants.ORGANIC.APPROVED_INPUTS[name] then approved = approved + 1 end
    end

    local lines = {}
    lines[#lines+1] = string.format("=== CD-12 tank mix registration -- %d blends ===", total)
    lines[#lines+1] = string.format("  fill type registered   %d/%d", counts.fill, total)
    lines[#lines+1] = string.format("  spray type registered  %d/%d", counts.spray, total)
    lines[#lines+1] = string.format("  rate calibrated        %d/%d", counts.rate, total)
    lines[#lines+1] = string.format("  crop-protection ground %d/%d", counts.ground, total)
    lines[#lines+1] = string.format("  FUNGICIDE_TYPES gate   %d/%d", counts.gate, total)
    lines[#lines+1] = string.format("  in liquid silo group   %d/%d", counts.silo, total)
    lines[#lines+1] = string.format("  organically approved   %d/%d  (only the copper+sulfur pair should be)", approved, total)
    lines[#lines+1] = ""

    if #problems == 0 then
        lines[#lines+1] = "  RESULT: PASS -- every blend is registered on every checked surface."
        lines[#lines+1] = "  Still owed by hand: load one into a sprayer and spray it. Ground-state"
        lines[#lines+1] = "  writing and boom/nozzle resolution cannot be checked from here."
    else
        lines[#lines+1] = string.format("  RESULT: FAIL -- %d problem(s):", #problems)
        for i = 1, math.min(#problems, 20) do lines[#lines+1] = "    - " .. problems[i] end
        if #problems > 20 then lines[#lines+1] = string.format("    ...and %d more", #problems - 20) end
    end
    lines[#lines+1] = "======================================"
    return table.concat(lines, "\n")
end

-- ── CD-9 / CD-11 resistance console commands ─────────────────────────────
--
-- Debug-only English band labels. Deliberately NOT in ResistanceBands: the CD-11 contract
-- ships band VALUES, and band LABEL strings are the presentation build's job to localize.
local RESISTANCE_BAND_NAMES = {
    [-1] = "UNKNOWN",
    [0]  = "WORKING",
    [1]  = "SLIPPING",
    [2]  = "FINISHED",
}

-- Which chemicals share each FRAC mode, so the readout names jugs and not just codes.
local function chemicalsForMode(mode)
    local names = {}
    for _, id in ipairs(SoilConstants.PHYSICAL_FUNGICIDE_ORDER or {}) do
        if SoilFertilitySystem.getModeForFillType(id) == mode then names[#names + 1] = id end
    end
    return table.concat(names, ", ")
end

function SoilSettingsGUI:consoleCommandResistance(fieldId)
    local sfm = g_SoilFertilityManager
    if not (sfm and sfm.soilSystem) then return "Error: Soil Mod not initialized" end
    local soilSys = sfm.soilSystem
    local fid = resolveDiseaseFieldId(fieldId)
    if not fid then return "Usage: SoilResistance <fieldId>  (or stand on a field)" end

    local field = soilSys.fieldData and soilSys.fieldData[fid]
    if not field then return string.format("Field %d: no soil data", fid) end
    -- [RSF-F231] The readout prints learned agronomy (scouted state, bands, scores),
    -- the same information the scout write earns, so it gates on the same standing.
    if not SoilFertilitySystem.isScoutAuthorized(SoilFertilitySystem.localScoutFarmId(), fid) then
        return string.format("Field %d: no standing (this machine's farm neither owns nor contracts the land)", fid)
    end

    local R = SoilConstants.RESISTANCE
    local lines = {}
    lines[#lines+1] = string.format("=== Resistance (CD-9 / CD-11) -- Field %d ===", fid)
    -- CD-11: the reveal gate is the durable server bit, not the per-outbreak flag.
    local everScouted = field.fieldEverScouted == true
    lines[#lines+1] = string.format("Scouted: %s  (fieldEverScouted = %s, the durable bit the bands gate on)%s",
        everScouted and "YES" or "NO", tostring(everScouted),
        everScouted and "" or "  <- bands are gated; everything reads UNKNOWN until the server records a SoilScout")
    lines[#lines+1] = string.format("Disease discovered: %s  (diseaseDiscovered, resets per outbreak; does not gate bands)",
        field.diseaseDiscovered and "YES" or "NO")
    lines[#lines+1] = string.format("Field area: %.2f ha", field.fieldArea or 0)
    local serverPicture = ResistanceBands.hasServerPicture()
    if serverPicture then
        lines[#lines+1] = "Picture: server/SP (raw scores local)"
    else
        lines[#lines+1] = string.format("Picture: client (bands synced from server) -- bands %s",
            field.resistanceBandsReceived == true
                and "RECEIVED (a silent mode reads WORKING)"
                or "WAITING (no field delivery yet; every mode reads UNKNOWN)")
    end
    lines[#lines+1] = ""

    -- Walk the FRAC modes the mod actually knows about, so a clean mode still shows.
    local seen, modes = {}, {}
    for _, id in ipairs(SoilConstants.PHYSICAL_FUNGICIDE_ORDER or {}) do
        local m = SoilFertilitySystem.getModeForFillType(id)
        if m and not seen[m] then seen[m] = true; modes[#modes + 1] = m end
    end
    table.sort(modes)

    if serverPicture then
        lines[#lines+1] = "MODE  SCORE/MAX      RATIO   BAND       NEXT SPRAY   CHEMICALS"
        for _, mode in ipairs(modes) do
            local ceiling = ResistanceBands.ceilingForMode(mode)
            local score   = (type(field.resistance) == "table" and field.resistance[mode]) or 0
            local ratio   = score / ceiling
            local band    = soilSys:getResistanceBand(fid, mode)
            -- The CD-9 penalty a spray of this mode would take right now.
            local mult    = 1 - (score / ceiling)
            lines[#lines+1] = string.format("%-5s %6.3f/%-6.1f %5.0f%%   %-9s x%.2f        %s",
                mode, score, ceiling, ratio * 100,
                RESISTANCE_BAND_NAMES[band] or "?", mult, chemicalsForMode(mode))
        end
    else
        -- A pure client holds bands only. No score, ratio or next-spray column is invented
        -- from a zero the server never sent; the public getter is the whole picture here.
        lines[#lines+1] = "MODE  BAND       CHEMICALS"
        for _, mode in ipairs(modes) do
            local band = soilSys:getResistanceBand(fid, mode)
            lines[#lines+1] = string.format("%-5s %-9s  %s",
                mode, RESISTANCE_BAND_NAMES[band] or "?", chemicalsForMode(mode))
        end
        lines[#lines+1] = "(raw scores, ratios and next-spray multipliers stay on the server)"
    end

    lines[#lines+1] = ""
    local synPct = R.BUILD_PER_APPLICATION * R.BUILD_RATE_SYNTHETIC
    local natPct = R.BUILD_PER_APPLICATION * R.BUILD_RATE_NATURAL
    lines[#lines+1] = string.format("A full-rate pass builds %.1f%% of ceiling for single-site synthetics (%d passes to saturate),",
        synPct * 100, math.floor(1 / synPct))
    lines[#lines+1] = string.format("and %.2f%% for the multisite naturals M1/M2 (%d passes) -- they resist far more slowly.",
        natPct * 100, math.floor(1 / natPct))
    lines[#lines+1] = "Bands: WORKING < 50% of ceiling, SLIPPING 50-99%, FINISHED at 100% (effectiveness x0.00)."
    lines[#lines+1] = "======================================"
    return table.concat(lines, "\n")
end

--- Drive the REAL spray path N full-rate passes' worth and report what the meter did.
---
--- This is the in-game form of F66's one-minute test. It calls onFungicideAppliedDirect the
--- way the sprayer hook does -- many small per-boom-section slices rather than one big
--- application -- because that call shape IS the bug: before the fix, a flat increment per
--- call saturated a mode inside the first pass.
function SoilSettingsGUI:consoleCommandResistanceTest(chemical, passes, fieldId)
    local sfm = g_SoilFertilityManager
    if not (sfm and sfm.soilSystem) then return "Error: Soil Mod not initialized" end
    local soilSys = sfm.soilSystem

    if g_server == nil then
        return "SoilResistanceTest is server/single-player only (a client cannot apply chemicals)."
    end
    if not (soilSys.settings and soilSys.settings.diseasePressure) then
        return "Disease Pressure is OFF -- turn it on in settings or the spray path returns immediately."
    end

    local chem = (chemical and chemical ~= "") and string.upper(chemical) or "PROPICONAZOLE"
    -- Three distinct answers, in this order, because they mean different things: a typo is
    -- not the same as generic FUNGICIDE, which is a real sprayable fill type that simply
    -- carries no mode of action and so can never build resistance.
    local chemList = table.concat(SoilConstants.PHYSICAL_FUNGICIDE_ORDER, ", ")
    if SoilConstants.DISEASE_PRESSURE.FUNGICIDE_TYPES[chem] == nil then
        return string.format("Unknown chemical '%s'. Try one of: %s", chem, chemList)
    end
    local mode = SoilFertilitySystem.getModeForFillType(chem)
    if not mode then
        return string.format("%s has no mode of action, so it builds no resistance. Use one of: %s",
            chem, chemList)
    end

    local n = math.max(1, math.min(50, math.floor(tonumber(passes) or 1)))
    local fid = resolveDiseaseFieldId(fieldId)
    if not fid then return "Usage: SoilResistanceTest [chemical] [passes] <fieldId>  (or stand on a field)" end
    local field = soilSys.fieldData and soilSys.fieldData[fid]
    if not field then return string.format("Field %d: no soil data", fid) end

    local R        = SoilConstants.RESISTANCE
    local ceiling  = ResistanceBands.ceilingForMode(mode)
    local areaHa   = field.fieldArea or 1.0
    local rate     = (SoilConstants.SPRAYER_RATE.BASE_RATES[chem]
                      or SoilConstants.SPRAYER_RATE.BASE_RATES.FUNGICIDE).value
    local passVol  = areaHa * rate
    local SECTIONS = 200   -- stand-in for "1000+ times per spray pass"

    local before   = (type(field.resistance) == "table" and field.resistance[mode]) or 0

    -- A mode already at its ceiling CANNOT answer this question: the expected value clamps
    -- to the ceiling too, so a broken meter and a working one produce the same number and
    -- the test would report PASS either way. Refuse instead of returning a false clear --
    -- and this is the LIKELY state on any save sprayed under the pre-F66 build, which is
    -- exactly who reaches for this command first.
    if before >= ceiling - 0.001 then
        return string.format(
            "=== F66 meter test -- Field %d, %s (FRAC %s) ===\n"
            .. "INCONCLUSIVE: this mode is ALREADY at its ceiling (%.3f / %.1f).\n"
            .. "A saturated mode cannot distinguish a working meter from a broken one --\n"
            .. "both would end at the ceiling -- so no verdict is possible here.\n\n"
            .. "This is the expected state on a field sprayed under the pre-F66 build; the\n"
            .. "fix does not heal existing saves and decay is %.0f%% per in-game month.\n"
            .. "Test a mode you have not burned (%s), or a fresh field.",
            fid, chem, mode, before, ceiling,
            (1 - R.DECAY_MONTHLY) * 100,
            table.concat(SoilConstants.PHYSICAL_FUNGICIDE_ORDER, ", "))
    end

    for _ = 1, n do
        for _ = 1, SECTIONS do
            soilSys:onFungicideAppliedDirect(fid, 1.0, passVol / SECTIONS, chem)
        end
    end
    local after    = (type(field.resistance) == "table" and field.resistance[mode]) or 0

    -- F68: naturals build at a quarter rate, so the expected value must carry it or this
    -- would report a false FAIL on every sulfur/copper test.
    local buildRate = SoilFertilitySystem.isNaturalFungicide(chem)
                      and R.BUILD_RATE_NATURAL or R.BUILD_RATE_SYNTHETIC
    local expected = math.min(ceiling, before + R.BUILD_PER_APPLICATION * ceiling * buildRate * n)
    local ok       = math.abs(after - expected) < 0.01

    local lines = {}
    lines[#lines+1] = string.format("=== F66 meter test -- Field %d, %s (FRAC %s) ===", fid, chem, mode)
    lines[#lines+1] = string.format("Field %.2f ha at %.0f L/ha -> one full-rate pass = %.0f L", areaHa, rate, passVol)
    lines[#lines+1] = string.format("Sprayed %d pass(es) as %d boom-section calls each (%d calls total)",
        n, SECTIONS, n * SECTIONS)
    lines[#lines+1] = ""
    lines[#lines+1] = string.format("  before:   %.3f / %.1f", before, ceiling)
    lines[#lines+1] = string.format("  after:    %.3f / %.1f  (%.0f%% -- band %s)",
        after, ceiling, (after / ceiling) * 100,
        RESISTANCE_BAND_NAMES[soilSys:getResistanceBand(fid, mode)] or "?")
    lines[#lines+1] = string.format("  expected: %.3f  (%d pass x %.2f%% of ceiling%s)",
        expected, n, R.BUILD_PER_APPLICATION * buildRate * 100,
        (buildRate ~= 1.0) and ", multisite natural at x" .. tostring(buildRate) or "")
    lines[#lines+1] = ""
    if ok then
        lines[#lines+1] = "  RESULT: PASS -- the per-pass meter is live."
        lines[#lines+1] = string.format("  Pre-F66 this would read %.3f (saturated) after ~20 calls, not %d passes.", ceiling, n)
    else
        lines[#lines+1] = "  RESULT: FAIL -- the meter is NOT metering. Report this."
        if after >= ceiling - 0.001 then
            lines[#lines+1] = "  The mode is pinned at its ceiling: this is exactly the F66 signature."
        end
    end
    lines[#lines+1] = ""
    lines[#lines+1] = "NOTE: real applications were made -- disease pressure dropped, and a synthetic"
    lines[#lines+1] = "on a certified organic field counts as a breach. Use a throwaway field."
    lines[#lines+1] = string.format("Run 'SoilResistance %d' for the full per-mode readout.", fid)
    lines[#lines+1] = "======================================"
    return table.concat(lines, "\n")
end

function SoilSettingsGUI:consoleCommandScout(fieldId)
    local sfm = g_SoilFertilityManager
    if not (sfm and sfm.soilSystem) then return "Error: Soil Mod not initialized" end
    local fid = resolveDiseaseFieldId(fieldId)
    if not fid then return "Usage: SoilScout <fieldId>  (or stand on a field)" end

    -- Scouting is the deliberate reveal: it flips the discovery gate so the report
    -- returns the full truth (and, in MP, tells the server to open the gate farm-wide).
    -- [RSF-F231] For this machine's own farm. A dedicated server's console has no
    -- local farm, so it refuses: land standing has no admin override.
    local rep, refused = sfm.soilSystem:scoutField(fid, SoilFertilitySystem.localScoutFarmId())
    if refused ~= nil then
        return string.format("Field %d: no standing (this machine's farm neither owns nor contracts the land); nothing scouted", fid)
    end
    if not rep then return string.format("Field %d: no soil data", fid) end
    if rep.enabled == false then return "Disease system is disabled (enable Disease Pressure in settings)" end

    local lines = {}
    lines[#lines+1] = string.format("=== Field %d Scouting Report ===", fid)
    lines[#lines+1] = string.format("Crop: %s", rep.crop or "(none)")
    lines[#lines+1] = string.format("Disease pressure: %.0f%% (%s)", rep.pressure, rep.tier)
    if rep.fungicideActive then
        lines[#lines+1] = string.format("Protected: %d day(s) of fungicide cover", rep.fungicideDaysLeft)
    end
    if rep.diseaseId then
        lines[#lines+1] = string.format("Detected: %s (%s)", diseaseDisplayName(rep.diseaseId), rep.diseaseSci or "?")
        if rep.recommend and rep.recommend.noControl then
            lines[#lines+1] = SoilSettingsGUI.noControlText()   -- #1261: nothing to treat with
        elseif rep.recommend then
            lines[#lines+1] = string.format("Best: %s   2nd: %s   Budget: %s",
                chemDisplayName(rep.recommend.best),
                chemDisplayName(rep.recommend.second),
                chemDisplayName(rep.recommend.budget))
            lines[#lines+1] = string.format("Treat with: SoilTreat %s %d", rep.recommend.best or "AZOXYSTROBIN", fid)
        end
    else
        lines[#lines+1] = "No active infection. Scout again as pressure builds."
    end
    if rep.inoculumLine then lines[#lines+1] = rep.inoculumLine end   -- #1210
    lines[#lines+1] = "================================"
    return table.concat(lines, "\n")
end

function SoilSettingsGUI:consoleCommandTreat(chemical, fieldId)
    local sfm = g_SoilFertilityManager
    if not (sfm and sfm.soilSystem) then return "Error: Soil Mod not initialized" end
    if not chemical then return "Usage: SoilTreat <chemical> [fieldId]   (see SoilFungicides for the list)" end
    local chemId = string.upper(chemical)
    if not SoilConstants.FUNGICIDE_CATALOG[chemId] then
        return string.format("Unknown chemical '%s'. Run SoilFungicides for the list.", chemical)
    end
    if SoilConstants.PHYSICAL_FUNGICIDES and SoilConstants.PHYSICAL_FUNGICIDES[chemId] then
        return string.format("%s is a physical product - buy the tank and spray the field (not a menu chemical).", chemId)
    end
    local fid = resolveDiseaseFieldId(fieldId)
    if not fid then return "Usage: SoilTreat <chemical> <fieldId>  (or stand on a field)" end

    -- The console acts for THIS machine's farm (row 116; nil on a dedicated server's
    -- console, which the writer refuses), as the scout doors do.
    local ok, msgKey, detail = sfm.soilSystem:applyNamedFungicide(fid, chemId, { charge = true, farmId = SoilFertilitySystem.localScoutFarmId() })
    if not ok then
        if msgKey == "sf_treat_no_standing" then
            return string.format("Field %d: no standing (this machine's farm neither owns nor contracts the land); nothing treated", fid)
        end
        if msgKey == "sf_treat_no_host" then   -- #1210
            return string.format("Field %d: no crop on the field; a fungicide does not reduce the inoculum. Nothing treated", fid)
        end
        return string.format("Treatment failed (%s) on field %d", tostring(msgKey), fid)
    end
    detail = detail or {}
    local costText = UIHelper.formatCurrencyValue(detail.cost or 0)
    return string.format("Applied %s to field %d: control %.0f%%, pressure -%.0f, protected %d day(s), cost %s%s",
        chemDisplayName(chemId), fid,
        (detail.control or 0) * 100, detail.reduction or 0, detail.protDays or 0, costText,
        (detail.disease and (" vs " .. diseaseDisplayName(detail.disease)) or ""))
end

function SoilSettingsGUI:consoleCommandFungicides(diseaseId)
    if diseaseId and SoilConstants.DISEASE_DEFS[diseaseId] then
        local rec = SoilDiseaseSystem.recommend(diseaseId)
        local def = SoilConstants.DISEASE_DEFS[diseaseId]
        if rec.noControl then
            return string.format("%s (%s) - %s",
                diseaseDisplayName(diseaseId), def.sci or "?", SoilSettingsGUI.noControlText())
        end
        return string.format("%s (%s) - Best: %s | 2nd: %s | Budget: %s",
            diseaseDisplayName(diseaseId), def.sci or "?",
            chemDisplayName(rec.best), chemDisplayName(rec.second), chemDisplayName(rec.budget))
    end
    local lines = { "=== Fungicide Catalog ===" }
    for _, id in ipairs(SoilConstants.FUNGICIDE_ORDER) do
        local c = SoilConstants.FUNGICIDE_CATALOG[id]
        local tag = (c.seedTreatment and "  (seed)")
            or (SoilConstants.PHYSICAL_FUNGICIDES and SoilConstants.PHYSICAL_FUNGICIDES[id] and "  (tank - spray)")
            or ""
        local costText = UIHelper.formatCurrencyValue(c.costPerHa or 0)
        lines[#lines+1] = string.format("%-18s  %s/ha  T%d  %s%s",
            id, costText, c.tier or 1, c.group or "", tag)
    end
    lines[#lines+1] = "Apply with: SoilTreat <chemical> <fieldId>"
    lines[#lines+1] = "========================="
    return table.concat(lines, "\n")
end

function SoilSettingsGUI:consoleCommandSoilEnable()
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        -- #1277: already on and running. activateSoilSystem re-reads soilData.xml into the live
        -- soil system, so a repeat SoilEnable rolled every field back to the last save. Nothing
        -- to switch on: answer and leave the live state alone. An enabled mod that never finished
        -- activating (no soil system, not initialised, or only started by a bare initialize()) still
        -- falls through to activation.
        local mgr = g_SoilFertilityManager
        local running = mgr.soilSystem ~= nil and mgr.soilSystem.isInitialized == true
            and mgr._soilActivated == true
        if mgr.settings.enabled == true and running then
            return "Soil & Fertilizer Mod is already enabled; nothing reloaded (live soil data kept)"
        end
        requestSettingChange("enabled", true)
        -- SoilDisable only flips the setting: the soil system stays initialised and keeps its live
        -- field data. Switching back on needs no activation, and activation would reload the save.
        if running then
            return "Soil & Fertilizer Mod enabled"
        end
        -- Full activation, not just soilSystem:initialize(): if the mod loaded disabled,
        -- onMissionStarted skipped the minimap heatmap, per-crop tuning, and field-data
        -- load too, so a bare initialize() left the monitor/layer half-dead. activateSoilSystem
        -- brings all of it back so re-enabling mid-session needs no reload.
        if g_SoilFertilityManager.activateSoilSystem then
            g_SoilFertilityManager:activateSoilSystem()
        elseif g_SoilFertilityManager.soilSystem then
            g_SoilFertilityManager.soilSystem:initialize()
        end
        return "Soil & Fertilizer Mod enabled"
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSoilDisable()
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        requestSettingChange("enabled", false)
        return "Soil & Fertilizer Mod disabled"
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetFertility(enabled)
    if enabled == nil then return "Usage: SoilSetFertility true|false" end
    local enable = enabled:lower()
    if enable ~= "true" and enable ~= "false" then return "Invalid value. Use 'true' or 'false'" end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = (enable == "true")
        requestSettingChange("fertilitySystem", newVal)
        return string.format("Fertility system %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetNutrients(enabled)
    if enabled == nil then return "Usage: SoilSetNutrients true|false" end
    local enable = enabled:lower()
    if enable ~= "true" and enable ~= "false" then return "Invalid value. Use 'true' or 'false'" end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = (enable == "true")
        requestSettingChange("nutrientCycles", newVal)
        return string.format("Nutrient cycles %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetFertilizerCosts(enabled)
    local locked = bypassLockedMsg(); if locked then return locked end
    if enabled == nil then return "Usage: SoilSetFertilizerCosts true|false" end
    local enable = enabled:lower()
    if enable ~= "true" and enable ~= "false" then return "Invalid value. Use 'true' or 'false'" end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = (enable == "true")
        requestSettingChange("fertilizerCosts", newVal)
        return string.format("Fertilizer costs %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetNotifications(enabled)
    if enabled == nil then return "Usage: SoilSetNotifications true|false" end
    local enable = enabled:lower()
    if enable ~= "true" and enable ~= "false" then return "Invalid value. Use 'true' or 'false'" end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = (enable == "true")
        requestSettingChange("showNotifications", newVal)
        return string.format("Notifications %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetSeasonalEffects(enabled)
    if enabled == nil then return "Usage: SoilSetSeasonalEffects true|false" end
    local enable = enabled:lower()
    if enable ~= "true" and enable ~= "false" then return "Invalid value. Use 'true' or 'false'" end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = (enable == "true")
        requestSettingChange("seasonalEffects", newVal)
        return string.format("Seasonal effects %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetRainEffects(enabled)
    if enabled == nil then return "Usage: SoilSetRainEffects true|false" end
    local enable = enabled:lower()
    if enable ~= "true" and enable ~= "false" then return "Invalid value. Use 'true' or 'false'" end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = (enable == "true")
        requestSettingChange("rainEffects", newVal)
        return string.format("Rain effects %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSetPlowingBonus(enabled)
    if enabled == nil then return "Usage: SoilSetPlowingBonus true|false" end
    local enable = enabled:lower()
    if enable ~= "true" and enable ~= "false" then return "Invalid value. Use 'true' or 'false'" end
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = (enable == "true")
        requestSettingChange("plowingBonus", newVal)
        return string.format("Plowing bonus %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandDebug()
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local newVal = not g_SoilFertilityManager.settings.debugMode
        if not newVal then
            -- Flush buffered debug messages to Debug/debug.xml before turning off
            SoilLogger.flushDebugLog()
        end
        requestSettingChange("debugMode", newVal)
        return string.format("Debug mode %s", newVal and "enabled" or "disabled")
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandSaveData()
    if g_SoilFertilityManager then
        g_SoilFertilityManager:saveSoilData()
        SoilSettingsGUI.writeSoilExport(g_SoilFertilityManager.soilSystem)
        return "Soil data saved"
    end
    return "Error: Soil Mod not initialized"
end

--- Write a full snapshot of all field nutrient data to Debug/soil_export.xml.
function SoilSettingsGUI.writeSoilExport(soilSystem)
    if not soilSystem then return end
    local base = SettingsManager and SettingsManager.getModProfileDir and SettingsManager.getModProfileDir()
    if not base then return end
    local xml = XMLFile.create("sf_soilExport", base .. "/Debug/soil_export.xml", "soilExport")
    if not xml then return end
    local day = g_currentMission and g_currentMission.environment and g_currentMission.environment.currentDay or 0
    xml:setInt("soilExport#day", day)
    local idx = 0
    for fieldId, fd in pairs(soilSystem.fieldData or {}) do
        local key = string.format("soilExport.field(%d)", idx)
        xml:setInt  (key .. "#id",              fieldId)
        xml:setInt  (key .. "#nitrogen",         fd.nitrogen        or 0)
        xml:setInt  (key .. "#phosphorus",       fd.phosphorus      or 0)
        xml:setInt  (key .. "#potassium",        fd.potassium       or 0)
        xml:setFloat(key .. "#organicMatter",    fd.organicMatter   or 0)
        xml:setFloat(key .. "#pH",               fd.pH              or 7.0)
        xml:setString(key .. "#lastCrop",        fd.lastCrop        or "")
        xml:setInt  (key .. "#lastHarvest",      fd.lastHarvest     or 0)
        xml:setFloat(key .. "#fertilizerApplied",fd.fertilizerApplied or 0)
        xml:setInt  (key .. "#weedPressure",     fd.weedPressure    or 0)
        xml:setInt  (key .. "#pestPressure",     fd.pestPressure    or 0)
        xml:setInt  (key .. "#diseasePressure",  fd.diseasePressure or 0)
        xml:setInt  (key .. "#compaction",       fd.compaction      or 0)
        idx = idx + 1
    end
    xml:setInt("soilExport#fieldCount", idx)
    xml:save()
    xml:delete()
    SoilLogger.info("Soil export written: %s/Debug/soil_export.xml (%d fields)", base, idx)
end

function SoilSettingsGUI:consoleCommandShowSettings()
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        local s = g_SoilFertilityManager.settings
        local info = string.format(
            "=== Soil & Fertilizer Mod Settings ===\n" ..
            "Enabled: %s\nDebug Mode: %s\nFertility System: %s\nNutrient Cycles: %s\nFertilizer Costs: %s\nDifficulty: %s\nNotifications: %s\n" ..
            "Seasonal Effects: %s\nRain Effects: %s\nPlowing Bonus: %s\nFields Tracked: %d\n" ..
            "================================",
            tostring(s.enabled), tostring(s.debugMode), tostring(s.fertilitySystem),
            tostring(s.nutrientCycles), tostring(s.fertilizerCosts),
            s:getDifficultyName(), tostring(s.showNotifications),
            tostring(s.seasonalEffects), tostring(s.rainEffects), tostring(s.plowingBonus),
            g_SoilFertilityManager.soilSystem and g_SoilFertilityManager.soilSystem:getFieldCount() or 0
        )
        print(info)
        return info
    end
    return "Error: Soil Mod not initialized"
end

-- soilStatus: read-only. Works on the server, on a client and in single player; a client
-- reports its own role and its own ground reading (the text says so). No admin check:
-- it changes nothing.
function SoilSettingsGUI:consoleCommandStatus()
    local text = soilStatusText and soilStatusText()
    if text == nil then return "Soil & Fertilizer Mod not initialized" end
    return text
end

function SoilSettingsGUI:consoleCommandFieldInfo(fieldId)
    local fid = tonumber(fieldId)
    if not fid then return "Usage: SoilFieldInfo <fieldId>" end
    if g_SoilFertilityManager and g_SoilFertilityManager.soilSystem then
        local info = g_SoilFertilityManager.soilSystem:getFieldInfo(fid)
        if info then
            -- Issue #628: report N/P/K in soil-test ppm, the same unit the Soil Monitor
            -- HUD shows. getFieldInfo returns the internal 0-100 scale; the HUD multiplies
            -- by PPM_DISPLAY (N×3, P×0.6, K×4) and this report previously did not, so the
            -- two surfaces disagreed on every field. pH and OM are already in real units.
            local ppm = SoilConstants.PPM_DISPLAY or { N = 1, P = 1, K = 1 }
            -- Soil class and its potassium leach factor, so a field whose K holds
            -- (clay) or drains (sand) after rain reads as soil, not as a bug.
            -- Left out when SCS has no class for the field.
            local soilClassLine = ""
            local soilSys = g_SoilFertilityManager.soilSystem
            if type(soilSys.potassiumLeachSoilFactor) == "function" then
                local kf, soilClass = soilSys:potassiumLeachSoilFactor(fid)
                if soilClass ~= nil then
                    local note = (kf < 1.0 and "holds potassium")
                        or (kf > 1.0 and "potassium leaches faster")
                        or "reference"
                    soilClassLine = string.format("Soil Class: %s (%s, K leaching x%.2f)\n", soilClass, note, kf)
                end
            end
            local fInfo = string.format(
                "=== Field %d Soil Information ===\n" ..
                "Nitrogen: %d ppm (%s)\nPhosphorus: %d ppm (%s)\nPotassium: %d ppm (%s)\n" ..
                "Organic Matter: %.1f%%\npH: %s\n" ..
                "Last Crop: %s\nDays Since Harvest: %d\nFertilizer Applied: %.0fL\n" ..
                "Needs Fertilization: %s\n" ..
                "Nitrogen Exempt (soybean or pea standing): %s\n" ..
                "%s" ..
                "================================",
                fid,
                math.floor(info.nitrogen.value   * ppm.N + 0.5), info.nitrogen.status,
                math.floor(info.phosphorus.value * ppm.P + 0.5), info.phosphorus.status,
                math.floor(info.potassium.value  * ppm.K + 0.5), info.potassium.status,
                info.organicMatter,
                tostring(info.pH),
                info.lastCrop or "None",
                info.daysSinceHarvest,
                info.fertilizerApplied,
                info.needsFertilization and "Yes" or "No",
                info.nitrogenExempt and "Yes" or "No",
                soilClassLine
            )
            print(fInfo)
            SoilSettingsGUI.writeFieldDump(fid, info)
            return fInfo
        else
            return "Field not found or not initialized"
        end
    end
    return "Error: Soil Mod not initialized"
end

--- Write a single field's soil data to Debug/field_dump.xml.
function SoilSettingsGUI.writeFieldDump(fid, info)
    local base = SettingsManager and SettingsManager.getModProfileDir and SettingsManager.getModProfileDir()
    if not base then return end
    local xml = XMLFile.create("sf_fieldDump", base .. "/Debug/field_dump.xml", "fieldDump")
    if not xml then return end
    local day = g_currentMission and g_currentMission.environment and g_currentMission.environment.currentDay or 0
    -- Issue #628: write N/P/K in ppm to match the HUD (PPM_DISPLAY: N×3, P×0.6, K×4).
    local ppm = SoilConstants.PPM_DISPLAY or { N = 1, P = 1, K = 1 }
    xml:setInt("fieldDump#fieldId", fid)
    xml:setInt("fieldDump#day",     day)
    xml:setInt  ("fieldDump.nutrients#nitrogen",      math.floor(info.nitrogen.value   * ppm.N + 0.5))
    xml:setString("fieldDump.nutrients#nitrogenStatus", info.nitrogen.status)
    xml:setInt  ("fieldDump.nutrients#phosphorus",    math.floor(info.phosphorus.value * ppm.P + 0.5))
    xml:setString("fieldDump.nutrients#phosphorusStatus", info.phosphorus.status)
    xml:setInt  ("fieldDump.nutrients#potassium",     math.floor(info.potassium.value  * ppm.K + 0.5))
    xml:setString("fieldDump.nutrients#potassiumStatus", info.potassium.status)
    xml:setFloat("fieldDump.nutrients#organicMatter", info.organicMatter)
    if info.pH ~= nil then xml:setFloat("fieldDump.nutrients#pH", info.pH) end
    xml:setString("fieldDump.status#lastCrop",        info.lastCrop or "")
    xml:setInt  ("fieldDump.status#daysSinceHarvest", info.daysSinceHarvest)
    xml:setFloat("fieldDump.status#fertilizerApplied",info.fertilizerApplied)
    xml:setBool ("fieldDump.status#needsFertilization", info.needsFertilization)
    xml:save()
    xml:delete()
    SoilLogger.info("Field dump written: %s/Debug/field_dump.xml", base)
end

function SoilSettingsGUI:consoleCommandFieldForecast(fieldId)
    local fid = tonumber(fieldId)
    if not fid then return "Usage: SoilFieldForecast <fieldId>" end
    if g_SoilFertilityManager and g_SoilFertilityManager.soilSystem then
        local info = g_SoilFertilityManager.soilSystem:getFieldInfo(fid)
        if info then
            local ys       = SoilConstants.YIELD_SENSITIVITY
            local cropLower = info.lastCrop and string.lower(info.lastCrop) or nil

            -- Skip non-crop fields (grass, poplar, etc.)
            if cropLower and ys.NON_CROP_NAMES[cropLower] then
                return string.format("Field %d: crop '%s' has no yield forecast (non-row-crop)", fid, cropLower)
            end

            local thresh   = ys.OPTIMAL_THRESHOLD
            -- [#1196] The harvest's own N/P/K share, from the field record's averages (the
            -- values the harvest and the monitor read), against the crop's own thresholds.
            -- #1192: one formula, so soybean and pea are not cut for N here either.
            local ss = g_SoilFertilityManager.soilSystem
            local fd = ss.fieldData and ss.fieldData[fid] or {}
            local penalty, tier = ss:_nutrientPenalty(cropLower,
                fd.nitrogen or info.nitrogen.value, fd.phosphorus or info.phosphorus.value,
                fd.potassium or info.potassium.value)
            local tierData   = ys.TIERS[tier] or ys.TIERS[ys.DEFAULT_TIER]
            local penaltyPct = math.floor(penalty * 100 + 0.5)
            -- Use getFieldUrgency so this score matches the Soil Report sort order
            local urgency    = math.floor(ss:getFieldUrgency(fid) + 0.5)

            -- Recommendations: below the field's need level (getFieldInfo.needLevels), else 50
            local lv = info.needLevels or {}
            local recs = {}
            local function v(x) return x.exact or x.value end
            if v(info.nitrogen)   < (lv.N or thresh) and not info.nitrogenExempt then table.insert(recs, "Apply Nitrogen")   end
            if v(info.phosphorus) < (lv.P or thresh) then table.insert(recs, "Apply Phosphorus") end
            if v(info.potassium)  < (lv.K or thresh) then table.insert(recs, "Apply Potassium")  end
            if info.pH ~= nil and info.pH < 6.0 then table.insert(recs, "Apply Lime") end
            if (info.weedPressure or 0) > 20  then table.insert(recs, "Apply Herbicide") end

            local recStr = #recs > 0 and table.concat(recs, ", ") or "None required"

            local fInfo = string.format(
                "=== Field %d Yield Forecast ===\n" ..
                "Crop Tier: %s (%s)\n" ..
                "Projected Yield Penalty: %d%%\n" ..
                "Overall Urgency Score: %d / 100\n" ..
                "Recommendations: %s\n" ..
                "================================",
                fid, tierData.label, cropLower or "None",
                penaltyPct, urgency, recStr
            )
            print(fInfo)
            return fInfo
        else
            return "Field not found or not initialized"
        end
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandListFields()
    if g_SoilFertilityManager and g_SoilFertilityManager.soilSystem then
        local sys    = g_SoilFertilityManager.soilSystem
        local lines  = {"=== Tracked Field Soil Data ==="}

        local sorted = {}
        for fieldId, _ in pairs(sys.fieldData) do
            table.insert(sorted, fieldId)
        end
        table.sort(sorted)

        if #sorted == 0 then
            table.insert(lines, "  No fields tracked yet.")
        else
            for _, fieldId in ipairs(sorted) do
                local f = sys.fieldData[fieldId]
                table.insert(lines, string.format(
                    "  Field %d:  N=%.1f  P=%.1f  K=%.1f  pH=%.1f  OM=%.2f%%",
                    fieldId, f.nitrogen, f.phosphorus, f.potassium, f.pH, f.organicMatter))
            end
        end

        table.insert(lines, string.format("Total: %d field(s)", #sorted))
        table.insert(lines, "================================")

        local result = table.concat(lines, "\n")
        print(result)
        return result
    end
    return "Error: Soil Mod not initialized"
end

function SoilSettingsGUI:consoleCommandResetSettings()
    if g_SoilFertilityManager and g_SoilFertilityManager.settings then
        -- Route every setting through the network layer (same path as the panel's
        -- per-category reset). Calling settings:resetToDefaults() directly only
        -- mutated local state on MP clients - the server never heard about it and
        -- the client desynced until the next full sync.
        local settings = g_SoilFertilityManager.settings
        -- What `enabled` will be once the reset lands. Decided from what is SENT, not
        -- read back afterwards: on an MP client the server's answer has not arrived yet.
        local enabledAfter = settings.enabled
        for _, def in ipairs(SettingsSchema.definitions) do
            local exempt = type(settings.isResetExempt) == "function" and settings:isResetExempt(def.id)
            if not exempt then
                requestSettingChange(def.id, def.default)
                if def.id == "enabled" then enabledAfter = def.default end
            end
        end
        -- A reset never starts the sim next to PF; otherwise it re-initializes as before.
        if g_SoilFertilityManager.soilSystem and enabledAfter then
            g_SoilFertilityManager.soilSystem:initialize()
        end
        if g_SoilFertilityManager.settingsUI then
            g_SoilFertilityManager.settingsUI:refreshUI()
        end
        return "Soil Mod settings reset to default!"
    end
    return "Error: Soil Mod not initialized"
end

-- =========================================================
-- SoilDrainVehicle: empty custom fill types from the current
-- vehicle and all attached implements, with a 50% refund.
-- =========================================================
-- Liquid sprayers have no Dischargeable spec - vanilla FS25
-- offers no way to drain them. This command is the escape
-- hatch so players can switch products without wasting them.
function SoilSettingsGUI:consoleCommandDrainVehicle()
    local locked = bypassLockedMsg(); if locked then return locked end
    if not g_currentMission then
        return "Error: No active mission"
    end

    local fm = g_fillTypeManager
    if not fm then return "Error: FillTypeManager not available" end

    -- Build a set of custom fill type indices this mod manages: the legacy list first,
    -- then (RSF-F196 R7) the twelve dry products from HookManager.DRY_PRODUCT_NAMES,
    -- unioned in from the catalogue rather than a second hand-written list, so AN and
    -- POLIFOSKA are drained the way UREA is and the two lists cannot drift apart.
    local customNames = {
        "UREA","AMS","MAP","DAP","POTASH","COMPOST","BIOSOLIDS",
        "CHICKEN_MANURE","PELLETIZED_MANURE","GYPSUM",
        "UAN32","UAN28","ANHYDROUS","STARTER","LIQUIDLIME",
        "INSECTICIDE","FUNGICIDE",
        "LIQUID_UREA","LIQUID_AMS","LIQUID_MAP","LIQUID_DAP","LIQUID_POTASH",
    }
    if HookManager and type(HookManager.DRY_PRODUCT_NAMES) == "table" then
        local seen = {}
        for _, n in ipairs(customNames) do seen[n] = true end
        for _, n in ipairs(HookManager.DRY_PRODUCT_NAMES) do
            if not seen[n] then customNames[#customNames + 1] = n; seen[n] = true end
        end
    end
    local customSet = {}
    local priceTable = {}
    -- The refund basis is the product's SHOP price: the fillTypes.xml economy price the
    -- engine holds on the fill type (FillTypeDesc.pricePerLiter, read from
    -- `.economy#pricePerLiter` at FillTypeDesc.lua:75, default 0 at :12 when a fill type
    -- declares no economy). Read at call time through the manager, so a map or mod that
    -- redefines a product is honoured and no second price copy can drift (the old
    -- hand-written table here did). NOT EconomyManager:getPricePerLiter, which adds
    -- the seasonal factor and the difficulty multipliers: the ruling
    -- (2026-09-23) is the XML price at the existing 50%, and the XML price is
    -- seasonal-invariant, so there is no buy-cheap, drain-dear timing. A product with
    -- no usable shop price (nil, non-finite, negative or 0) refunds 0 and says so.
    local function shopPricePerLiter(idx)
        local desc = type(fm.getFillTypeByIndex) == "function" and fm:getFillTypeByIndex(idx) or nil
        local price = desc ~= nil and tonumber(desc.pricePerLiter) or nil
        if price == nil or price ~= price or price == math.huge or price < 0 then return 0 end
        return price
    end
    for _, name in ipairs(customNames) do
        local idx = fm:getFillTypeIndexByName(name)
        if idx then
            customSet[idx] = name
            priceTable[idx] = shopPricePerLiter(idx)
        end
    end

    -- RSF-F196 R7: the refusal table (R1a), reached the way the settings panel reaches
    -- the hook manager. A refused product is one the helper may never buy again; when
    -- its unit is verified empty below, the remembered intent is cleared too.
    local hookMgr = g_SoilFertilityManager and g_SoilFertilityManager.soilSystem
        and g_SoilFertilityManager.soilSystem.hookManager
    local function isRefused(idx)
        return idx ~= nil and idx ~= FillType.UNKNOWN and hookMgr ~= nil
            and type(hookMgr.isRefusedProduct) == "function" and hookMgr:isRefusedProduct(idx) == true
    end

    -- Find the controlled vehicle
    local vehicle = nil
    if g_localPlayer then
        local ok, inVeh = pcall(function() return g_localPlayer:getIsInVehicle() end)
        if ok and inVeh then
            local ok2, v = pcall(function() return g_localPlayer:getCurrentVehicle() end)
            if ok2 and v then vehicle = v end
        end
    end
    if not vehicle and g_currentMission.controlledVehicle then
        vehicle = g_currentMission.controlledVehicle
    end
    if not vehicle then
        return "Error: No vehicle currently controlled. Enter a vehicle first."
    end

    -- Collect root vehicle + all attached implements recursively
    local function collectVehicles(v, list)
        table.insert(list, v)
        local ok, impls = pcall(function() return v:getAttachedImplements() end)
        if ok and impls then
            for _, impl in ipairs(impls) do
                if impl.object then
                    collectVehicles(impl.object, list)
                end
            end
        end
    end
    local targets = {}
    collectVehicles(vehicle, targets)

    local totalRefund  = 0
    local totalDrained = 0
    local totalCleared = 0
    local report       = {}

    local isServer = g_currentMission:getIsServer()
    local farmId   = vehicle:getOwnerFarmId() or 1

    for _, veh in ipairs(targets) do
        local spec = veh.spec_fillUnit
        if spec and spec.fillUnits then
            for fuIdx, fillUnit in ipairs(spec.fillUnits) do
                local currentType = fillUnit.fillType
                local pre = fillUnit.fillLevel or 0
                -- The remembered product (FillUnit.lua:699-706): set on every fill, kept
                -- when the unit empties, and what the helper's next purchase is steered by.
                local okLv, lastValid = pcall(function() return veh:getFillUnitLastValidFillType(fuIdx) end)
                if not okLv then lastValid = nil end

                if currentType and customSet[currentType] and pre > 0 then
                    local typeName = customSet[currentType]
                    local drained, refund = 0, 0
                    local cleared = false
                    if isServer then
                        pcall(function()
                            veh:addFillUnitFillLevel(farmId, fuIdx, -pre, currentType, ToolType.UNDEFINED, nil)
                        end)
                        -- R7: refund what ACTUALLY left, read after the call. A drain that a
                        -- wrapper swallowed (the untokened BUY intercept before V13) or that
                        -- only partly landed refunds the drained amount, never the level.
                        local post = fillUnit.fillLevel or 0
                        drained = math.max(0, pre - post)
                        refund  = drained * priceTable[currentType] * 0.5
                        if refund > 0 then
                            pcall(function()
                                g_currentMission:addMoney(refund, farmId, MoneyType.PURCHASE_FERTILIZER, true, true)
                            end)
                        end
                        -- R7 recovery: only a unit verified EMPTY, and only when the product it
                        -- held or the product it remembers was refused. A partial drain, a
                        -- valid product's natural empty and a remembered valid product are
                        -- never cleared.
                        if post <= 0 and (isRefused(currentType) or isRefused(lastValid)) then
                            pcall(function() veh:setFillUnitLastValidFillType(fuIdx, FillType.UNKNOWN) end)
                            cleared = true
                            totalCleared = totalCleared + 1
                        end
                        local unpriced = drained > 0 and (priceTable[currentType] or 0) <= 0
                        table.insert(report, string.format(
                            "  %s: %.0f of %.0f L/kg drained → refund %s%s%s", typeName, drained, pre,
                            UIHelper.formatCurrencyValue(refund),
                            unpriced and " (no shop price, refund 0)" or "",
                            cleared and " (refused product forgotten)" or ""))
                        SoilLogger.info("SoilDrainVehicle: drained %.0f of %.0f of %s, refund %s%s",
                            drained, pre, typeName, UIHelper.formatCurrencyValue(refund), cleared and ", last-valid cleared" or "")
                    else
                        table.insert(report, string.format(
                            "  %s: %.0f L/kg present (not host, drain logged only)", typeName, pre))
                        SoilLogger.info("SoilDrainVehicle: %.0f of %s present, not host, nothing drained", pre, typeName)
                    end
                    totalDrained = totalDrained + drained
                    totalRefund  = totalRefund  + refund
                elseif pre <= 0 and (currentType == nil or currentType == FillType.UNKNOWN) and isRefused(lastValid) then
                    -- R7: already empty, nothing to drain or refund, but the unit still
                    -- remembers a refused product. Forget it so the next helper purchase is
                    -- not steered back to a product it may not buy.
                    local remembered = customSet[lastValid] or tostring(lastValid)
                    if isServer then
                        pcall(function() veh:setFillUnitLastValidFillType(fuIdx, FillType.UNKNOWN) end)
                        totalCleared = totalCleared + 1
                        table.insert(report, string.format("  %s: empty, remembered refused product forgotten", remembered))
                        SoilLogger.info("SoilDrainVehicle: empty unit remembered refused %s, last-valid cleared", remembered)
                    else
                        table.insert(report, string.format("  %s: empty, remembered refused product (not host, logged only)", remembered))
                    end
                end
            end
        end
    end
    if #report == 0 then
        return "No custom fertilizer found in vehicle or attached implements."
    end

    if not isServer then
        table.insert(report, "(Note: not host - drain logged only; run on the host for full effect)")
    end

    local summary = string.format(
        "=== SoilDrainVehicle ===\n%s\nTotal: %.0f L/kg drained | Refund: %s (50%% of shop price) | Refused products forgotten: %d\n========================",
        table.concat(report, "\n"), totalDrained, UIHelper.formatCurrencyValue(totalRefund), totalCleared
    )
    print(summary)
    return summary
end

function SoilSettingsGUI:consoleCommandSetState(fieldId, n, p, k, ph, om)
    local locked = bypassLockedMsg(); if locked then return locked end
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then
        return "Error: Soil Mod not initialized"
    end
    
    local sys = g_SoilFertilityManager.soilSystem
    local fid = tonumber(fieldId)
    
    if not fid then
        -- No args: open the custom settings panel on the admin page instead.
        -- (The panel lives at manager.settingsPanel; settingsUI is the vanilla
        -- settings-page injector and has no panel field.)
        local panel = g_SoilFertilityManager.settingsPanel
        if panel then
            if not panel:isOpen() then
                panel:open()
            end
            panel.page = "admin"
            return "Opened settings panel. Navigate to Admin -> Set Field State."
        end
        return "Usage: soilSetState <fieldId> <N> <P> <K> <pH> <OM>"
    end
    
    local N = tonumber(n)
    local P = tonumber(p)
    local K = tonumber(k)
    local pH = tonumber(ph)
    local OM = tonumber(om)
    
    if not N or not P or not K or not pH or not OM then
        return "Usage: soilSetState <fieldId> <N> <P> <K> <pH> <OM>"
    end
    
    local field = sys.fieldData[fid]
    if not field then
        sys:initializeField(fid, "wheat")
        field = sys.fieldData[fid]
        if not field then return "Error: Could not initialize field " .. tostring(fid) end
    end
    
    field.nitrogen = N
    field.phosphorus = P
    field.potassium = K
    field.pH = pH
    field.organicMatter = OM

    -- Refresh the in-game map overlays so the change shows immediately (#661). The HUD reads
    -- field-average values live, but the per-cell map overlay (zoneData) and the cached
    -- minimap GRLE kept showing the pre-change values until the next spray pass.
    sys:refreshFieldOverlay(fid)
    if g_SoilFertilityManager.seedGRLEFromFieldData then
        g_SoilFertilityManager:seedGRLEFromFieldData()
    end

    local isServer = g_currentMission and g_currentMission:getIsServer()
    if isServer then
        g_SoilFertilityManager:saveSoilData()
    end
    
    local msg = string.format("Field %d state set to N:%.0f, P:%.0f, K:%.0f, pH:%.1f, OM:%.1f", fid, N, P, K, pH, OM)
    if not isServer then msg = msg .. " (Client only! Run on server to persist)" end
    return msg
end

function SoilSettingsGUI:consoleCommandRecoverField(fieldId)
    local locked = bypassLockedMsg(); if locked then return locked end
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then
        return "Error: Soil Mod not initialized"
    end
    
    local sys = g_SoilFertilityManager.soilSystem
    local fid = tonumber(fieldId)
    
    if not fid then
        -- try to get player field
        local function getPlayerFieldId()
            local x, z = nil, nil
            if g_localPlayer and g_localPlayer.rootNode then
                local ok, wx, _, wz = pcall(getWorldTranslation, g_localPlayer.rootNode)
                if ok and wx then x, z = wx, wz end
            end
            if x == nil and g_currentMission and g_currentMission.controlledVehicle then
                local v = g_currentMission.controlledVehicle
                if v and v.rootNode then
                    local ok, wx, _, wz = pcall(getWorldTranslation, v.rootNode)
                    if ok and wx then x, z = wx, wz end
                end
            end
            if x == nil then return nil end
            if g_fieldManager then
                local ok, f = pcall(function() return g_fieldManager:getFieldAtWorldPosition(x, z) end)
                if ok and f and f.farmland and f.farmland.id then return f.farmland.id end
            end
            if g_farmlandManager then
                local ok, farmland = pcall(function() return g_farmlandManager:getFarmlandAtWorldPosition(x, z) end)
                if ok and farmland and farmland.id and farmland.id > 0 then return farmland.id end
            end
            return nil
        end
        fid = getPlayerFieldId()
        if not fid then
            return "Usage: soilRecoverField <fieldId> (or stand on a field)"
        end
    end
    
    local defaults = SoilConstants and SoilConstants.FIELD_DEFAULTS or {
        nitrogen=50, phosphorus=50, potassium=50, pH=6.5, organicMatter=5.0
    }
    
    local field = sys.fieldData[fid]
    if not field then
        sys:initializeField(fid, "wheat")
        field = sys.fieldData[fid]
        if not field then return "Error: Could not initialize field " .. tostring(fid) end
    end
    
    field.nitrogen = defaults.nitrogen
    field.phosphorus = defaults.phosphorus
    field.potassium = defaults.potassium
    field.pH = defaults.pH
    field.organicMatter = defaults.organicMatter
    
    local isServer = g_currentMission and g_currentMission:getIsServer()
    if isServer then
        g_SoilFertilityManager:saveSoilData()
    end
    
    local msg = string.format("Field %d recovered to defaults.", fid)
    if not isServer then msg = msg .. " (Client only! Run on server to persist)" end
    return msg
end

--- Re-roll the starting soil profile (N/P/K/pH/OM) of every field using the current
--- regional-variation logic. Lets existing saves pick up the 2.4.2.6 variation without
--- starting a new game (issue #632). Crop history, money and progression are untouched.
function SoilSettingsGUI:consoleCommandRerollFields()
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then
        return "Error: Soil Mod not initialized"
    end

    -- Multiplayer: only the server owns field data; a client re-roll would desync.
    local isServer = g_currentMission and g_currentMission:getIsServer()
    if not isServer then
        return "Re-roll must be run on the server/host (it owns the field data)."
    end

    local soilSystem = g_SoilFertilityManager.soilSystem
    local count, rerolledIds = soilSystem:rerollAllFields()
    g_SoilFertilityManager:saveSoilData()
    -- Joined clients mirror fieldData: send them the re-rolled fields now instead of
    -- leaving them on the old values until they rejoin (same as SoilRerollUnownedFields).
    if SoilNetworkEvents_BroadcastFieldUpdate and type(rerolledIds) == "table" then
        for _, fieldId in ipairs(rerolledIds) do
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, soilSystem.fieldData[fieldId])
        end
    end

    return string.format(
        "Re-rolled starting soil (N, P, K, pH, OM) for %d fields and saved. " ..
        "Fields now vary by region; reopen the soil map if it looks stale. " ..
        "Joined players get the new field values now; their soil map layer refreshes when they rejoin.", count)
end

function SoilSettingsGUI:consoleCommandRerollUnownedFields()
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then
        return "Error: Soil Mod not initialized"
    end

    -- Multiplayer: only the server owns field data; a client re-roll would desync.
    local isServer = g_currentMission and g_currentMission:getIsServer()
    if not isServer then
        return "Re-roll must be run on the server/host (it owns the field data)."
    end

    local soilSystem = g_SoilFertilityManager.soilSystem
    local rerolled, skipped, rerolledIds = soilSystem:rerollUnownedFields()
    if rerolled == nil then
        return string.format("Re-roll aborted, nothing changed: %s.", tostring(skipped))
    end
    g_SoilFertilityManager:saveSoilData()
    -- Joined clients mirror fieldData: send them the re-rolled fields now instead of
    -- leaving them on the old values until they rejoin. Only those fields: a full
    -- resync would also rebuild every OWNED field's client entry from scratch.
    if SoilNetworkEvents_BroadcastFieldUpdate and type(rerolledIds) == "table" then
        for _, fieldId in ipairs(rerolledIds) do
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, soilSystem.fieldData[fieldId])
        end
    end

    return string.format(
        "Re-rolled starting soil for %d field(s) no farm owns and saved; " ..
        "left %d field(s) owned by a farm, under a contract or NPC-managed untouched. Reopen the soil map if it looks stale. " ..
        "Joined players get the new field values now; their soil map layer refreshes when they rejoin.",
        rerolled, skipped)
end

--- SoilAddCrop <name>
--- Adds a custom crop to the per-crop tuning table (issue #717), seeded from the
--- generic CROP_EXTRACTION_DEFAULT. The Crop Tuning Editor then lists it for N/P/K
--- adjustment, and it is persisted to soilCropTuning.xml.
function SoilSettingsGUI:consoleCommandAddCrop(name)
    if not g_SoilFertilityManager or not g_SoilFertilityManager.cropTuning then
        return "Error: Soil Mod not initialized"
    end
    if name == nil or name == "" then
        return "Usage: SoilAddCrop <name>  (e.g. SoilAddCrop triticale)"
    end

    -- The crop tuning table feeds the server-side simulation; a client edit would
    -- only touch its local copy and desync, so gate this to the server/host.
    local isServer = g_currentMission and g_currentMission:getIsServer()
    if not isServer then
        return "SoilAddCrop must be run on the server/host (it owns the simulation)."
    end

    local ok, err = g_SoilFertilityManager.cropTuning:addCrop(name)
    if not ok then
        return string.format("Could not add crop '%s': %s", tostring(name), tostring(err))
    end

    local key   = name:gsub("%s+", ""):lower()
    local rates = g_SoilFertilityManager.cropTuning:getRates(key)
    return string.format(
        "Added crop '%s' (N=%.2f P=%.2f K=%.2f). Open the Crop Tuning Editor to adjust it.",
        key, rates and rates.N or 0, rates and rates.P or 0, rates and rates.K or 0)
end


--- SF-20 relief acceptance check. Runs the brief's three in-game checks on one
--- field and reports numbers plus a verdict, so the result is something a
--- second person can reproduce rather than a judgement about a picture.
function SoilSettingsGUI:consoleCommandReliefCheck(fieldIdStr)
    if not g_SoilFertilityManager or not g_SoilFertilityManager.soilSystem then
        return "Error: Soil Mod not initialized"
    end
    local soilSystem = g_SoilFertilityManager.soilSystem

    local fieldId = tonumber(fieldIdStr)
    if fieldId == nil then
        -- Default to the field under the player, the same detection the HUD uses.
        local hud = g_SoilFertilityManager.soilHUD
        fieldId = hud and hud.cachedFieldId or nil
    end
    if fieldId == nil then
        return "Usage: SoilReliefCheck <fieldId>   (or stand on a field)"
    end

    local r, err = soilSystem:reliefCheck(fieldId)
    if r == nil then
        return string.format("SoilReliefCheck: %s", tostring(err))
    end

    local lines = {
        string.format("=== SF-20 relief check, field %d ===", fieldId),
        string.format("  samples %d   ground range %.2f m   flat guard %.2f m",
            r.samples, r.reliefRange, r.flatGuard),
    }

    if r.isFlat then
        lines[#lines + 1] = "  FLAT FIELD: below the guard, so no relief is expected here."
        lines[#lines + 1] = "  This is a PASS for the flat-neutrality check, not a failure."
        lines[#lines + 1] = string.format("  OM spread %.3f pts (should be the cosmetic spread only)", r.omSpread)
        return table.concat(lines, "\n")
    end

    -- CHECK 4: direction. The one that matters most; inverted means the mod is
    -- telling the player the opposite of the truth.
    local dirOk = r.lowGroundOM > r.highGroundOM
    lines[#lines + 1] = string.format("  low ground  OM %.3f %%", r.lowGroundOM)
    lines[#lines + 1] = string.format("  high ground OM %.3f %%", r.highGroundOM)
    lines[#lines + 1] = string.format("  DIRECTION : %s (low must read higher)",
        dirOk and "PASS" or "FAIL - SIGN INVERTED")

    -- CHECK 6: magnitude. Spread should be about the amplitude, never far over.
    local magOk = r.amplitude <= 0 or r.omSpread <= r.amplitude * 1.35
    lines[#lines + 1] = string.format("  OM spread %.3f pts vs amplitude %.3f pts", r.omSpread, r.amplitude)
    lines[#lines + 1] = string.format("  MAGNITUDE : %s (spread must not exceed the amplitude)",
        magOk and "PASS" or "FAIL - went multiplicative somewhere")

    -- CHECK 5: conservation. The sampled mean should sit on the field figure;
    -- a drift means the deviation is being stored rather than derived.
    local drift = math.abs(r.omSampledMean - r.fieldOM)
    local consOk = drift <= math.max(0.05, r.amplitude * 0.25)
    lines[#lines + 1] = string.format("  sampled mean %.3f vs field figure %.3f (drift %.3f)",
        r.omSampledMean, r.fieldOM, drift)
    lines[#lines + 1] = string.format("  CONSERVATION: %s (cells vary, the field total must not move)",
        consOk and "PASS" or "FAIL - deviation is being written, not derived")

    return table.concat(lines, "\n")
end
