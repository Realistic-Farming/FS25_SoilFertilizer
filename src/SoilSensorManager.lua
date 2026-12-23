-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Smart Sensor Manager
-- =========================================================
-- Tracks per-vehicle state for the three Smart Sensor modes:
--   pest     (insecticide section control)
--   disease  (fungicide section control)
--   nutrient (K/P fertilizer section control)
--
-- Vehicle state is keyed by vehicle.id and persists for
-- the lifetime of the vehicle object (cleared on mod unload).
-- =========================================================
-- Author: TisonK
-- =========================================================

---@class SoilSensorManager
SoilSensorManager = SoilSensorManager or {}
SoilSensorManager.__index = SoilSensorManager

-- Nutrient level (0-100) above which the nutrient sensor skips spraying.
-- Separate from the yield thresholds (#1196: each crop's own, SoilFertilitySystem.yieldThresholds).
-- 70 = "well stocked" / green zone on the SF HUD bar.
SoilSensorManager.NUTRIENT_TARGET = 70

function SoilSensorManager.new()
    local self = setmetatable({}, SoilSensorManager)
    -- System 1: Smart Sensor - vehicleId → { pest=bool, disease=bool, nutrient=bool }
    self.vehicleSensors = {}
    -- System 3: Variable Rate - vehicleId → bool
    -- (System 2, See & Spray, is a vehicle purchase config owned by SFNozzleEffects)
    self.variableRate = {}
    -- System 3: per-section rate cache - vehicleId → { [sectionRef] = multiplier }
    self.sectionRates = {}
    self.sectionRateSource = {}   -- [vehicleId] = the fill type index the stored rates are for
    self.sectionRateTime = {}     -- [vehicleId] = g_currentMission.time of the tick that stored them
    return self
end

--- Returns (creating if needed) the sensor state table for a vehicle.
---@param vehicleId number
---@return table { pest=bool, disease=bool, nutrient=bool }
function SoilSensorManager:getSensors(vehicleId)
    if not self.vehicleSensors[vehicleId] then
        self.vehicleSensors[vehicleId] = { pest = false, disease = false, nutrient = false }
    end
    return self.vehicleSensors[vehicleId]
end

---@param vehicleId number
---@return boolean
function SoilSensorManager:isPestEnabled(vehicleId)
    local s = self.vehicleSensors[vehicleId]
    return s ~= nil and s.pest == true
end

---@param vehicleId number
---@return boolean
function SoilSensorManager:isDiseaseEnabled(vehicleId)
    local s = self.vehicleSensors[vehicleId]
    return s ~= nil and s.disease == true
end

---@param vehicleId number
---@return boolean
function SoilSensorManager:isNutrientEnabled(vehicleId)
    local s = self.vehicleSensors[vehicleId]
    return s ~= nil and s.nutrient == true
end

-- The three modes as wire values, so an event can carry one in a uint8 and no peer has
-- to agree about strings. The names are the manager's own field names.
SoilSensorManager.MODE = { PEST = 1, DISEASE = 2, NUTRIENT = 3 }
SoilSensorManager.MODE_FIELD = { [1] = "pest", [2] = "disease", [3] = "nutrient" }

--- The existing Smart Sensor section gate needs actual variable-width sections.
function SoilSensorManager.canSwitchSections(vehicle)
    local width = vehicle and vehicle.spec_sprayer and vehicle.spec_variableWorkWidth
    return type(width) == "table" and type(width.sections) == "table" and #width.sections > 0
end

--- Set one mode directly, which is what the replicated path applies on every peer.
--- Returns the value actually stored, or nil when the mode is not one of the three, so
--- a malformed event cannot invent a fourth sensor.
---@param vehicleId number
---@param mode number  one of SoilSensorManager.MODE
---@param value boolean
---@return boolean|nil stored
function SoilSensorManager:setSensor(vehicleId, mode, value)
    local field = SoilSensorManager.MODE_FIELD[mode]
    if field == nil then return nil end
    local s = self:getSensors(vehicleId)
    s[field] = (value == true)
    return s[field]
end

--- Read one mode by its wire value, for the panel and the tests.
---@param vehicleId number
---@param mode number
---@return boolean
function SoilSensorManager:isSensorEnabled(vehicleId, mode)
    local field = SoilSensorManager.MODE_FIELD[mode]
    if field == nil then return false end
    local s = self:getSensors(vehicleId)
    return s[field] == true
end

--- Toggles pest sensor. Returns new state.
---@param vehicleId number
---@return boolean newState
function SoilSensorManager:togglePest(vehicleId)
    local s = self:getSensors(vehicleId)
    s.pest = not s.pest
    return s.pest
end

--- Toggles disease sensor. Returns new state.
---@param vehicleId number
---@return boolean newState
function SoilSensorManager:toggleDisease(vehicleId)
    local s = self:getSensors(vehicleId)
    s.disease = not s.disease
    return s.disease
end

--- Toggles nutrient sensor. Returns new state.
---@param vehicleId number
---@return boolean newState
function SoilSensorManager:toggleNutrient(vehicleId)
    local s = self:getSensors(vehicleId)
    s.nutrient = not s.nutrient
    return s.nutrient
end

--- Returns true if ANY sensor is enabled for the vehicle.
---@param vehicleId number
---@return boolean
function SoilSensorManager:hasAnySensorEnabled(vehicleId)
    local s = self.vehicleSensors[vehicleId]
    if not s then return false end
    return s.pest or s.disease or s.nutrient
end

-- ── System 3: Variable Rate ───────────────────────────────

function SoilSensorManager:isVariableRateEnabled(vehicleId)
    return self.variableRate[vehicleId] == true
end

function SoilSensorManager:toggleVariableRate(vehicleId)
    self.variableRate[vehicleId] = not self.variableRate[vehicleId]
    return self.variableRate[vehicleId]
end

--- Stores the computed rate for a section this tick.
function SoilSensorManager:setSectionRate(vehicleId, section, rate)
    if not self.sectionRates[vehicleId] then self.sectionRates[vehicleId] = {} end
    self.sectionRates[vehicleId][section] = rate
end

--- Returns stored rate, or 1.0 if none computed.
function SoilSensorManager:getSectionRate(vehicleId, section)
    local vr = self.sectionRates[vehicleId]
    return (vr and vr[section]) or 1.0
end

--- Clears per-section rates for a vehicle (call at start of each tick).
--- source (the fill type index) names the product whose rates are stored next. Returns the
--- cleared table when the same source stored it (nil otherwise), so a hook blends only from
--- its own earlier rates for the same product.
function SoilSensorManager:clearSectionRates(vehicleId, source)
    local prev = self.sectionRates[vehicleId]
    local prevSource = self.sectionRateSource[vehicleId]
    self.sectionRates[vehicleId] = nil
    self.sectionRateSource[vehicleId] = source
    self.sectionRateTime[vehicleId] = g_currentMission ~= nil and g_currentMission.time or nil
    if source == nil or prevSource ~= source then return nil end
    return prev
end

--- The rates stored on this tick for this product (source, the fill type index), or nil.
--- Rates left from an earlier tick (a hook returned before its clear) or from another
--- product never share a product's credit.
function SoilSensorManager:getCurrentSectionRates(vehicleId, source)
    if source == nil or self.sectionRateSource[vehicleId] ~= source then return nil end
    local now = g_currentMission ~= nil and g_currentMission.time or nil
    if now == nil or self.sectionRateTime[vehicleId] ~= now then return nil end
    return self.sectionRates[vehicleId]
end

--- The product (fill type index) the stored rates are for, or nil.
function SoilSensorManager:getSectionRateSource(vehicleId)
    return self.sectionRateSource[vehicleId]
end

-- ── Lifecycle ─────────────────────────────────────────────

--- Called on mod unload.
function SoilSensorManager:delete()
    self.vehicleSensors = {}
    self.variableRate   = {}
    self.sectionRates   = {}
    self.sectionRateSource = {}
    self.sectionRateTime = {}
end
