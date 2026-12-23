-- Server transaction for a mixer with inputs 1/2 and output 3.
do
SoilBlendMixer = {}
local M = SoilBlendMixer
local byVehicle = setmetatable({}, { __mode = "k" })
local states = setmetatable({}, { __mode = "k" })
local VOLUME_EPSILON = 1e-9
local FILL_UNIT_ZERO_LIMIT = 0.00001
local COMPONENT_MASS_GATE = 0.001
local INTERACTION_DISTANCE = 3
local LEDGER_TOLERANCE = 1e-4
local FLOAT32_MAX = 3.4028234663852886e38
local FLOAT32_RELATIVE = 2 ^ -23
local RECOVERY_ORDER = { 3, 1, 2 }

local function finite(value)
    return type(value) == "number" and value > -math.huge and value < math.huge
end

local function exactlyThree(units)
    for index in pairs(units) do
        if index ~= 1 and index ~= 2 and index ~= 3 then return false end
    end
    return type(units[1]) == "table" and type(units[2]) == "table" and type(units[3]) == "table"
        and units[1] ~= units[2] and units[1] ~= units[3] and units[2] ~= units[3]
end

function M.bind(vehicle)
    local mission = g_currentMission
    local spec = type(vehicle) == "table" and vehicle.spec_fillUnit
    if g_server == nil or mission == nil or type(vehicle) ~= "table" or vehicle.isServer ~= true
        or type(spec) ~= "table" or spec.removeVehicleIfEmpty == true
        or type(spec.fillUnits) ~= "table" then return nil end
    local units = spec.fillUnits
    if not exactlyThree(units) then return nil end
    local existing = byVehicle[vehicle]
    if existing then return existing end
    local token = {}
    byVehicle[vehicle] = token
    states[token] = { vehicle = vehicle, mission = mission, server = g_server,
        spec = spec, units = units, slots = { units[1], units[2], units[3] } }
    return token
end

function M.unbind(token)
    local row = states[token]
    if row == nil or row.busy then return false end
    if byVehicle[row.vehicle] == token then byVehicle[row.vehicle] = nil end
    states[token] = nil
    return true
end

local function current(row)
    local vehicle = row.vehicle
    return g_currentMission == row.mission and g_server == row.server and vehicle.isServer
        and vehicle.isDeleted ~= true and vehicle.spec_fillUnit == row.spec
        and row.spec.removeVehicleIfEmpty ~= true and row.spec.fillUnits == row.units
        and row.units[1] == row.slots[1] and row.units[2] == row.slots[2]
        and row.units[3] == row.slots[3] and exactlyThree(row.units)
end

local function authorizeVehicle(mission, vehicle, connection)
    if g_currentMission ~= mission or g_server == nil or vehicle.isServer ~= true
        or vehicle.isDeleted == true then return nil end
    local player
    if connection == nil then player = g_localPlayer
    else player = mission.playerSystem:getPlayerByConnection(connection) end
    local farm = player and player.farmId
    if not finite(farm) or farm < 1 or farm % 1 ~= 0
        or type(player.getIsInVehicle) ~= "function" or player:getIsInVehicle() ~= false
        or FarmManager and farm == FarmManager.SPECTATOR_FARM_ID
        or farm ~= vehicle:getOwnerFarmId()
        or mission.vehicleSystem:getVehicleByUniqueId(vehicle:getUniqueId()) ~= vehicle
        or mission.accessHandler:canFarmAccess(farm, vehicle, true) ~= true
        or vehicle:getIsFillAllowedFromFarm(farm) ~= true then return nil end
    local px, py, pz = getWorldTranslation(player.rootNode)
    local x, y, z = getWorldTranslation(vehicle.rootNode)
    if not finite(px) or not finite(py) or not finite(pz)
        or not finite(x) or not finite(y) or not finite(z)
        or (px - x)^2 + (py - y)^2 + (pz - z)^2 > INTERACTION_DISTANCE^2
        or g_currentMission ~= mission or g_server == nil
        or vehicle.isServer ~= true or vehicle.isDeleted == true
        or mission.vehicleSystem:getVehicleByUniqueId(vehicle:getUniqueId()) ~= vehicle
        or vehicle:getOwnerFarmId() ~= farm then return nil end
    return player, farm
end

local function authorize(row, connection)
    if not current(row) then return nil end
    local player, farm = authorizeVehicle(row.mission, row.vehicle, connection)
    if player ~= nil and current(row) then return player, farm end
end

local function contents(row)
    if not current(row) then return nil end
    local vehicle, result = row.vehicle, {}
    for index = 1, 3 do
        local level = vehicle:getFillUnitFillLevel(index)
        local fill = vehicle:getFillUnitFillType(index)
        if not finite(level) or level < 0 or not finite(fill) or fill < 0 or fill % 1 ~= 0 then
            return nil
        end
        result[index] = { level = level, fill = fill }
    end
    if current(row) then return result end
end

local function sameContents(expected, live)
    if live == nil then return false end
    for index = 1, 3 do
        if expected[index].level ~= live[index].level or expected[index].fill ~= live[index].fill then
            return false
        end
    end
    return true
end

local function resolveBlend(manager, a, b)
    local left, right = manager:getFillTypeByIndex(a), manager:getFillTypeByIndex(b)
    if type(left) ~= "table" or type(right) ~= "table" or left.index ~= a or right.index ~= b
        or type(left.name) ~= "string" or type(right.name) ~= "string"
        or left.name == right.name then return nil end
    local nameA, nameB = left.name, right.name
    if nameB < nameA then nameA, nameB = nameB, nameA end
    local name = SoilBlends.PREFIX .. nameA .. "_" .. nameB
    local pair = SoilBlends.getPartners(name)
    if pair == nil or pair[1] ~= nameA or pair[2] ~= nameB then return nil end
    local output = manager:getFillTypeByName(name)
    if type(output) ~= "table" or output.name ~= name or not finite(output.index)
        or output.index < 1 or output.index % 1 ~= 0 or output.index == a
        or output.index == b or manager:getFillTypeByIndex(output.index) ~= output then return nil end
    return output
end

-- FillUnit returns zero free capacity at the mass limit before any debit.
-- Use the configured volume and the mass change of the complete transaction.
-- All three compartments in this mixer contribute mass to its one component.
local function projectedPart(row, manager, inputA, inputB, part, density)
    local vehicle = row.vehicle
    local components = vehicle.components
    if type(components) ~= "table" or #components ~= 1 or type(components[1]) ~= "table"
        or not finite(vehicle.maxComponentMass) or vehicle.maxComponentMass <= 0
        or not finite(density) or density <= 0 then return nil end
    local component = components[1]
    for _, unit in ipairs(row.slots) do
        if unit.updateMass ~= true or unit.fillMassNode ~= component.node then return nil end
    end
    local a, b = manager:getFillTypeByIndex(inputA.fill), manager:getFillTypeByIndex(inputB.fill)
    local densityA, densityB = a and a.massPerLiter, b and b.massPerLiter
    if not finite(densityA) or densityA <= 0 or not finite(densityB) or densityB <= 0 then return nil end
    vehicle:updateMass()
    local bare = component.defaultMass
    local loaded = vehicle:getAdditionalComponentMass(component)
    local precalculated = vehicle.precalculatedMass
    local nativeAvailable = vehicle:getAvailableComponentMass()
    if not finite(bare) or not finite(loaded) or not finite(precalculated) or not finite(nativeAvailable)
        or bare < 0 or loaded < 0 or nativeAvailable < 0 then return nil end
    local unclampedHeadroom = vehicle.maxComponentMass - precalculated - bare - loaded
    if unclampedHeadroom < -VOLUME_EPSILON then return nil end
    local headroom = math.min(math.max(0, unclampedHeadroom), nativeAvailable)
    local freedPerPart = densityA + densityB
    local netPerPart = 2 * density - freedPerPart
    if netPerPart > 0 then part = math.min(part, headroom / netPerPart) end
    if headroom + part * freedPerPart <= COMPONENT_MASS_GATE then return nil end
    return part
end

local function execute(row, connection)
    local player, farm = authorize(row, connection)
    if player == nil then return nil, "MIXER_ACCESS" end
    local before = contents(row)
    if before == nil or before[1].level <= 0 or before[2].level <= 0 then
        return nil, "MIXER_INPUTS"
    end
    local vehicle, manager = row.vehicle, g_fillTypeManager
    local trigger = row.spec.fillTrigger
    if trigger ~= nil and trigger.isFilling then return nil, "MIXER_FILL_ACTIVE" end
    local inputA, inputB, output = before[1], before[2], before[3]
    local blend = resolveBlend(manager, inputA.fill, inputB.fill)
    if blend == nil then return nil, "MIXER_RECIPE" end
    local blendIndex, blendName, blendDensity = blend.index, blend.name, blend.massPerLiter
    if output.fill ~= FillType.UNKNOWN and output.fill ~= blendIndex
        or output.level > 0 and output.fill ~= blendIndex
        or not vehicle:getFillUnitAllowsFillType(3, blendIndex) then
        return nil, "MIXER_OUTPUT_RESIDUE"
    end
    local tool = ToolType.UNDEFINED
    if not vehicle:getFillUnitSupportsToolTypeAndFillType(1, tool, inputA.fill)
        or not vehicle:getFillUnitSupportsToolTypeAndFillType(2, tool, inputB.fill)
        or not vehicle:getFillUnitSupportsToolTypeAndFillType(3, tool, blendIndex) then
        return nil, "MIXER_FILL_UNSUPPORTED"
    end
    local capacity = vehicle:getFillUnitCapacity(3)
    local free = finite(capacity) and capacity - output.level or nil
    if not finite(free) or free <= 0 then return nil, "MIXER_OUTPUT_CAPACITY" end
    local weightLimit = row.mission.missionInfo.trailerFillLimit and row.slots[3].ignoreFillLimit ~= true
    local part = math.min(inputA.level, inputB.level, free / 2)
    if weightLimit then
        part = projectedPart(row, manager, inputA, inputB, part, blendDensity)
        if part == nil then return nil, "MIXER_MASS_LIMIT" end
    end
    if part < FILL_UNIT_ZERO_LIMIT then return nil, "MIXER_NO_CAPACITY" end
    for _, input in ipairs({ inputA, inputB }) do
        local left = input.level - part
        if left > 0 and left < FILL_UNIT_ZERO_LIMIT then return nil, "MIXER_INPUT_PRECISION" end
    end
    local function mayApply(expected)
        local livePlayer, liveFarm = authorize(row, connection)
        if livePlayer ~= player or liveFarm ~= farm or manager ~= g_fillTypeManager
            or row.spec.fillTrigger ~= trigger
            or trigger ~= nil and trigger.isFilling then return false end
        local registered = resolveBlend(manager, inputA.fill, inputB.fill)
        return registered == blend and registered.index == blendIndex
            and registered.name == blendName and registered.massPerLiter == blendDensity
            and sameContents(expected, contents(row))
    end
    local function transfer(snapshot, index, delta, fill)
        if not mayApply(snapshot) then return nil, "MIXER_STOCK_CHANGED" end
        row.held, row.before = true, before
        local applied = vehicle:addFillUnitFillLevel(farm, index, delta, fill, tool, nil)
        local after = contents(row)
        if after == nil or not finite(applied) then return nil, "MIXER_STOCK_UNVERIFIED" end
        local actual = after[index].level - snapshot[index].level
        local expectedType = after[index].level == 0 and FillType.UNKNOWN or fill
        if after[index].fill ~= expectedType or math.abs(applied - actual) > VOLUME_EPSILON
            or math.abs(actual - delta) > VOLUME_EPSILON then
            return nil, "MIXER_PARTIAL_TRANSFER"
        end
        for other = 1, 3 do
            if other ~= index and (after[other].level ~= snapshot[other].level
                or after[other].fill ~= snapshot[other].fill) then return nil, "MIXER_STOCK_CHANGED" end
        end
        return after, actual
    end
    local afterA, actualA = transfer(before, 1, -part, inputA.fill)
    if afterA == nil then return nil, actualA end
    local afterB, actualB = transfer(afterA, 2, -part, inputB.fill)
    if afterB == nil then return nil, actualB end
    if actualA >= 0 or actualB >= 0 or math.abs(actualA - actualB) > VOLUME_EPSILON then
        return nil, "MIXER_UNEQUAL_INPUTS"
    end
    local combined = -actualA - actualB
    if weightLimit then vehicle:updateMass() end
    local freeNow = vehicle:getFillUnitFreeCapacity(3, blendIndex, farm)
    local massNow = weightLimit and vehicle:getAvailableComponentMass() or math.huge
    if not finite(freeNow) or freeNow + VOLUME_EPSILON < combined
        or weightLimit and (not finite(massNow) or massNow + VOLUME_EPSILON < combined * blendDensity) then
        return nil, "MIXER_OUTPUT_BLOCKED_AFTER_INPUTS"
    end
    local final, actualOutput = transfer(afterB, 3, combined, blendIndex)
    if final == nil then return nil, actualOutput end
    if actualOutput <= 0 or not mayApply(final) then return nil, "MIXER_STOCK_UNVERIFIED" end
    row.held, row.before = nil, nil
    return { fillType = blendIndex, name = blendName, litres = actualOutput }
end

function M.mix(token, connection)
    local row = states[token]
    if row == nil then return nil, "MIXER_UNAVAILABLE" end
    if row.busy then return nil, "BUSY" end
    if row.held then return nil, "MIXER_HELD" end
    row.busy = true
    local called, result, reason = pcall(execute, row, connection)
    if not called then result, reason = nil, "MIXER_CALLBACK_FAILED" end
    if row.held then
        local readable, after = pcall(contents, row)
        row.failure, row.after = reason, readable and after or nil
    end
    row.busy = nil
    return result, reason
end

local function copyStock(stock)
    if type(stock) ~= "table" then return nil end
    local clone = {}
    for index = 1, 3 do
        local slot = stock[index]
        if type(slot) ~= "table" or not finite(slot.level) or slot.level < 0
            or not finite(slot.fill) or slot.fill < 0 or slot.fill % 1 ~= 0 then return nil end
        clone[index] = { level = slot.level, fill = slot.fill }
    end
    return clone
end

-- Litres the outlet has recovered from each compartment, in the compartment's
-- own product. surplus is the unexplained difference between what a recipient
-- gained and what the mixer lost, so it is signed.
local function newLedger()
    local ledger = {}
    for index = 1, 3 do
        ledger[index] = { litres = 0, fill = FillType.UNKNOWN, surplus = 0, uncertain = false, unverified = false,
            credited = 0, debitUnknown = false, creditUnknown = false }
    end
    return ledger
end

-- Nothing in an untrusted record was measured, so neither side of any slot is known.
local function unverifiedLedger()
    local ledger = newLedger()
    for _, entry in ipairs(ledger) do
        entry.uncertain, entry.unverified = true, true
        entry.debitUnknown, entry.creditUnknown = true, true
    end
    return ledger
end

local function carried(value)
    return finite(value) and value <= FLOAT32_MAX and value >= -FLOAT32_MAX
end

-- The three side fields travel together. An entry with none of them was written before
-- the sides were kept apart: a readable, verified one rebuilds its credit as litres +
-- surplus, but only when that sum is a credit a float carries and is not below zero beyond
-- float noise; otherwise the credit is unknown (fourth value true) and the debit stands.
-- An old unverified one discarded its single reading, so neither side is known. Some but
-- not all of the fields is a malformed tuple (nil here). A new unverified entry that
-- claims both sides were measured contradicts itself, so neither is.
local function decodeSides(entry)
    local credited, debitUnknown, creditUnknown = entry.credited, entry.debitUnknown, entry.creditUnknown
    local given = (credited ~= nil and 1 or 0) + (debitUnknown ~= nil and 1 or 0)
        + (creditUnknown ~= nil and 1 or 0)
    if given == 0 then
        if entry.unverified then return 0, true, true end
        local rebuilt = entry.litres + entry.surplus
        local noise = LEDGER_TOLERANCE + FLOAT32_RELATIVE * (entry.litres + math.abs(entry.surplus))
        if not (carried(entry.litres) and carried(entry.surplus) and carried(rebuilt))
            or rebuilt < -noise then return 0, false, true, true end
        return math.max(rebuilt, 0), false, false
    end
    if given < 3 or not finite(credited) or credited < 0
        or type(debitUnknown) ~= "boolean" or type(creditUnknown) ~= "boolean" then return nil end
    if entry.unverified and not debitUnknown and not creditUnknown then return 0, true, true end
    return credited, debitUnknown, creditUnknown
end

-- nil means no record. A record that cannot be trusted becomes an unverified one.
local function copyLedger(ledger)
    if ledger == nil then return nil end
    if type(ledger) ~= "table" then return unverifiedLedger() end
    local clone = {}
    for index = 1, 3 do
        local entry = ledger[index]
        if type(entry) ~= "table" or not finite(entry.litres) or entry.litres < 0
            or not finite(entry.fill) or entry.fill < 0 or entry.fill % 1 ~= 0
            or not finite(entry.surplus) or type(entry.uncertain) ~= "boolean"
            or type(entry.unverified) ~= "boolean" then return unverifiedLedger() end
        local credited, debitUnknown, creditUnknown, unsupported = decodeSides(entry)
        if credited == nil then return unverifiedLedger() end
        clone[index] = { litres = entry.litres, fill = entry.fill, surplus = entry.surplus,
            uncertain = entry.uncertain, unverified = entry.unverified,
            credited = credited, debitUnknown = debitUnknown, creditUnknown = creditUnknown }
        if unsupported then clone[index].surplus, clone[index].uncertain, clone[index].unverified = 0, true, true end
    end
    return clone
end

-- The savegame stores these as float32: a quantity a float cannot carry is saved as an unknown 0.
function M.encodeLedgerEntry(entry)
    local row = { litres = entry.litres, surplus = entry.surplus, credited = entry.credited or 0,
        uncertain = entry.uncertain, unverified = entry.unverified,
        debitUnknown = entry.debitUnknown == true, creditUnknown = entry.creditUnknown == true }
    if not carried(row.litres) then row.litres, row.debitUnknown, row.uncertain = 0, true, true end
    if not carried(row.credited) then row.credited, row.creditUnknown, row.uncertain = 0, true, true end
    if not carried(row.surplus) then row.surplus, row.uncertain = 0, true end
    return row
end

local function copyFault(fault)
    if fault == nil then return nil end
    if type(fault) == "string" and fault:match("^MIXER_[A-Z_]+$") then return fault end
    return "MIXER_STOCK_UNVERIFIED"
end

function M.normalizeRecord(ledger, fault)
    return copyLedger(ledger), copyFault(fault)
end

local function clearHold(row)
    row.held, row.failure, row.before, row.after = nil, nil, nil, nil
    row.ledger, row.fault, row.pending = nil, nil, nil
end

function M.restoreHold(token, reason, before, after, ledger, fault)
    local row = states[token]
    if row == nil or not current(row) or row.busy or row.held then return false end
    row.held = true
    row.failure = type(reason) == "string" and reason:match("^MIXER_[A-Z_]+$")
        and reason or "MIXER_UNRESOLVED"
    row.before, row.after = copyStock(before), copyStock(after)
    row.ledger, row.fault = copyLedger(ledger), copyFault(fault)
    return true
end

function M.status(token)
    local row = states[token]
    if row == nil then return nil end
    return { held = row.held == true, reason = row.failure,
        before = copyStock(row.before), after = copyStock(row.after),
        ledger = copyLedger(row.ledger), fault = row.fault }
end

function M.outletState(token)
    local row = states[token]
    if row == nil then return false, false, false end
    return row.held == true, row.fault ~= nil, row.busy == true
end

-- The compartment a held mixer offers next: the output, then A, then B. This
-- reads the replicated stock only, so a client replica answers like the server.
function M.servedUnit(vehicle)
    if type(vehicle) ~= "table" then return nil end
    local ok, unit = pcall(function()
        for _, index in ipairs(RECOVERY_ORDER) do
            local level = vehicle:getFillUnitFillLevel(index)
            if not finite(level) then return nil end
            if level > 0 then return index end
        end
    end)
    if ok then return unit end
end

function M.inspect(token, connection)
    local row = states[token]
    if row == nil then return nil, "MIXER_UNAVAILABLE" end
    if row.busy then return nil, "BUSY" end
    row.busy = true
    local function read()
        local player = authorize(row, connection)
        if player == nil then return nil, "MIXER_ACCESS" end
        if not row.held then return nil, "MIXER_NO_HOLD" end
        local snapshot = M.status(token)
        local readable, live = pcall(contents, row)
        if readable then snapshot.live = live end
        if authorize(row, connection) ~= player then return nil, "MIXER_ACCESS" end
        if row.fault ~= nil then
            if snapshot.live ~= nil then
                row.fault, snapshot.faultAcknowledged = nil, true
            else
                snapshot.faultStanding = true
            end
        end
        return snapshot
    end
    local ok, snapshot, why = pcall(read)
    row.busy = nil
    if not ok then return nil, "MIXER_ACCESS" end
    return snapshot, why
end

-- A saved incident can be inspected even if the original compartment carrier
-- could not bind. This entry has no access to a fill mutation or hold clear.
function M.canInspectVehicle(vehicle, connection)
    if type(vehicle) ~= "table" or g_currentMission == nil then return false end
    local ok, player = pcall(authorizeVehicle, g_currentMission, vehicle, connection)
    return ok and player ~= nil
end

-- Reconciliation never creates product or repeats an incomplete mix. The
-- player restores the original stock through ordinary native transfers first.
function M.verifyRepair(token, connection)
    local row = states[token]
    if row == nil then return nil, "MIXER_UNAVAILABLE" end
    if row.busy then return nil, "BUSY" end
    if not row.held then return nil, "MIXER_NO_HOLD" end
    row.busy = true
    local function verify()
        local player, farm = authorize(row, connection)
        if player == nil then return nil, "MIXER_ACCESS" end
        if row.before == nil or row.fault ~= nil then return nil, "MIXER_STOCK_UNVERIFIED" end
        local trigger = row.spec.fillTrigger
        if trigger ~= nil and trigger.isFilling then return nil, "MIXER_FILL_ACTIVE" end
        local observed = contents(row)
        local finalPlayer, finalFarm = authorize(row, connection)
        if finalPlayer ~= player or finalFarm ~= farm then return nil, "MIXER_ACCESS" end
        if not sameContents(row.before, observed) or not sameContents(row.before, contents(row)) then
            return nil, "MIXER_STOCK_CHANGED"
        end
        if row.spec.fillTrigger ~= trigger or trigger ~= nil and trigger.isFilling then
            return nil, "MIXER_FILL_ACTIVE"
        end
        return true
    end
    local ok, matched, why = pcall(verify)
    if ok and matched == true then clearHold(row) end
    row.busy = nil
    if not ok then return nil, "MIXER_STOCK_UNVERIFIED" end
    return matched, why
end

-- Outlet recovery. Only a recipient owned and driven by the mixer's own farm
-- is served, and every refusal here happens before anything is written.
local function sameFarmRecipient(row, recipient)
    local vehicle, mission = row.vehicle, row.mission
    if type(recipient) ~= "table" or recipient == vehicle or recipient.isServer ~= true
        or recipient.isDeleted == true or type(recipient.getUniqueId) ~= "function" then return nil end
    local farm = vehicle:getOwnerFarmId()
    if not finite(farm) or farm < 1 or farm % 1 ~= 0
        or FarmManager and farm == FarmManager.SPECTATOR_FARM_ID
        or recipient:getOwnerFarmId() ~= farm or recipient:getActiveFarm() ~= farm
        or mission.vehicleSystem:getVehicleByUniqueId(recipient:getUniqueId()) ~= recipient
        or mission.accessHandler:canFarmAccess(farm, recipient, true) ~= true then return nil end
    return farm
end

local function recipientStock(recipient)
    local spec = recipient.spec_fillUnit
    local units = type(spec) == "table" and spec.fillUnits
    if type(units) ~= "table" or #units < 1 then return nil end
    local result = {}
    for index = 1, #units do
        local level = recipient:getFillUnitFillLevel(index)
        local fill = recipient:getFillUnitFillType(index)
        if not finite(level) or level < 0 or not finite(fill) or fill < 0 or fill % 1 ~= 0 then
            return nil
        end
        result[index] = { level = level, fill = fill }
    end
    return result
end

-- What the recipient gained of the served product, and whether that is the
-- only change: one compartment that took the product onto its own or onto
-- nothing. Any other change is a swap or an erase.
local function measureRecipient(served, beforeStock, afterStock)
    if #afterStock ~= #beforeStock then return 0, false, true end
    local credit, clean, changes = 0, true, 0
    for index = 1, #beforeStock do
        local was, now = beforeStock[index], afterStock[index]
        if now.level ~= was.level or now.fill ~= was.fill then
            changes = changes + 1
            local base = was.fill == served and was.level or 0
            if now.fill == served and now.level > base then credit = credit + (now.level - base) end
            if not (now.fill == served and now.level > was.level and (was.fill == served or was.level == 0)) then
                clean = false
            end
        end
    end
    if changes > 1 then clean = false end
    return credit, clean, changes > 0
end

-- credited defaults to the proven pair (litres + surplus). A side that could not be
-- measured is flagged unknown and contributes no figure; the other side is kept.
local function note(row, unit, fill, litres, surplus, uncertain, unverified, credited, debitUnknown, creditUnknown)
    if row.ledger == nil then row.ledger = newLedger() end
    local entry = row.ledger[unit]
    if entry.fill == FillType.UNKNOWN then entry.fill = fill
    elseif entry.fill ~= fill then entry.uncertain = true end
    entry.litres = entry.litres + litres
    entry.surplus = entry.surplus + surplus
    entry.credited = entry.credited + (credited or math.max(litres + surplus, 0))
    if debitUnknown then entry.debitUnknown = true end
    if creditUnknown then entry.creditUnknown = true end
    if uncertain then entry.uncertain = true end
    if unverified then entry.unverified, entry.uncertain = true, true end
end

local function recoverInto(row, recipient, transferFn)
    if not current(row) then return 0, "MIXER_UNAVAILABLE" end
    local fine, farm = pcall(sameFarmRecipient, row, recipient)
    if not fine or farm == nil then return 0, "MIXER_RECIPIENT_ACCESS" end
    local trigger = row.spec.fillTrigger
    if trigger ~= nil and trigger.isFilling then return 0, "MIXER_FILL_ACTIVE" end
    local before = contents(row)
    if before == nil then return 0, "MIXER_STOCK_UNVERIFIED" end
    local unit
    for _, index in ipairs(RECOVERY_ORDER) do
        if before[index].level > 0 then unit = index break end
    end
    if unit == nil then return 0, "MIXER_EMPTY" end
    local served = before[unit].fill
    local readable, recipientBefore = pcall(recipientStock, recipient)
    if not readable or recipientBefore == nil or type(recipient.getFillUnitCanBeFilled) ~= "function" then
        return 0, "MIXER_RECIPIENT_STOCK"
    end
    -- The native fill silently replaces a small residue of another product.
    for index, slot in ipairs(recipientBefore) do
        local asked, accepts = pcall(recipient.getFillUnitCanBeFilled, recipient, index, served)
        if not asked then return 0, "MIXER_RECIPIENT_STOCK" end
        if accepts and slot.level > 0 and slot.fill ~= served then return 0, "MIXER_RECIPIENT_PRODUCT" end
    end

    row.pending = { unit = unit, fill = served }
    row.fault = "MIXER_STOCK_UNVERIFIED"
    local called, applied = pcall(transferFn, unit)
    local appliedValue = called and finite(applied) and applied or nil
    local readMixer, after = pcall(contents, row)
    local readRecipient, recipientAfter = pcall(recipientStock, recipient)
    if not readMixer or after == nil or not readRecipient or recipientAfter == nil then
        local debitKnown = readMixer and after ~= nil
        local creditKnown = readRecipient and recipientAfter ~= nil
        local lostLitres = debitKnown and math.max(before[unit].level - after[unit].level, 0) or 0
        local gained = creditKnown and (measureRecipient(served, recipientBefore, recipientAfter)) or 0
        note(row, unit, served, lostLitres, 0, true, true, gained, not debitKnown, not creditKnown)
        row.pending = nil
        return 0, "MIXER_STOCK_UNVERIFIED"
    end

    local debit = before[unit].level - after[unit].level
    local otherChanged = false
    for index = 1, 3 do
        if index ~= unit and (after[index].level ~= before[index].level
            or after[index].fill ~= before[index].fill) then otherChanged = true end
    end
    local servedFillKept = after[unit].fill == served
        or after[unit].level == 0 and after[unit].fill == FillType.UNKNOWN
    local credit, clean, recipientChanged = measureRecipient(served, recipientBefore, recipientAfter)

    if sameContents(before, after) and not recipientChanged then
        row.pending = nil
        if appliedValue == 0 then
            row.fault = nil
            return 0, "MIXER_NO_TRANSFER"
        end
        if appliedValue == nil then
            row.fault = "MIXER_CALLBACK_FAILED"
            return 0, row.fault
        end
        row.fault = "MIXER_PARTIAL_TRANSFER"
        note(row, unit, served, 0, 0, true, false)
        return 0, row.fault
    end

    local consistent = called and appliedValue ~= nil and clean and credit > 0
        and not otherChanged and servedFillKept
        and math.abs(appliedValue - credit) <= VOLUME_EPSILON
        and (math.abs(debit - appliedValue) <= VOLUME_EPSILON
            or after[unit].level == 0 and debit - appliedValue >= 0
                and debit - appliedValue < FILL_UNIT_ZERO_LIMIT)
    row.pending = nil
    if consistent then
        row.fault = nil
        note(row, unit, served, debit, credit - debit, false, false)
        return credit
    end
    local reason
    if not called then reason = "MIXER_CALLBACK_FAILED"
    elseif otherChanged or not servedFillKept or not clean then reason = "MIXER_STOCK_CHANGED"
    else reason = "MIXER_PARTIAL_TRANSFER" end
    row.fault = reason
    local lost = math.max(debit, 0)
    note(row, unit, served, lost, credit - lost, true, false)
    return 0, reason
end

-- transferFn(unit) performs the native fill from that compartment and returns
-- the litres credited. The measured stock decides whether it is believed.
function M.recover(token, recipient, transferFn)
    local row = states[token]
    if row == nil then return 0, "MIXER_UNAVAILABLE" end
    if row.busy then return 0, "BUSY" end
    if not row.held then return 0, "MIXER_NO_HOLD" end
    if row.fault ~= nil then return 0, row.fault end
    if type(transferFn) ~= "function" then return 0, "MIXER_UNAVAILABLE" end
    row.busy = true
    local ok, credit, reason = pcall(recoverInto, row, recipient, transferFn)
    if not ok then
        credit, reason = 0, "MIXER_STOCK_UNVERIFIED"
        local pending = row.pending
        if pending ~= nil then pcall(note, row, pending.unit, pending.fill, 0, 0, true, true, 0, true, true) end
    end
    row.pending = nil
    row.busy = nil
    return credit, reason
end

local function releaseReport(row)
    local slots, uncertain = {}, false
    for index = 1, 3 do
        local base = row.before[index]
        local entry = row.ledger and row.ledger[index]
        local debitUnknown = entry ~= nil and entry.debitUnknown == true
        local creditUnknown = entry ~= nil and entry.creditUnknown == true
        local recovered = not debitUnknown and entry and entry.litres or 0
        local difference = debitUnknown and 0 or base.level - recovered
        local flagged = entry ~= nil and (entry.uncertain or entry.unverified)
        slots[index] = { before = base.level, recovered = recovered, difference = difference,
            surplus = not (debitUnknown or creditUnknown) and entry and entry.surplus or 0,
            credited = entry and entry.credited or 0,
            debitUnknown = debitUnknown, creditUnknown = creditUnknown,
            volume = not debitUnknown and math.abs(difference) > LEDGER_TOLERANCE,
            product = base.level > 0 and recovered > 0 and entry.fill ~= base.fill,
            uncertain = flagged == true, unverified = entry ~= nil and entry.unverified == true }
        if flagged then uncertain = true end
    end
    return { released = true, slots = slots, uncertain = uncertain }
end

-- A held mixer whose compartments are all physically empty has nothing left
-- to restore. The release reports every difference and uncertainty; it never
-- recreates product or repeats the mix.
function M.reconcile(token, connection)
    local row = states[token]
    if row == nil then return nil, "MIXER_UNAVAILABLE" end
    if row.busy then return nil, "BUSY" end
    if not row.held then return nil, "MIXER_NO_HOLD" end
    row.busy = true
    local function release()
        local player, farm = authorize(row, connection)
        if player == nil then return nil, "MIXER_ACCESS" end
        if row.before == nil or row.fault ~= nil then return nil, "MIXER_STOCK_UNVERIFIED" end
        local trigger = row.spec.fillTrigger
        if trigger ~= nil and trigger.isFilling then return nil, "MIXER_FILL_ACTIVE" end
        local first = contents(row)
        local second = first ~= nil and contents(row) or nil
        if first == nil or second == nil then return nil, "MIXER_STOCK_UNVERIFIED" end
        local finalPlayer, finalFarm = authorize(row, connection)
        if finalPlayer ~= player or finalFarm ~= farm then return nil, "MIXER_ACCESS" end
        for index = 1, 3 do
            if first[index].level > 0 or second[index].level > 0 then return nil, "MIXER_STOCK_CHANGED" end
        end
        if row.spec.fillTrigger ~= trigger or trigger ~= nil and trigger.isFilling then
            return nil, "MIXER_FILL_ACTIVE"
        end
        return releaseReport(row)
    end
    local ok, report, why = pcall(release)
    if ok and report ~= nil then clearHold(row) end
    row.busy = nil
    if not ok then return nil, "MIXER_STOCK_UNVERIFIED" end
    return report, why
end
end
