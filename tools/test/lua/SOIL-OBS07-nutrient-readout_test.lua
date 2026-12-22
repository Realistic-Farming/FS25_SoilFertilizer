--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/SoilSensorManager.lua, src/ui/SoilSmartSensorPanel.lua

local a = { id = 1, spec_sprayer = {}, spec_variableWorkWidth = { sections = { {} } } }
local b = { id = 2, spec_sprayer = {}, spec_variableWorkWidth = { sections = { {} } } }
local entryA, entryB = { object = a }, { object = b }
local selected, requested = entryA, nil
local cab = { spec_attacherJoints = { attachedImplements = { entryA, entryB } },
    getSelectedImplement = function() return selected end }
a.getAttacherVehicle = function() return cab end
b.getAttacherVehicle = function() return cab end
g_localPlayer = { getIsInVehicle = function() return true end, getCurrentVehicle = function() return cab end }
local settings = { enabled = true, smartSensorEnabled = true }
local manager = SoilSensorManager.new()
manager:setSensor(a.id, SoilSensorManager.MODE.NUTRIENT, true)
g_SoilFertilityManager = { settings = settings, sensorManager = manager, soilHUD = { panelX = 0.2, panelY = 0.5 } }
g_currentMission = {}
g_gui = nil
RenderText = { ALIGN_LEFT = 0, ALIGN_CENTER = 1 }
g_i18n = {
    hasText = function(_, key) return key == "sf_sensor_sync_pending" or key == "sf_sensor_lowest_npk" end,
    getText = function(_, key)
        if key == "sf_sensor_sync_pending" then return "Waiting for sensor state" end
        if key == "sf_sensor_lowest_npk" then return "Lowest N/P/K %.0f" end
        return key
    end,
}
local messages, dots = {}, 0
function setTextBold() end
function setTextColor() end
function setTextAlignment() end
function renderText(_, _, _, text) messages[#messages + 1] = text end
function SoilNetworkEvents_IsCabSensorStateReady(vehicle)
    requested = vehicle
    return vehicle == a
end
local screen = SoilSmartSensorPanel.new({}, settings)
screen.initialized = true
screen.drawRect = function(_, _, _, _, _, color)
    if color == SoilSmartSensorPanel.C_ON or color == SoilSmartSensorPanel.C_OFF then dots = dots + 1 end
end
local panelFieldInfo = { nitrogen = 42, phosphorus = 42, potassium = 42 }
screen.getFieldData = function(_, _vehicle)
    return 1, panelFieldInfo
end

screen:draw()
T.eq("Readout uses the active sprayer", screen:getActiveSprayer(), a)
T.eq("Known A shows its own nutrient reading", table.concat(messages, "|"):find("42", 1, true) ~= nil, true)
T.eq("The summary explicitly identifies the lowest N/P/K value",
    table.concat(messages, "|"):find("Lowest N/P/K 42", 1, true) ~= nil, true)
T.eq("Known A renders sensor state dots", dots, 3)
messages, dots = {}, 0
panelFieldInfo = {
    nitrogen = { value = 0, exact = 0, status = "Poor" },
    phosphorus = { value = 21, exact = 21.5, status = "Fair" },
    potassium = { value = 34, exact = 34.25, status = "Fair" },
}
screen:draw()
T.eq("Production getFieldInfo nutrient records render zero without throwing",
    table.concat(messages, "|"):find("Lowest N/P/K 0", 1, true) ~= nil, true)
messages, dots = {}, 0
panelFieldInfo = {
    nitrogen = { value = 12, status = "Poor" },
    phosphorus = { value = 20, status = "Fair" },
    potassium = { value = 34, status = "Fair" },
}
screen:draw()
T.eq("Legacy production nutrient records without exact still render",
    table.concat(messages, "|"):find("Lowest N/P/K 12", 1, true) ~= nil, true)
messages, dots = {}, 0
panelFieldInfo = {
    nitrogen = { value = 18, exact = 12 },
    phosphorus = nil,
    potassium = { value = 20, exact = 20 },
}
screen:draw()
T.eq("An unavailable nutrient keeps the sensor value blank",
    table.concat(messages, "|"):find("Lowest N/P/K", 1, true), nil)
messages, dots = {}, 0
panelFieldInfo = {
    nitrogen = { value = 18, exact = 12 },
    phosphorus = { value = 20, exact = 21.5 },
    potassium = { value = 34, exact = 34.25 },
}
screen:draw()
T.eq("Exact numeric reading takes precedence over rounded value",
    table.concat(messages, "|"):find("Lowest N/P/K 12", 1, true) ~= nil, true)
T.summary()
