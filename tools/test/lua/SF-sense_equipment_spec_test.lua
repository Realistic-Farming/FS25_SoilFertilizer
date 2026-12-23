--!load: src/utils/Logger.lua, src/config/Constants.lua, src/SoilSensorManager.lua, src/specializations/SFSenseConfig.lua, src/SprayerRateManager.lua
--!text: src/main.lua

local mode = SoilSensorManager.MODE
local function xml(categories, products, areas, seeder)
    return {
        hasProperty = function(_, key)
            return key == "vehicle.sprayer" or areas and key == "vehicle.workAreas.workArea"
                or seeder and key == "vehicle.sowingMachine"
        end,
        iterate = function(_, key, callback)
            if key == "vehicle.fillUnit.fillUnitConfigurations.fillUnitConfiguration" then
                callback(1, "config")
            elseif key == "config.fillUnits.fillUnit" then
                callback(1, "unit")
            end
        end,
        getValue = function(_, key)
            if key == "unit#fillTypeCategories" then return categories end
            if key == "unit#fillTypes" then return products end
        end,
    }
end

local spray = xml("sprayer", "LIQUIDFERTILIZER", true)
local dry = xml("fertilizer", "FERTILIZER", true)
local slurry = xml("slurryTank", "DIGESTATE", true)
local manure = xml("MANURESPREADER", "MANURE", true)
local drill = xml("fertilizer", "MAP DAP", true, true)
local seedOnly = xml("", "SEEDS", true, true)
local tank = xml("sprayer", "LIQUIDFERTILIZER", false)
local registrations = {}
local owner = { addConfigurationType = function(_, name) registrations[name] = true end }
g_vehicleConfigurationManager = owner
g_i18n = { getText = function(_, name) return name end }
VehicleConfigurationItem = { new = function(id) return { config = id } end }
local foreignValue = {}
ConfigurationUtil = {
    getConfigurationsFromXML = function(_, input)
        if input == spray then return { other = foreignValue }, { other = 9 } end
        if input == dry or input == tank then return nil, nil end
        return {}, {}
    end,
    getDefaultConfigIdFromItems = function(items) return items[1].isDefault and 1 or 2 end,
}
local availability = { [mode.SPRAY_SENSE] = true, [mode.SPREAD_SENSE] = true, [mode.SEE_SPRAY] = true }
local onAvailability
local function available(id)
    if onAvailability ~= nil then onAvailability() end
    return availability[id] == true
end
local function read(shop, vehicleXML)
    return ConfigurationUtil.getConfigurationsFromXML(shop, vehicleXML, "vehicle")
end

T.eq("No fixture advertises a paid option before route verification", read(owner, spray).sfSpraySense, nil)
T.eq("Real shop hook installs with its route provider", SFSenseConfig.install(available), true)
T.eq("Installing the exact same capability provider is idempotent", SFSenseConfig.install(available), true)
T.eq("Replacing capability authority is refused", SFSenseConfig.install(function() return true end), false)
local shown, defaults = read(owner, spray)
T.eq("Liquid machine uses Spray Sense", shown.sfSpraySense[2].price, 3500)
T.eq("Default option costs zero", shown.sfSpraySense[1].price, 0)
T.eq("Registered default remains No", defaults.sfSpraySense, 1)
T.eq("The shop never replaces See & Spray's original registration", registrations.sfSeeSpray, nil)
T.eq("Other config and default are untouched", shown.other == foreignValue and defaults.other, 9)
T.eq("Other configuration managers are untouched", read({}, spray).sfSpraySense, nil)
local tankConfigs, tankDefaults = read(owner, tank)
T.eq("Feed-only front tank keeps the native absence of configurations", tankConfigs, nil)
T.eq("Feed-only front tank keeps the native absence of defaults", tankDefaults, nil)
local spreadShop, spreadDefaults = read(owner, dry)
T.eq("Dry spreaders get Spread Sense even when the native lists are absent",
    spreadShop and spreadShop.sfSpreadSense and spreadShop.sfSpreadSense[2].price, 1800)
T.eq("Only the added option gets a native default", spreadDefaults and spreadDefaults.sfSpreadSense, 1)
T.eq("Starter drills get Spread Sense", read(owner, drill).sfSpreadSense[2].price, 1800)
T.eq("Seed-only drills are not sold fertilizer sensing", read(owner, seedOnly).sfSpreadSense, nil)
T.eq("Slurry is withheld while its controlled route is unavailable", read(owner, slurry).sfSlurrySense, nil)
T.eq("Manure is withheld while its controlled route is unavailable", read(owner, manure).sfManureSense, nil)
availability[mode.SLURRY_SENSE], availability[mode.MANURE_SENSE] = true, true
T.eq("Capable slurry route offers its own price", read(owner, slurry).sfSlurrySense[2].price, 4500)
T.eq("Capable manure route offers its own price", read(owner, manure).sfManureSense[2].price, 2500)
T.eq("Liquid and dry organic machines never receive each other's option", read(owner, manure).sfSlurrySense, nil)

WorkAreaType = { SPRAYER = 17 }
FillType = { UNKNOWN = 0 }
local typeId, level, external = 10, 10, false
local processor = function() return 0, 0 end
g_fillTypeManager = { getFillTypeByIndex = function(_, index)
    if index == 10 then return { index = index, name = "LIQUIDFERTILIZER" } end
    if index == 11 then return { index = index, name = "LIQUIDMANURE" } end
    if index == 12 then return { index = index, name = "FERTILIZER" } end
end }
local v = { id = 7, isServer = true, xmlFile = spray, spec_sprayer = { supportedSprayTypes = { 10 } },
    processSprayerArea = processor,
    spec_workArea = { workAreas = { { index = 1, type = WorkAreaType.SPRAYER,
        functionName = "processSprayerArea", processingFunction = processor } } },
    configurations = { sfSpraySense = 2, sfSeeSpray = 2, sfSpreadSense = 2 },
    rootVehicle = { id = 6 },
    getSprayerFillUnitIndex = function() return 1 end,
    getFillUnitFillType = function() return typeId end,
    getFillUnitLastValidFillType = function() return 10 end,
    getFillUnitFillLevel = function() return level end,
    getIsSprayerExternallyFilled = function() return external end,
}
local manager = { settings = { enabled = true, autoRateControl = true },
    sensorManager = SoilSensorManager.new(), sprayerRateManager = SprayerRateManager.new() }
T.eq("Fitted and available means engaged by default", SFSenseConfig.isEngaged(v, mode.SPRAY_SENSE, manager.sensorManager), true)
T.eq("An incorrect saved option never makes a liquid sprayer a dry spreader",
    SFSenseConfig.canSwitch(v, mode.SPREAD_SENSE), false)
T.eq("See & Spray keeps its distinct purchased switch", SFSenseConfig.canSwitch(v, mode.SEE_SPRAY), true)
local sprayArea = v.spec_workArea.workAreas[1]
sprayArea.functionName = "processOtherArea"
T.eq("A same-type foreign processor cannot operate the purchased Soil Spray Sense route",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
sprayArea.functionName, sprayArea.index = "processSprayerArea", 2
T.eq("An index outside the live WorkArea slot cannot operate the purchased route",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
sprayArea.index = 1
v.spec_sprayer.supportedSprayTypes[3] = 12
T.eq("A sparse configured product carrier cannot classify a vehicle as Soil equipment",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
v.spec_sprayer.supportedSprayTypes[3] = nil
onAvailability = function() sprayArea.functionName = "processOtherArea" end
T.eq("A provider callback cannot displace the configured processor while enabling its switch",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
onAvailability, sprayArea.functionName = nil, "processSprayerArea"
onAvailability = function() sprayArea.processingFunction = function() return 0, 0 end end
T.eq("Availability cannot substitute the callable while the original XML name survives",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
onAvailability, sprayArea.processingFunction = nil, processor
onAvailability = function() v.spec_sprayer.supportedSprayTypes[1] = 12 end
T.eq("Changing a product in the same dense table cannot retain the former eligibility",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
onAvailability, v.spec_sprayer.supportedSprayTypes[1] = nil, 10
onAvailability = function() v.spec_workArea.workAreas[3] = sprayArea end
T.eq("A sparse live WorkArea table cannot pass through the availability callback",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
onAvailability, v.spec_workArea.workAreas[3] = nil, nil
local wrapper = function(...) return processor(...) end
HookManager = { SPRAYER_GATE_SITE = "tested Soil permanent route", workAreaRecords = {} }
local record = { active = true, site = HookManager.SPRAYER_GATE_SITE, wrapper = wrapper, predecessor = processor }
HookManager.workAreaRecords[sprayArea] = { processSprayerArea = record }
sprayArea.processingFunction = wrapper
T.eq("The captured live Soil wrapper keeps the legitimate control eligible",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), true)
record.active = false
T.eq("An inactive Soil wrapper does not inherit its old configured eligibility",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
HookManager, sprayArea.processingFunction = nil, processor
T.eq("The legitimate configured slot remains eligible", SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), true)
v.spec_sprayer.supportedSprayTypes = { 12 }
T.eq("A dry configured build cannot operate liquid equipment based on its aggregate XML",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), false)
T.eq("The same dry configured build recognizes the correct installed dry option",
    SFSenseConfig.canSwitch(v, mode.SPREAD_SENSE), true)
v.xmlFile, v.spec_sprayer.supportedSprayTypes = nil, { 10 }
T.eq("A closed store XML does not hide a legitimately configured applicator",
    SFSenseConfig.canSwitch(v, mode.SPRAY_SENSE), true)
T.summary()
