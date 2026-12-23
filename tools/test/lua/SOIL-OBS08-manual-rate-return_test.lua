--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SprayerRateManager.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, src/SoilFertilityManager.lua
local vehicle = { id=7, isServer=true, spec_sprayer={workAreaParameters={usage=100,usagePerMin=60}} }
vehicle.rootVehicle = vehicle
g_localPlayer = { getIsInVehicle=function() return true end, getCurrentVehicle=function() return vehicle end }
g_currentMission = { getIsClient=function() return true end }
local rates = SprayerRateManager.new()
-- Liquid urea on a non-legume field above the N target reaches 0.2x without a pH factor.
local field = { pH=6.5, nitrogen={value=100}, phosphorus={value=50}, potassium={value=75}, organicMatter=5 }
local hud = { cachedFieldId=7, getSprayerFillType=function() return {name="LIQUID_UREA"} end }
local soil = { getFieldInfo=function() return field end, updatePHWorkAuto=function() return 1 end }
local mgr = setmetatable({ settings={enabled=true,autoRateControl=true}, soilSystem=soil, soilHUD=hud,
    sprayerRateManager=rates, _autoRateTimer=0 }, {__index=SoilFertilityManager})
g_SoilFertilityManager = mgr
Utils = Utils or {}
Utils.appendedFunction = function(original, appended)
    return function(...) original(...); appended(...) end
end
Sprayer = { onStartWorkAreaProcessing=function(self)
    self.spec_sprayer.workAreaParameters.usage=100
    self.spec_sprayer.workAreaParameters.usagePerMin=60
end }
local hooks = HookManager.new()
T.eq("rate hook installed", hooks:installSprayerStartHook(), true)
local function applied()
    Sprayer.onStartWorkAreaProcessing(vehicle, 16, {})
    return vehicle.spec_sprayer.workAreaParameters
end
mgr:onSprayerRateDownInput() -- 1.0 to 0.9
mgr:onSprayerRateDownInput() -- 0.9 to 0.8
T.eq("explicit manual selection", rates:getMultiplier(7), 0.8)
T.eq("manual application before AUTO", applied().usage, 80)
mgr:onToggleAutoInput()
mgr:updateAutoRates(5000)
T.eq("actual calculated AUTO rate", rates:getMultiplier(7), 0.2)
T.eq("AUTO reaches the sprayer", applied().usage, 20)
mgr:onToggleAutoInput()
T.eq("manual display index restored", rates:getIndex(7), 8)
T.eq("manual display multiplier restored", rates:getMultiplier(7), 0.8)
local wap = applied()
T.eq("restored selection reaches the sprayer", wap.usage, 80)
T.eq("per-minute usage restored", wap.usagePerMin, 48)
T.eq("applied multiplier records restored rate", wap.sfRateMult, 0.8)
mgr:onToggleAutoInput()
rates:setManualIndex(7, 6) -- explicit change while AUTO is armed
mgr:updateAutoRates(5000)
mgr:onToggleAutoInput()
T.eq("latest explicit choice survives another AUTO cycle", rates:getMultiplier(7), 0.6)
T.eq("latest explicit choice reaches the sprayer", applied().usage, 60)
T.eq("another vehicle retains its default", rates:getMultiplier(8), 1)
