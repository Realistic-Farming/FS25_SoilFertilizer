-- Soil-owned shop configurations. The deployment owner supplies capability
-- truth because the shop can load before a career has a fine-grid registry.
do
SFSenseConfig = {}
local Config = SFSenseConfig
local mode = SoilSensorManager.MODE
local options = {
    { id = "sfSpraySense", label = "sf_config_spraySense", price = 3500, mode = mode.SPRAY_SENSE,
        allowed = { SPRAYER = true } },
    { id = "sfSpreadSense", label = "sf_config_spreadSense", price = 1800, mode = mode.SPREAD_SENSE,
        allowed = { SPREADER = true, SEEDER = true } },
    { id = "sfSlurrySense", label = "sf_config_slurrySense", price = 4500, mode = mode.SLURRY_SENSE,
        allowed = { SLURRY = true } },
    { id = "sfManureSense", label = "sf_config_manureSense", price = 2500, mode = mode.MANURE_SENSE,
        allowed = { MANURE = true } },
    -- The existing See & Spray specialization owns this shop option.
    { id = "sfSeeSpray", label = "sf_config_seeSpray", mode = mode.SEE_SPRAY,
        allowed = { SPRAYER = true } },
}
local byMode = {}
for _, entry in ipairs(options) do byMode[entry.mode] = entry end
local isAvailable

local function words(text, set)
    if type(text) ~= "string" then return end
    for word in string.gmatch(text, "%S+") do set[string.lower(word)] = true end
end

-- Use the validated vehicle XML branches already used by Soil's shop hooks.
-- Reuse the same classification in the shop and on the configured implement.
function Config.classify(xml, key)
    if xml == nil or type(key) ~= "string" or type(xml.hasProperty) ~= "function"
        or type(xml.iterate) ~= "function" or type(xml.getValue) ~= "function"
        or not xml:hasProperty(key .. ".sprayer")
        or not (xml:hasProperty(key .. ".workAreas.workArea")
            or xml:hasProperty(key .. ".workAreas.workAreaConfigurations")) then return nil end
    local categories, types = {}, {}
    xml:iterate(key .. ".fillUnit.fillUnitConfigurations.fillUnitConfiguration", function(_, cfg)
        xml:iterate(cfg .. ".fillUnits.fillUnit", function(_, unit)
            words(xml:getValue(unit .. "#fillTypeCategories"), categories)
            words(xml:getValue(unit .. "#fillTypes"), types)
        end)
    end)
    xml:iterate(key .. ".sprayer.sprayTypes.sprayType", function(_, spray)
        words(xml:getValue(spray .. "#fillTypes"), types)
    end)
    local liquid = categories.sprayer or types.liquidfertilizer or types.herbicide
    local dry = categories.fertilizer or types.fertilizer or categories.lime or types.lime
    if xml:hasProperty(key .. ".sowingMachine") then
        if liquid or dry then return "SEEDER" end
        return nil
    end
    if liquid then return "SPRAYER" end
    if dry then return "SPREADER" end
    if categories.slurrytank or types.liquidmanure or types.digestate then return "SLURRY" end
    if categories.manurespreader or categories.manurespreader_orchards or types.manure then return "MANURE" end
end

local function available(entry, class, vehicle)
    if entry == nil or not entry.allowed[class] or isAvailable == nil then return false end
    local checked, result = pcall(isAvailable, entry.mode, class, vehicle)
    return checked and result == true
end

local function denseLength(list)
    if type(list) ~= "table" then return nil end
    local length, count = #list, 0
    for key in pairs(list) do
        if type(key) ~= "number" or key < 1 or key > length or key % 1 ~= 0 then return nil end
        count = count + 1
    end
    if count == length then return length end
end

-- The menu lists all XML variants. The configured machine may have only
-- some of their spray types, and its source XML need not remain open.
local function liveClass(vehicle, supported, manager)
    local liquid, dry, slurry, manure = false, false, false, false
    local rates = SoilConstants.SPRAYER_RATE.BASE_RATES
    for _, index in ipairs(supported) do
        local product = manager:getFillTypeByIndex(index)
        if type(product) == "table" and product.index == index then
            local name = product.name
            if name == "LIQUIDMANURE" or name == "DIGESTATE" then
                slurry = true
            elseif name == "MANURE" then
                manure = true
            else
                local rate = rates[name]
                liquid = liquid or name == "HERBICIDE" or rate ~= nil and rate.unit == "liquid"
                dry = dry or rate ~= nil and rate.unit == "dry"
            end
        end
    end
    if vehicle.spec_sowingMachine ~= nil then
        if liquid or dry then return "SEEDER" end
        return nil
    end
    if liquid then return "SPRAYER" end
    if dry then return "SPREADER" end
    if slurry then return "SLURRY" end
    if manure then return "MANURE" end
end

local function isSprayerSlot(area, index)
    return type(area) == "table" and area.index == index and area.type == WorkAreaType.SPRAYER
        and area.functionName == "processSprayerArea"
end

local function slotProcessor(vehicle, area, hooks)
    local processor = area.processingFunction
    if type(processor) ~= "function" then return nil end
    local records = hooks and hooks.workAreaRecords
    local byName = records and records[area]
    local owned = byName and byName.processSprayerArea
    if owned ~= nil then
        if owned.active == true and owned.site == hooks.SPRAYER_GATE_SITE
            and owned.wrapper == processor and type(owned.predecessor) == "function" then
            return processor, owned
        end
    elseif processor == vehicle.processSprayerArea then
        return processor
    end
end

function Config.canSwitch(vehicle, id)
    local entry = byMode[id]
    if isAvailable == nil or type(vehicle) ~= "table" or entry == nil or vehicle.spec_sprayer == nil
        or type(vehicle.configurations) ~= "table" or vehicle.configurations[entry.id] ~= 2 then return false end
    local work = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
    local config, spec = vehicle.configurations, vehicle.spec_sprayer
    local supported = spec.supportedSprayTypes
    local workCount, productCount = denseLength(work), denseLength(supported)
    local manager, hooks = g_fillTypeManager, HookManager
    if workCount == nil or productCount == nil or WorkAreaType == nil or WorkAreaType.SPRAYER == nil
        or manager == nil or type(manager.getFillTypeByIndex) ~= "function" then return false end
    local products = {}
    for index = 1, productCount do products[index] = supported[index] end
    local slot, slotIndex, processor, owned
    for index, area in ipairs(work) do
        if isSprayerSlot(area, index) then
            processor, owned = slotProcessor(vehicle, area, hooks)
            if processor ~= nil then
                slot, slotIndex = area, index
                break
            end
        end
    end
    if slot == nil then return false end
    local lookup, sprayerType = manager.getFillTypeByIndex, WorkAreaType.SPRAYER
    local function stillFitted()
        if vehicle.spec_sprayer ~= spec or g_fillTypeManager ~= manager or manager.getFillTypeByIndex ~= lookup
            or HookManager ~= hooks or spec.supportedSprayTypes ~= supported or denseLength(supported) ~= productCount
            or vehicle.configurations ~= config or config[entry.id] ~= 2
            or vehicle.spec_workArea == nil or vehicle.spec_workArea.workAreas ~= work or denseLength(work) ~= workCount
            or work[slotIndex] ~= slot or WorkAreaType == nil or WorkAreaType.SPRAYER ~= sprayerType
            or not isSprayerSlot(slot, slotIndex) then return false end
        for index, product in ipairs(products) do
            if supported[index] ~= product then return false end
        end
        local current, currentRecord = slotProcessor(vehicle, slot, hooks)
        return current == processor and currentRecord == owned
    end
    local ok, class = pcall(liveClass, vehicle, products, manager)
    if not ok or not available(entry, class, vehicle) or not stillFitted() then return false end
    -- The server can recheck the equipment after its remaining engine reads
    -- without re-entering the capability or fill-type providers.
    return true, stillFitted
end

function Config.isEngaged(vehicle, id, manager)
    return manager ~= nil and Config.canSwitch(vehicle, id)
        and not manager:isSensorEnabled(vehicle.id, id)
end

function Config.label(id)
    local entry = byMode[id]
    return entry and entry.label
end

local function makeItem(entry, index)
    local item = VehicleConfigurationItem.new(entry.id)
    local fitted = index == 2
    item.name = g_i18n:getText(fitted and "configuration_valueYes" or "configuration_valueNo")
    item.index, item.saveId, item.isYesNoOption = index, tostring(index), true
    item.price, item.isDefault = fitted and entry.price or 0, not fitted
    return item
end

function Config.install(routeAvailable)
    if isAvailable ~= nil then return routeAvailable == isAvailable end
    local util, manager = ConfigurationUtil, g_vehicleConfigurationManager
    if type(routeAvailable) ~= "function" or type(util) ~= "table"
        or type(util.getConfigurationsFromXML) ~= "function" or type(util.getDefaultConfigIdFromItems) ~= "function"
        or type(manager) ~= "table" or type(manager.addConfigurationType) ~= "function"
        or type(VehicleConfigurationItem) ~= "table" or type(VehicleConfigurationItem.new) ~= "function"
        or g_i18n == nil then return false end
    for _, entry in ipairs(options) do
        if entry.price ~= nil then
            manager:addConfigurationType(entry.id, g_i18n:getText(entry.label), entry.id, VehicleConfigurationItem)
        end
    end
    local predecessor = util.getConfigurationsFromXML
    util.getConfigurationsFromXML = function(current, xml, key, ...)
        local configured, defaults = predecessor(current, xml, key, ...)
        if current ~= manager or (configured ~= nil or defaults ~= nil)
            and (type(configured) ~= "table" or type(defaults) ~= "table") then
            return configured, defaults
        end
        local ok, class = pcall(Config.classify, xml, key)
        if not ok or class == nil then return configured, defaults end
        for _, entry in ipairs(options) do
            if entry.price ~= nil and (configured == nil or configured[entry.id] == nil)
                and available(entry, class) then
                local items = { makeItem(entry, 1), makeItem(entry, 2) }
                configured, defaults = configured or {}, defaults or {}
                configured[entry.id] = items
                defaults[entry.id] = util.getDefaultConfigIdFromItems(items)
            end
        end
        return configured, defaults
    end
    isAvailable = routeAvailable
    return true
end
end
