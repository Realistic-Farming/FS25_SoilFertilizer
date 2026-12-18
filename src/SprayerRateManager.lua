-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Sprayer Rate Manager
-- =========================================================
-- Tracks per-vehicle application rate multiplier.
-- Rate persists for the lifetime of the vehicle object and is
-- cleared only on mod unload. Players who hop out and back in
-- keep their last-set rate between sessions.
-- =========================================================

---@class SprayerRateManager
SprayerRateManager = SprayerRateManager or {}
SprayerRateManager.__index = SprayerRateManager

function SprayerRateManager.new()
    local self = setmetatable({}, SprayerRateManager)
    -- vehicleId (number) → rateIndex (1..#STEPS)
    self.vehicleRates = {}
    -- vehicleId (number) → autoMode (boolean)
    self.vehicleAutoModes = {}
    -- Manual selections are retained while automatic calculation owns the live rate.
    self.vehicleManualRates = {}
    return self
end

--- Returns the current rate index for a vehicle (defaults to DEFAULT_INDEX).
---@param vehicleId number
---@return number index
function SprayerRateManager:getIndex(vehicleId)
    return self.vehicleRates[vehicleId] or SoilConstants.SPRAYER_RATE.DEFAULT_INDEX
end

--- Returns the rate multiplier (e.g. 1.0, 1.5) for a vehicle.
---@param vehicleId number
---@return number multiplier
function SprayerRateManager:getMultiplier(vehicleId)
    local idx = self:getIndex(vehicleId)
    return SoilConstants.SPRAYER_RATE.STEPS[idx] or 1.0
end

--- Returns whether Auto-Mode is enabled for a vehicle.
---@param vehicleId number
---@return boolean enabled
function SprayerRateManager:getAutoMode(vehicleId)
    return self.vehicleAutoModes[vehicleId] == true
end

--- Sets the Auto-Mode state for a vehicle.
---@param vehicleId number
---@param enabled boolean
function SprayerRateManager:setAutoMode(vehicleId, enabled)
    local wasAuto = self:getAutoMode(vehicleId)
    local isAuto = enabled == true
    if isAuto and not wasAuto then
        self.vehicleManualRates[vehicleId] = self:getIndex(vehicleId)
    elseif wasAuto and not isAuto then
        local manual = self.vehicleManualRates[vehicleId]
        if manual ~= nil then self:setIndex(vehicleId, manual) end
        self.vehicleManualRates[vehicleId] = nil
    end
    self.vehicleAutoModes[vehicleId] = isAuto
end

--- Toggles Auto-Mode for a vehicle and returns the new state.
---@param vehicleId number
---@return boolean newState
function SprayerRateManager:toggleAutoMode(vehicleId)
    local newState = not self:getAutoMode(vehicleId)
    self:setAutoMode(vehicleId, newState)
    return newState
end

--- Explicitly sets the rate index for a vehicle.
---@param vehicleId number
---@param index number 1-based index into SPRAYER_RATE.STEPS
function SprayerRateManager:setIndex(vehicleId, index)
    local steps = SoilConstants.SPRAYER_RATE.STEPS
    if index >= 1 and index <= #steps then
        self.vehicleRates[vehicleId] = index
    end
end

--- An explicit player selection also becomes the rate restored after AUTO.
function SprayerRateManager:setManualIndex(vehicleId, index)
    local steps = SoilConstants.SPRAYER_RATE.STEPS
    if index < 1 or index > #steps then return end
    self:setIndex(vehicleId, index)
    if self:getAutoMode(vehicleId) then self.vehicleManualRates[vehicleId] = index end
end

--- Cycle rate up by one step. Returns the new index.
---@param vehicleId number
---@param buildRateOk boolean|nil true lets a P/K/lime product climb into the appended >2.0x build steps; nil/false stops at the upstream 2.0x ceiling
---@return number newIndex
function SprayerRateManager:cycleUp(vehicleId, buildRateOk)
    local steps = SoilConstants.SPRAYER_RATE.STEPS
    local ceiling = #steps
    if not buildRateOk then
        ceiling = math.min(ceiling, SoilConstants.SPRAYER_RATE.BUILD_FIRST_INDEX - 1)
    end
    local newIdx = math.min(self:getIndex(vehicleId) + 1, ceiling)
    -- never lower a rate already above the ceiling (e.g. product swapped while at 4x)
    newIdx = math.max(newIdx, math.min(self:getIndex(vehicleId), #steps))
    self:setManualIndex(vehicleId, newIdx)
    return newIdx
end

--- Cycle rate down by one step. Returns the new index.
---@param vehicleId number
---@return number newIndex
function SprayerRateManager:cycleDown(vehicleId)
    local newIdx = math.max(self:getIndex(vehicleId) - 1, 1)
    self:setManualIndex(vehicleId, newIdx)
    return newIdx
end

--- Called on mod unload to release all state.
function SprayerRateManager:delete()
    self.vehicleRates = {}
    self.vehicleAutoModes = {}
    self.vehicleManualRates = {}
end
