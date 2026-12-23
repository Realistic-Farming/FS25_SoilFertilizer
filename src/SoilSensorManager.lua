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

-- Stable wire values. The three original modes store "on". Purchased modes
-- store "stood down", so fitting equipment engages it by default unless the
-- driver switches it off. The two groups never share a stored flag.
SoilSensorManager.MODE = {
    PEST = 1, DISEASE = 2, NUTRIENT = 3,
    SPRAY_SENSE = 4, SPREAD_SENSE = 5, SLURRY_SENSE = 6, MANURE_SENSE = 7, SEE_SPRAY = 8,
}
SoilSensorManager.MODE_FIELD = {
    "pest", "disease", "nutrient",
    "spraySense", "spreadSense", "slurrySense", "manureSense", "seeSpray",
}

--- The existing Smart Sensor section gate needs actual variable-width sections.
function SoilSensorManager.canSwitchSections(vehicle)
    local width = vehicle and vehicle.spec_sprayer and vehicle.spec_variableWorkWidth
    return type(width) == "table" and type(width.sections) == "table" and #width.sections > 0
end

do
local function isCabApplicator(vehicle)
    return type(vehicle) == "table" and type(vehicle.id) == "number" and vehicle.spec_sprayer ~= nil
        and vehicle.isDeleted ~= true and vehicle.isDeleting ~= true
end

local function engineSelection(cab)
    if type(cab.getSelectedImplement) == "function" then return cab:getSelectedImplement() end
end

local function engineAttacher(implement)
    if type(implement.getAttacherVehicle) == "function" then return implement:getAttacherVehicle() end
end

local function storedSelection(cab)
    local joints = rawget(cab, "spec_attacherJoints")
    if type(joints) == "table" then return rawget(joints, "selectedImplement") end
end

local function storedAttacher(implement)
    local attachable = rawget(implement, "spec_attachable")
    if type(attachable) == "table" then return rawget(attachable, "attacherVehicle") end
end

-- Only an unambiguous rig can omit the direct attachment selection.
local function resolveCabVehicle(cab, selection, attacher)
    if type(cab) ~= "table" or cab.isDeleted == true or cab.isDeleting == true then return nil end
    local spec = rawget(cab, "spec_attacherJoints")
    local attached = spec and rawget(spec, "attachedImplements") or {}
    local selected = selection(cab)
    local found = selected == nil and isCabApplicator(cab) and cab or nil
    for _, entry in ipairs(attached) do
        if selected == nil or entry == selected then
            local implement = rawget(entry, "object")
            if isCabApplicator(implement) and attacher(implement) == cab then
                if selected ~= nil then return implement end
                if found ~= nil then return nil end
                found = implement
            end
        end
    end
    return found
end

function SoilSensorManager.resolveCabVehicle(cab)
    return resolveCabVehicle(cab, engineSelection, engineAttacher)
end

local function isNotSeatedAsPassenger(cab, userId, passengerState)
    if passengerState == nil or cab.getPassengerSeatIndexByPlayer ~= passengerState.getSeat then return false end
    local passengerSpec = rawget(cab, "spec_enterablePassenger")
    if passengerSpec ~= passengerState.spec then return false end
    if passengerSpec == nil then return true end
    local seats = rawget(passengerSpec, "passengerSeats")
    if seats ~= passengerState.seats then return false end
    for _, seat in next, seats do
        if type(seat) ~= "table" or rawget(seat, "userId") == userId then return false end
    end
    return true
end

-- Command publication uses the player state machine, attachment slots and
-- passenger seats directly. No vehicle or seat getter runs here.
function SoilSensorManager.isCurrentCabSelection(player, cab, vehicle, userId, passengerState)
    local machine = rawget(player, "stateMachine")
    local states = machine and rawget(machine, "states")
    local driving = states and rawget(states, "driving")
    return driving ~= nil and rawget(machine, "currentState") == driving
        and rawget(driving, "currentVehicle") == cab
        and resolveCabVehicle(cab, storedSelection, storedAttacher) == vehicle
        and rawget(player, "userId") == userId and isNotSeatedAsPassenger(cab, userId, passengerState)
end

function SoilSensorManager.resolvePlayerVehicle(player, capturePassengerState)
    if player == nil or type(player.getCurrentVehicle) ~= "function" then return nil end
    if type(player.getIsInVehicle) == "function" and not player:getIsInVehicle() then return nil end
    local cab = player:getCurrentVehicle()
    if type(cab) ~= "table" then return nil end

    local getSeat = cab.getPassengerSeatIndexByPlayer
    local spec = rawget(cab, "spec_enterablePassenger")
    local seats
    if getSeat ~= nil or spec ~= nil then
        seats = type(spec) == "table" and rawget(spec, "passengerSeats")
        local userId = rawget(player, "userId")
        if type(getSeat) ~= "function" or type(seats) ~= "table" or userId == nil then return nil end
        local checked, seat = pcall(getSeat, cab, userId)
        if not checked or seat ~= nil then return nil end
    end

    local passengerState
    if capturePassengerState then
        -- An empty snapshot explicitly identifies a cab without a seat getter or spec.
        passengerState = { getSeat = getSeat, spec = spec, seats = seats }
    end
    return SoilSensorManager.resolveCabVehicle(cab), cab, passengerState
end
end

--- Set one mode directly, which is what the replicated path applies on every peer.
--- Returns the value actually stored, or nil for an unknown mode.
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
    local s = self.vehicleSensors[vehicleId]
    return field ~= nil and s ~= nil and s[field] == true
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
