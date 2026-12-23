-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Shared Utilities
-- =========================================================
-- Author: TisonK
-- =========================================================

SoilUtils = SoilUtils or {}

--- The engine Field whose farmland has this id, or nil. Soil's fieldData is keyed by
--- FARMLAND id (see SoilFertilityManager:seedGRLEFromFieldData and
--- SoilFertilitySystem:_fsFieldFor), while g_fieldManager.fields is an array in the map's
--- own order, so fields[farmlandId] is a different Field whenever the two numberings
--- differ (and on a map with a split or skipped farmland, they do). A client that
--- indexed the array painted another field's polygon into the soil layers. This search
--- never falls back to the array index, and pairs() keeps it right on maps whose
--- fields table has holes.
---@param farmlandId number
---@return table|nil field
function SoilUtils.getFieldByFarmlandId(farmlandId)
    if farmlandId == nil then return nil end
    local fields = g_fieldManager and g_fieldManager.fields
    if not fields then return nil end
    for _, f in pairs(fields) do
        if f and f.farmland and f.farmland.id == farmlandId then
            return f
        end
    end
    return nil
end

--- The vehicle the LOCAL player is in (driving or riding), or nil. FS25 has no
--- g_currentMission.controlledVehicle: nothing in the 1.24 scripts assigns it, so a
--- read of it is always nil. The engine asks the player instead
--- (DensityMapHeightManager.lua:633), and so does this. The on-foot state answers nil
--- (PlayerOnFootStateMachine.lua:67) and a dedicated server has no local player, so
--- both read as "no vehicle" rather than raising.
function SoilUtils.getLocalPlayerVehicle()
    local player = g_localPlayer
    if player == nil then
        return nil
    end
    local ok, vehicle = pcall(player.getCurrentVehicle, player)
    if ok then
        return vehicle
    end
    return nil
end

--- The active VehicleCamera of the vehicle the LOCAL player is in, or nil. FS25 has no
--- spec_cameraSystem (it appears nowhere in the 1.24 scripts). A driven vehicle is an
--- Enterable and answers getActiveCamera() (Enterable.lua:1128), a VehicleCamera whose
--- rotX, rotY, rotZ and rotateNode it re-applies each frame (VehicleCamera.lua:174-175, :228).
--- A vehicle that is not Enterable, or a getter that raises, reads as no camera.
function SoilUtils.getLocalPlayerVehicleCamera()
    local vehicle = SoilUtils.getLocalPlayerVehicle()
    if vehicle == nil then
        return nil
    end
    local ok, camera = pcall(vehicle.getActiveCamera, vehicle)
    if ok then
        return camera
    end
    return nil
end

--- Returns true if the local player has admin rights.
--- Single-player: always true. Dedicated server console: always true.
--- Multiplayer client: checks master-user flag.
function SoilUtils.isPlayerAdmin()
    if not g_currentMission then return false end
    if not (g_currentMission.missionDynamicInfo and
            g_currentMission.missionDynamicInfo.isMultiplayer) then
        return true
    end
    if g_dedicatedServer then return true end
    local user = g_currentMission.userManager and
                 g_currentMission.userManager:getUserByUserId(g_currentMission.playerUserId)
    return user ~= nil and user:getIsMasterUser()
end

--- Returns the localized display name for a crop given its internal fruit-type name
--- (e.g. "WHEAT", "GREENRYE"). Soil data stores the raw uppercase identifier; rendering
--- it directly (capitalised, underscores → spaces) showed English names to every locale -
--- the Bodenmonitor mistranslation in #635. Each fruit type owns a fill type whose .title
--- is already localized by the engine, so resolve through that. Falls back to a prettified
--- raw name when no fruit/fill type matches (custom or unknown crops still read cleanly).
--- Returns nil for empty/nil input so callers can show their own "Fallow" label.
function SoilUtils.getCropDisplayName(name)
    if not name or name == "" then return nil end
    if g_fruitTypeManager then
        local fruitType = g_fruitTypeManager:getFruitTypeByName(name)
        if fruitType and fruitType.fillType and fruitType.fillType.title
           and fruitType.fillType.title ~= "" then
            return fruitType.fillType.title
        end
    end
    return (name:sub(1, 1):upper() .. name:sub(2):lower()):gsub("_", " ")
end

--- Returns the localised display name for a product given its FERTILIZER_PROFILES key
--- ("LIQUID_POTASH", "LIQUIDLIME", "UAN32"). Rendering the key shows an English code name to
--- every locale (guide-shoot report, Treatment panel). Each product owns a fill type whose
--- .title the engine has already localised, so resolve through that.
--- The fallback deliberately differs from getCropDisplayName: half of these keys are acronyms
--- (MAP, DAP, AMS, AN, UAN32) that title case would wreck ("Map", "Dap", "An"), so the case is
--- left alone and only the underscores are opened up. pcall-wrapped: this runs inside draws.
--- Returns nil for empty/nil input so a caller can pick its own placeholder.
---@param name string|nil
---@return string|nil
function SoilUtils.getProductDisplayName(name)
    if not name or name == "" then return nil end
    if g_fillTypeManager then
        local ok, ft = pcall(g_fillTypeManager.getFillTypeByName, g_fillTypeManager, name)
        if ok and ft ~= nil and type(ft.title) == "string" and ft.title ~= "" then
            return ft.title
        end
    end
    return (tostring(name):gsub("_", " "))
end

--- Resolves the authoritative fill-type INDEX for a sprayer/spreader (issue #708).
---
--- The physical tank contents are the ground truth for what is actually being applied.
--- When AI/Courseplay restarts the implement at a headland turn, vanilla
--- Sprayer:onStartWorkAreaProcessing can resolve wap.sprayFillType through the AI's
--- fill-type selection / external-source path. On machines with multiple eligible fill
--- units this leaves wap.sprayFillType pointing at a different fill type than what is
--- physically loaded, which both mislabels the HUD "Pass:" line AND credits the wrong
--- nutrient profile to the soil.
---
--- Rule: if getSprayerFillUnitIndex() + getFillUnitFillType() returns a valid, non-UNKNOWN
--- type, the physical tank wins. Only when the tank reads empty/UNKNOWN - external-fill
--- BUY mode, or a source trailer feeding an empty sprayer - do we keep the passed-in
--- fallback (typically wap.sprayFillType), which then legitimately carries the intended
--- product. All pcall-wrapped so a malformed modded sprayer can never crash the caller.
---
--- @param sprayer table  the Sprayer-spec vehicle
--- @param fallbackIndex number|nil  index to use when the tank is empty/UNKNOWN
--- @return number|nil  the resolved fill-type index (physical tank, else fallbackIndex)
function SoilUtils.resolveSprayerFillTypeIndex(sprayer, fallbackIndex)
    if not sprayer then return fallbackIndex end

    -- #780: when vanilla is drawing product from an EXTERNAL source (tractor side
    -- tank / nurse tank / attached supply implement), wap.sprayVehicle points at
    -- that vehicle. Once the planter's own tank reads 0, getActiveSprayType() can
    -- return nil and getSprayerFillUnitIndex() falls back to spec.fillUnitIndex,
    -- which may be a DIFFERENT local unit still holding a valid product (seed tank,
    -- second product tank). Trusting that stale local type overrides the correct
    -- wap.sprayFillType, fails the nutrient-profile check in the sprayer hook, and
    -- silently kills NPK credit while vanilla keeps draining the side tanks.
    -- When an external source is active, wap.sprayFillType is authoritative.
    local spec = sprayer.spec_sprayer
    local wap = spec and spec.workAreaParameters
    if wap and wap.sprayVehicle ~= nil and wap.sprayVehicle ~= sprayer then
        return fallbackIndex
    end

    if sprayer.getSprayerFillUnitIndex == nil or sprayer.getFillUnitFillType == nil then
        return fallbackIndex
    end
    local okFui, fillUnitIndex = pcall(function() return sprayer:getSprayerFillUnitIndex() end)
    if okFui and fillUnitIndex then
        local okFt, tankFt = pcall(function() return sprayer:getFillUnitFillType(fillUnitIndex) end)
        if okFt and tankFt and tankFt > 0 and tankFt ~= FillType.UNKNOWN then
            local okLvl, lvl = pcall(function() return sprayer:getFillUnitFillLevel(fillUnitIndex) end)
            if okLvl and lvl and lvl > 0 then
                return tankFt
            end
        end
    end
    return fallbackIndex
end
