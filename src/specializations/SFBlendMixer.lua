-- Vehicle integration for the three-compartment fungicide mixer.
do
SFBlendMixer = {}
local M = SFBlendMixer
local name = (SoilFertilizerModName or g_currentModName or "FS25_SoilFertilizer") .. ".sfBlendMixer"
local SPEC = "spec_" .. name
local HOLD_FIELDS = { "before", "after" }
local RESULTS = {
    { "MIXER_ACCESS", "Stand beside your farm's mixer on foot." },
    { "MIXER_INPUTS", "Fill both inputs with different fungicides." },
    { "MIXER_RECIPE", "The two inputs need different supported fungicides." },
    { "MIXER_OUTPUT_RESIDUE", "Empty the other blend from the output tank first." },
    { "MIXER_OUTPUT_CAPACITY", "The output tank has no space." },
    { "MIXER_NO_CAPACITY", "There is too little input or output capacity to mix." },
    { "MIXER_MASS_LIMIT", "The trailer's weight limit prevents this mix." },
    { "MIXER_FILL_ACTIVE", "Stop loading the mixer before mixing." },
    { "MIXER_INPUT_PRECISION", "The remaining input is too small for a reliable transfer." },
    { "MIXER_FILL_UNSUPPORTED", "A compartment cannot transfer this fungicide." },
    { "MIXER_HELD", "Transfer held. Inspect the stock at the mixer before continuing." },
    { "MIXER_UNAVAILABLE", "The mixer inputs are unavailable." },
    { "MIXER_NO_HOLD", "There is no incomplete mix to inspect." },
    { "BUSY", "A mix is already in progress." },
    { "MIXER_REPAIRED", "Original stock verified. Mixer is available." },
}
local OUTPUT_UNIT = 3
local resultCodes = {}
for index, result in ipairs(RESULTS) do resultCodes[result[1]] = index end
local function readable(value)
    return value == value and value > -math.huge and value < math.huge
end
local function litres3(a, b, c, format)
    return string.format(format or "%.2f / %.2f / %.2f L", a, b, c)
end
local function slotLitres(slots, field, unknownField, format)
    local parts = {}
    for index = 1, 3 do
        local slot = slots[index]
        parts[index] = slot[unknownField] and "?" or string.format(format or "%.2f", slot[field])
    end
    return table.concat(parts, " / ") .. " L"
end
local function anyUnmeasured(slots)
    for _, slot in ipairs(slots) do
        if slot.debitUnknown or slot.creditUnknown then return true end
    end
    return false
end
local function display(result)
    local mission = g_currentMission
    if mission == nil or type(mission.showBlinkingWarning) ~= "function" then return end
    local text
    if result.kind == 1 then
        text = string.format(SoilL10n.tr("sf_blend_mixer_produced", "Mixed %.2f L of fungicide."), result.litres)
    elseif result.kind == 2 then
        local function volumes(stock)
            if stock == nil then return SoilL10n.tr("sf_blend_mixer_unknown_stock", "unverified") end
            return string.format("%.2f / %.2f / %.2f L", stock[1].level, stock[2].level, stock[3].level)
        end
        text = string.format(SoilL10n.tr("sf_blend_mixer_inspection",
            "Held. Input A / Input B / Output. Before: %s. Observed: %s."), volumes(result.before), volumes(result.after))
        if result.before ~= nil then
            local products = {}
            for index, slot in ipairs(result.before) do
                local fill = slot.level > 0 and g_fillTypeManager
                    and g_fillTypeManager:getFillTypeByIndex(slot.fill)
                if slot.level == 0 then
                    products[index] = SoilL10n.tr("sf_blend_mixer_empty_stock", "empty")
                else
                    products[index] = fill and (fill.title or fill.name)
                        or SoilL10n.tr("sf_blend_mixer_unknown_stock", "unverified")
                end
            end
            text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_original_products",
                "Original products: %s / %s / %s."), products[1], products[2], products[3])
        end
        if result.ledger ~= nil then
            local ledger, uncertain, unverified = result.ledger, false, false
            for _, entry in ipairs(ledger) do
                uncertain = uncertain or entry.uncertain
                unverified = unverified or entry.unverified
            end
            text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_recovered",
                "Recovered through the outlet: %s."), slotLitres(ledger, "litres", "debitUnknown"))
            text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_received",
                "Received by the recipients: %s."), slotLitres(ledger, "credited", "creditUnknown"))
            if anyUnmeasured(ledger) then
                text = text .. " " .. SoilL10n.tr("sf_blend_mixer_unmeasured",
                    "A quantity shown as ? could not be measured.")
            end
            if uncertain then
                text = text .. " " .. SoilL10n.tr("sf_blend_mixer_recovered_uncertain",
                    "Some recovered quantities are uncertain.")
            end
            if unverified then
                text = text .. " " .. SoilL10n.tr("sf_blend_mixer_recovered_unverified",
                    "Some recovered quantities could not be read back.")
            end
        end
        if result.delta ~= nil then
            local needed, mismatch, belowDisplay = {}, {}, {}
            local names = { "A", "B", "Output" }
            for index, slot in ipairs(result.delta) do
                needed[index] = slot.litres
                if slot.product then mismatch[#mismatch + 1] = names[index] end
                if slot.volume and math.abs(slot.litres) < 0.0000005 then
                    belowDisplay[#belowDisplay + 1] = names[index]
                end
            end
            text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_live_repair_delta",
                "Stock to restore now (A / B / Output): %+.6f / %+.6f / %+.6f L."), needed[1], needed[2], needed[3])
            if #mismatch > 0 then
                text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_wrong_live_product",
                    "Product differs in: %s."), table.concat(mismatch, ", "))
            end
            if #belowDisplay > 0 then
                text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_tiny_live_delta",
                    "A smaller stock difference is present in %s."), table.concat(belowDisplay, ", "))
            end
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_repair_instruction",
                "Restore the original products and quantities, then check the mixer again.")
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_outlet_instruction",
                "Or draw the remaining stock out through the output outlet, then check again.")
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_outlet_reenter",
                "Move the receiving vehicle out of the outlet and back in between products, and use a compatible empty compartment.")
        elseif result.before ~= nil then
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_live_repair_unavailable",
                "Current stock could not be read. The mixer stays held.")
        else
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_original_repair_unavailable",
                "Original stock could not be verified. The mixer stays held.")
        end
        if result.faultAcknowledged then
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_fault_acknowledged",
                "The outlet fault was acknowledged and recovery can continue.")
        elseif result.faultStanding then
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_fault_standing",
                "The outlet is stopped until the stock can be read.")
        end
    elseif result.kind == 4 then
        local slots, before, shown, mismatch, belowDisplay = result.slots, {}, {}, {}, {}
        local names = { "A", "B", "Output" }
        for index, slot in ipairs(slots) do
            before[index] = slot.before
            shown[index] = { difference = math.abs(slot.difference) < 0.005 and 0 or slot.difference,
                debitUnknown = slot.debitUnknown }
            if slot.product then mismatch[#mismatch + 1] = names[index] end
            if slot.volume and math.abs(slot.difference) < 0.005 then
                belowDisplay[#belowDisplay + 1] = names[index]
            end
        end
        text = string.format(SoilL10n.tr("sf_blend_mixer_released",
            "Mixer released. Before (A / B / Output): %s. Recovered: %s. Difference: %s."),
            litres3(before[1], before[2], before[3]), slotLitres(slots, "recovered", "debitUnknown"),
            slotLitres(shown, "difference", "debitUnknown", "%+.2f"))
        text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_received",
            "Received by the recipients: %s."), slotLitres(slots, "credited", "creditUnknown"))
        if anyUnmeasured(slots) then
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_unmeasured",
                "A quantity shown as ? could not be measured.")
        end
        if #mismatch > 0 then
            text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_wrong_live_product",
                "Product differs in: %s."), table.concat(mismatch, ", "))
        end
        if #belowDisplay > 0 then
            text = text .. " " .. string.format(SoilL10n.tr("sf_blend_mixer_tiny_live_delta",
                "A smaller stock difference is present in %s."), table.concat(belowDisplay, ", "))
        end
        if result.uncertain then
            text = text .. " " .. SoilL10n.tr("sf_blend_mixer_released_uncertain",
                "Some quantities are uncertain, so the totals are not confirmed.")
        end
        text = text .. " " .. SoilL10n.tr("sf_blend_mixer_released_note",
            "Any difference is reported, never recreated.")
    else
        local item = RESULTS[result.code] or RESULTS[resultCodes.MIXER_UNAVAILABLE]
        text = SoilL10n.tr("sf_blend_mixer_" .. string.lower(item[1]), item[2])
    end
    mission:showBlinkingWarning(text, (result.kind == 2 or result.kind == 4) and 10000 or 4500)
end

RFBlendMixerReplyEvent = {}
local Reply = RFBlendMixerReplyEvent
local replyMt = Class(Reply, Event)
InitEventClass(Reply, "RFBlendMixerReplyEvent")

function Reply.emptyNew()
    return Event.new(replyMt)
end

function Reply.new(result)
    local event = Reply.emptyNew()
    event.result = result
    return event
end

function Reply:writeStream(stream)
    local result = self.result
    streamWriteUInt8(stream, result.kind)
    if result.kind == 1 then
        streamWriteFloat32(stream, result.litres)
    elseif result.kind == 2 then
        for _, key in ipairs(HOLD_FIELDS) do
            local stock = result[key]
            streamWriteBool(stream, stock ~= nil)
            if stock ~= nil then
                for index = 1, 3 do
                    streamWriteFloat32(stream, stock[index].level)
                    streamWriteInt32(stream, stock[index].fill)
                end
            end
        end
        streamWriteBool(stream, result.delta ~= nil)
        if result.delta ~= nil then
            for _, slot in ipairs(result.delta) do
                streamWriteFloat32(stream, slot.litres)
                streamWriteBool(stream, slot.volume)
                streamWriteBool(stream, slot.product)
            end
        end
        streamWriteBool(stream, result.ledger ~= nil)
        if result.ledger ~= nil then
            for index = 1, 3 do
                local entry = result.ledger[index]
                streamWriteFloat32(stream, entry.litres)
                streamWriteInt32(stream, entry.fill)
                streamWriteFloat32(stream, entry.surplus)
                streamWriteBool(stream, entry.uncertain)
                streamWriteBool(stream, entry.unverified)
                streamWriteFloat32(stream, entry.credited or 0)
                streamWriteBool(stream, entry.debitUnknown == true)
                streamWriteBool(stream, entry.creditUnknown == true)
            end
        end
        streamWriteBool(stream, result.faultAcknowledged == true)
        streamWriteBool(stream, result.faultStanding == true)
    elseif result.kind == 4 then
        for index = 1, 3 do
            local slot = result.slots[index]
            streamWriteFloat32(stream, slot.before)
            streamWriteFloat32(stream, slot.recovered)
            streamWriteFloat32(stream, slot.difference)
            streamWriteFloat32(stream, slot.surplus)
            streamWriteBool(stream, slot.volume)
            streamWriteBool(stream, slot.product)
            streamWriteBool(stream, slot.uncertain)
            streamWriteBool(stream, slot.unverified)
            streamWriteFloat32(stream, slot.credited or 0)
            streamWriteBool(stream, slot.debitUnknown == true)
            streamWriteBool(stream, slot.creditUnknown == true)
        end
        streamWriteBool(stream, result.uncertain == true)
    else
        streamWriteUInt8(stream, result.code)
    end
end

function Reply:readStream(stream, connection)
    local value = { kind = streamReadUInt8(stream) }
    if value.kind == 1 then
        value.litres = streamReadFloat32(stream)
    elseif value.kind == 2 then
        for _, key in ipairs(HOLD_FIELDS) do
            if streamReadBool(stream) then
                value[key] = {}
                for index = 1, 3 do
                    value[key][index] = { level = streamReadFloat32(stream), fill = streamReadInt32(stream) }
                end
            end
        end
        if streamReadBool(stream) then
            value.delta = {}
            for index = 1, 3 do
                value.delta[index] = { litres = streamReadFloat32(stream),
                    volume = streamReadBool(stream), product = streamReadBool(stream) }
            end
        end
        if streamReadBool(stream) then
            value.ledger = {}
            for index = 1, 3 do
                local entry = { litres = streamReadFloat32(stream), fill = streamReadInt32(stream),
                    surplus = streamReadFloat32(stream), uncertain = streamReadBool(stream),
                    unverified = streamReadBool(stream), credited = streamReadFloat32(stream),
                    debitUnknown = streamReadBool(stream), creditUnknown = streamReadBool(stream) }
                if not readable(entry.litres) then entry.debitUnknown = true end
                if not readable(entry.credited) then entry.creditUnknown = true end
                value.ledger[index] = entry
            end
        end
        value.faultAcknowledged = streamReadBool(stream)
        value.faultStanding = streamReadBool(stream)
    elseif value.kind == 4 then
        value.slots = {}
        for index = 1, 3 do
            local slot = { before = streamReadFloat32(stream), recovered = streamReadFloat32(stream),
                difference = streamReadFloat32(stream), surplus = streamReadFloat32(stream),
                volume = streamReadBool(stream), product = streamReadBool(stream),
                uncertain = streamReadBool(stream), unverified = streamReadBool(stream),
                credited = streamReadFloat32(stream), debitUnknown = streamReadBool(stream),
                creditUnknown = streamReadBool(stream) }
            if not (readable(slot.recovered) and readable(slot.difference)) then slot.debitUnknown = true end
            if not readable(slot.credited) then slot.creditUnknown = true end
            value.slots[index] = slot
        end
        value.uncertain = streamReadBool(stream)
    else
        value.code = streamReadUInt8(stream)
    end
    if g_server == nil and g_client ~= nil and connection == g_client:getServerConnection()
        and connection:getIsServer() == true then display(value) end
end

RFBlendMixerRequestEvent = {}
local Request = RFBlendMixerRequestEvent
local requestMt = Class(Request, Event)
InitEventClass(Request, "RFBlendMixerRequestEvent")

function Request.emptyNew()
    return Event.new(requestMt)
end

function Request.new(vehicle, inspect)
    local event = Request.emptyNew()
    event.vehicle = vehicle
    event.inspect = inspect == true
    return event
end

function Request:writeStream(streamId)
    NetworkUtil.writeNodeObject(streamId, self.vehicle)
    streamWriteBool(streamId, self.inspect)
end

function Request:readStream(streamId, connection)
    self.vehicle = NetworkUtil.readNodeObject(streamId)
    self.inspect = streamReadBool(streamId)
    self:run(connection)
end

function Request:run(connection)
    local players = g_currentMission and g_currentMission.playerSystem
    if g_server ~= nil and connection ~= nil and connection:getIsServer() == false
        and self.vehicle ~= nil and self.vehicle[SPEC] ~= nil
        and players ~= nil and players:getPlayerByConnection(connection) ~= nil then
        M.respond(self.vehicle, connection, self.inspect)
    end
end

function M.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(FillUnit, specializations)
end

function M.initSpecialization()
    local schema = Vehicle.xmlSchemaSavegame
    local key = "vehicles.vehicle(?)." .. name
    Vehicle.xmlSchema:register(XMLValueType.BOOL, "vehicle.sfBlendMixer#splitInlet",
        "Use separate left and right loading ports", false)
    schema:register(XMLValueType.BOOL, key .. "#held", "Incomplete mix transfer")
    schema:register(XMLValueType.STRING, key .. "#reason", "Mixer transfer result")
    schema:register(XMLValueType.STRING, key .. "#fault", "Outlet transfer fault")
    local ledger = key .. ".ledger.unit(?)"
    schema:register(XMLValueType.STRING, ledger .. "#fillType", "Recovered fill type")
    schema:register(XMLValueType.FLOAT, ledger .. "#litres", "Litres recovered through the outlet")
    schema:register(XMLValueType.FLOAT, ledger .. "#surplus", "Unexplained recipient difference")
    schema:register(XMLValueType.FLOAT, ledger .. "#credited", "Measured recipient credit")
    schema:register(XMLValueType.BOOL, ledger .. "#debitUnknown", "Mixer debit could not be measured")
    schema:register(XMLValueType.BOOL, ledger .. "#creditUnknown", "Recipient credit could not be measured")
    schema:register(XMLValueType.BOOL, ledger .. "#uncertain", "Recovered quantity is uncertain")
    schema:register(XMLValueType.BOOL, ledger .. "#unverified", "Recovered quantity could not be read back")
    for _, field in ipairs(HOLD_FIELDS) do
        schema:register(XMLValueType.STRING, key .. "." .. field .. ".unit(?)#fillType", "Observed fill type")
        schema:register(XMLValueType.FLOAT, key .. "." .. field .. ".unit(?)#litres", "Observed stock")
    end
end

function M.registerEventListeners(vehicleType)
    for _, event in ipairs({ "onPostLoad", "onDelete", "onReadStream",
        "onWriteStream", "onReadUpdateStream", "onWriteUpdateStream" }) do
        SpecializationUtil.registerEventListener(vehicleType, event, M)
    end
end

local function readStock(xml, key)
    local stock = {}
    for index = 1, 3 do
        local unit = string.format("%s.unit(%d)", key, index - 1)
        local productName = xml:getValue(unit .. "#fillType")
        local litres = xml:getValue(unit .. "#litres")
        local fill = productName == "UNKNOWN" and FillType.UNKNOWN
            or productName and g_fillTypeManager:getFillTypeIndexByName(productName)
        if fill == nil or litres == nil then return nil end
        stock[index] = { fill = fill, level = litres }
    end
    return stock
end

-- nil: no record was saved. false: a record exists but cannot be trusted.
local function readLedger(xml, key)
    local ledger, present, valid = {}, 0, true
    local function finite(value) return type(value) == "number" and value > -math.huge and value < math.huge end
    for index = 1, 3 do
        local unit = string.format("%s.ledger.unit(%d)", key, index - 1)
        local productName = xml:getValue(unit .. "#fillType")
        local litres = xml:getValue(unit .. "#litres")
        local surplus = xml:getValue(unit .. "#surplus")
        local uncertain = xml:getValue(unit .. "#uncertain")
        local unverified = xml:getValue(unit .. "#unverified")
        local credited = xml:getValue(unit .. "#credited")
        local debitUnknown = xml:getValue(unit .. "#debitUnknown")
        local creditUnknown = xml:getValue(unit .. "#creditUnknown")
        for _, value in ipairs({ productName ~= nil, litres ~= nil, surplus ~= nil,
            uncertain ~= nil, unverified ~= nil }) do
            if value then present = present + 1 end
        end
        local fill = productName == "UNKNOWN" and FillType.UNKNOWN
            or type(productName) == "string" and g_fillTypeManager:getFillTypeIndexByName(productName) or nil
        if fill == nil or not finite(litres) or litres < 0 or not finite(surplus)
            or type(uncertain) ~= "boolean" or type(unverified) ~= "boolean"
            or credited ~= nil and (not finite(credited) or credited < 0)
            or debitUnknown ~= nil and type(debitUnknown) ~= "boolean"
            or creditUnknown ~= nil and type(creditUnknown) ~= "boolean" then
            valid = false
        else
            ledger[index] = { fill = fill, litres = litres, surplus = surplus,
                uncertain = uncertain, unverified = unverified, credited = credited,
                debitUnknown = debitUnknown, creditUnknown = creditUnknown }
        end
    end
    if present == 0 then return nil end
    return valid and ledger or false
end

local function updateHeld(vehicle, spec, held, faulted)
    faulted = faulted == true
    if spec.held ~= held or spec.faulted ~= faulted then
        spec.held, spec.faulted = held, faulted
        vehicle:raiseDirtyFlags(spec.dirtyFlag)
    end
end

-- The server's transaction state is the truth; replicas follow the stream.
local function syncState(vehicle, spec)
    if spec.token == nil then return end
    local held, faulted, busy = SoilBlendMixer.outletState(spec.token)
    if not busy then updateHeld(vehicle, spec, held, faulted) end
end

-- held, faulted, busy, closed. A saved hold that has no usable authority (no token, an
-- unavailable carrier, or a trigger this module cannot lend) is closed: nothing may
-- activate or fill through it. A carrier that is not held keeps the native outlet.
local function outletMode(vehicle, spec)
    if spec == nil then return false, false, false, false end
    local unusable = spec.unavailable == true or spec.outletLends ~= true
    if vehicle.isServer then
        if spec.held and (unusable or spec.token == nil) then return true, true, false, true end
        if spec.unavailable or spec.token == nil then return false, false, false, false end
        local held, faulted, busy = SoilBlendMixer.outletState(spec.token)
        return held, faulted, busy, false
    end
    return spec.held == true, spec.faulted == true, false, spec.held == true and unusable
end

local function atUnit(trigger, home, unit, fn, ...)
    trigger.fillUnitIndex = unit
    local ok, result = pcall(fn, ...)
    trigger.fillUnitIndex = home
    if not ok then error(result, 0) end
    return result
end

local function sameFarmRecipient(vehicle, recipient)
    local ok, same = pcall(function()
        local farm = vehicle:getOwnerFarmId()
        return type(recipient) == "table" and recipient:getOwnerFarmId() == farm
            and recipient:getActiveFarm() == farm
    end)
    return ok and same == true
end

-- A held mixer lends its existing native output trigger to the recovery
-- transaction. Nothing is added to the vehicle XML or the shared trigger class.
-- Whenever the trigger exists the guards are installed, so a saved hold with no
-- usable authority (or a trigger this module cannot lend) closes the outlet to
-- activation and to every fill, direct or automatic; a healthy carrier keeps the
-- native outlet untouched.
local function installOutlet(vehicle, spec)
    local outlet = vehicle.spec_fillTriggerVehicle
    local trigger = type(outlet) == "table" and outlet.fillTrigger or nil
    if type(trigger) ~= "table" then
        if outlet ~= nil and vehicle.isServer then
            SoilLogger.warning("[SoilBlendMixer] The output trigger could not be used for stock recovery")
        end
        return false
    end
    local lends = type(trigger.getCurrentFillType) == "function"
        and type(trigger.getIsActivatable) == "function" and type(trigger.fillVehicle) == "function"
        and trigger.fillUnitIndex == OUTPUT_UNIT
    spec.outletLends = lends
    if not lends and vehicle.isServer then
        SoilLogger.warning("[SoilBlendMixer] The output trigger could not be used for stock recovery")
    end
    local home = trigger.fillUnitIndex
    local nativeType, nativeActivatable, nativeFill =
        trigger.getCurrentFillType, trigger.getIsActivatable, trigger.fillVehicle

    if type(nativeType) == "function" then
        trigger.getCurrentFillType = function(self, ...)
            local held, _, busy, closed = outletMode(vehicle, spec)
            if closed then return FillType.UNKNOWN end
            local unit = held and not busy and SoilBlendMixer.servedUnit(vehicle) or nil
            if unit == nil then return nativeType(self, ...) end
            return atUnit(self, home, unit, nativeType, self, ...)
        end
    end

    if type(nativeActivatable) == "function" then
        trigger.getIsActivatable = function(self, recipient)
            local held, faulted, busy, closed = outletMode(vehicle, spec)
            if closed then return false end
            if not held then return nativeActivatable(self, recipient) end
            if faulted or busy or not sameFarmRecipient(vehicle, recipient) then return false end
            local unit = SoilBlendMixer.servedUnit(vehicle)
            if unit == nil then return false end
            return atUnit(self, home, unit, nativeActivatable, self, recipient)
        end
    end

    if type(nativeFill) == "function" then
        trigger.fillVehicle = function(self, recipient, delta, dt)
            local held, faulted, busy, closed = outletMode(vehicle, spec)
            if closed then return 0 end
            if not held then return nativeFill(self, recipient, delta, dt) end
            if faulted or busy or not vehicle.isServer or spec.token == nil then return 0 end
            local credit = SoilBlendMixer.recover(spec.token, recipient, function(unit)
                self.fillUnitIndex = unit
                return nativeFill(self, recipient, delta, dt)
            end)
            self.fillUnitIndex = home
            syncState(vehicle, spec)
            return credit
        end
    end
    return lends
end

local function nearby(vehicle, player)
    if player == nil or player.rootNode == nil or vehicle.rootNode == nil then return false end
    local px, py, pz = getWorldTranslation(player.rootNode)
    local x, y, z = getWorldTranslation(vehicle.rootNode)
    return (px - x)^2 + (py - y)^2 + (pz - z)^2 <= 9
end

local function addInteraction(vehicle, spec)
    local system = g_currentMission.activatableObjectsSystem
    if system == nil then return end
    local interaction = {
        activateText = SoilL10n.tr("sf_blend_mixer_mix", "Mix fungicide"),
        getIsActivatable = function(self)
            local player = g_localPlayer
            if spec.held == nil or player == nil or player:getIsInVehicle()
                or player.farmId ~= vehicle:getOwnerFarmId()
                or not nearby(vehicle, player) then return false end
            if spec.held and spec.faulted then
                self.activateText = SoilL10n.tr("sf_blend_mixer_check_outlet", "Inspect mixer / outlet fault")
            elseif spec.held then
                self.activateText = SoilL10n.tr("sf_blend_mixer_check_repair", "Inspect mixer / verify repair")
            elseif spec.unavailable then
                self.activateText = SoilL10n.tr("sf_blend_mixer_unavailable_action", "Fungicide mixer unavailable")
            else
                self.activateText = SoilL10n.tr("sf_blend_mixer_mix", "Mix fungicide")
            end
            return true
        end,
        getDistance = function(_, x, y, z)
            local vx, vy, vz = getWorldTranslation(vehicle.rootNode)
            return math.sqrt((x - vx)^2 + (y - vy)^2 + (z - vz)^2)
        end,
        run = function(self)
            if not self:getIsActivatable() then return end
            if g_server ~= nil then
                M.respond(vehicle, nil, spec.held)
            elseif g_client ~= nil then
                local connection = g_client:getServerConnection()
                if connection ~= nil and connection:getIsServer() == true then
                    connection:sendEvent(Request.new(vehicle, spec.held))
                end
            end
        end
    }
    spec.activatable, spec.activatableSystem = interaction, system
    system:addActivatable(interaction)
end

-- The chassis supplies one non-rendered FILLABLE collision shape. Make a
-- separate receiver for the other compartment, then let native FillTrigger
-- dispatch by the overlapped receiver's fill-unit index.
local function installInlets(vehicle)
    local fill = vehicle.spec_fillUnit
    local units = fill and fill.fillUnits
    local left, right = units and units[1], units and units[2]
    local template = left and left.exactFillRootNode
    if template == nil or right == nil or right.exactFillRootNode ~= nil
        or fill.exactFillRootNodeToFillUnit[template] ~= left then return false end
    local receiver = clone(template, false, false, true)
    if receiver == nil or receiver == 0 then return false end
    if not CollisionFlag.getHasGroupFlagSet(receiver, CollisionFlag.FILLABLE) then
        delete(receiver)
        return false
    end
    local px, py, pz = getTranslation(template)
    local sx, sy, sz = getScale(template)
    link(getParent(template), receiver)
    -- Keep each native hit target outside the mixer footprint. The mixer XML
    -- declares a 2.05 m width and the tested Hardi MEGA declares 2.40 m, so a
    -- 3.00 m centre offset leaves about 0.775 m nominal clearance when the
    -- sprayer's discharge node is centred. The targets stay on opposite sides
    -- and retain their original fill-unit mapping; native placement still
    -- needs confirmation against the actual implement collision shapes.
    local sideOffset = 3.00
    setTranslation(template, px + sideOffset, py, pz)
    setTranslation(receiver, px - sideOffset, py, pz)
    setScale(template, sx * 0.38, sy, sz)
    setScale(receiver, sx * 0.38, sy, sz)
    right.exactFillRootNode = receiver
    fill.exactFillRootNodeToFillUnit[receiver] = right
    fill.exactFillRootNodeToExtraDistance[receiver] = 0
    g_currentMission:addNodeObject(receiver, vehicle)
    return true
end

function M:onPostLoad(savegame)
    local spec = self[SPEC]
    local inletsReady = true
    if self.xmlFile ~= nil and self.xmlFile:getValue("vehicle.sfBlendMixer#splitInlet", false) then
        inletsReady = installInlets(self)
    end
    if not inletsReady and self.isServer then
        SoilLogger.warning("[SoilBlendMixer] The second input receiver could not be installed")
    end
    if self.isServer then
        spec.token = SoilBlendMixer.bind(self)
        spec.dirtyFlag = self:getNextDirtyFlag()
        spec.held = false
        spec.faulted = false
        spec.unavailable = not inletsReady or spec.token == nil
        if savegame ~= nil then
            local key, xml = savegame.key .. "." .. name, savegame.xmlFile
            local read, held = pcall(xml.getValue, xml, key .. "#held", false)
            if not read or held == true then
                local ok, reason, before, after, ledger, fault = pcall(function()
                    return xml:getValue(key .. "#reason"), readStock(xml, key .. ".before"),
                        readStock(xml, key .. ".after"), readLedger(xml, key), xml:getValue(key .. "#fault")
                end)
                if not ok then reason, before, after, ledger, fault = nil, nil, nil, false, false end
                if spec.token ~= nil then
                    SoilBlendMixer.restoreHold(spec.token, reason, before, after, ledger, fault)
                    local status = SoilBlendMixer.status(spec.token)
                    spec.faulted = status ~= nil and status.fault ~= nil
                else
                    ledger, fault = SoilBlendMixer.normalizeRecord(ledger, fault)
                    spec.savedHold = { held = true, reason = reason, before = before, after = after,
                        ledger = ledger, fault = fault }
                    spec.faulted = fault ~= nil
                end
                spec.held = true
            end
        end
    end
    installOutlet(self, spec)
    if self.isClient then addInteraction(self, spec) end
end

function M:onDelete()
    local spec = self[SPEC]
    if spec.activatable ~= nil then spec.activatableSystem:removeActivatable(spec.activatable) end
    if spec.token ~= nil then SoilBlendMixer.unbind(spec.token) end
end

function M.sfRunBlendMix(vehicle, connection)
    local spec = vehicle[SPEC]
    if g_server == nil or vehicle.isServer ~= true or spec == nil or spec.token == nil then
        return nil, "MIXER_UNAVAILABLE"
    end
    if spec.unavailable then return nil, "MIXER_UNAVAILABLE" end
    if spec.held then return nil, "MIXER_HELD" end
    local result, reason = SoilBlendMixer.mix(spec.token, connection)
    local status = SoilBlendMixer.status(spec.token)
    updateHeld(vehicle, spec, status == nil or status.held, status ~= nil and status.fault ~= nil)
    return result, reason
end

function M.respond(vehicle, connection, inspect)
    local value, why
    local payload
    local spec = vehicle[SPEC]
    if inspect then
        if spec.held and spec.unavailable then
            if SoilBlendMixer.canInspectVehicle(vehicle, connection) then
                value = SoilBlendMixer.status(spec.token) or spec.savedHold
            else
                why = "MIXER_ACCESS"
            end
        else
            local repaired, reason = SoilBlendMixer.verifyRepair(spec.token, connection)
            if repaired == true then
                updateHeld(vehicle, spec, false, false)
                payload = { kind = 3, code = resultCodes.MIXER_REPAIRED }
            elseif reason == "MIXER_STOCK_CHANGED" or reason == "MIXER_STOCK_UNVERIFIED" then
                local report, released = SoilBlendMixer.reconcile(spec.token, connection)
                if report ~= nil then
                    updateHeld(vehicle, spec, false, false)
                    payload = { kind = 4, slots = report.slots, uncertain = report.uncertain }
                    SoilLogger.info("[SoilBlendMixer] Held mixer released after outlet recovery%s",
                        report.uncertain and " (uncertain quantities reported)" or "")
                elseif released == "MIXER_STOCK_CHANGED" or released == "MIXER_STOCK_UNVERIFIED" then
                    value, why = SoilBlendMixer.inspect(spec.token, connection)
                else
                    why = released
                end
            else
                why = reason
            end
        end
        if value ~= nil and value.held then
            payload = { kind = 2, before = value.before, after = value.after, ledger = value.ledger,
                faultAcknowledged = value.faultAcknowledged == true, faultStanding = value.faultStanding == true }
            if value.before ~= nil and value.live ~= nil then
                payload.delta = {}
                for index, before in ipairs(value.before) do
                    local live = value.live[index]
                    payload.delta[index] = { litres = before.level - live.level,
                        volume = before.level ~= live.level, product = before.fill ~= live.fill }
                end
            end
        end
    else
        value, why = M.sfRunBlendMix(vehicle, connection)
        if value ~= nil then payload = { kind = 1, litres = value.litres } end
    end
    if payload == nil then
        local code = resultCodes[why]
        if code == nil then
            code = spec.held and resultCodes.MIXER_HELD or resultCodes.MIXER_UNAVAILABLE
        end
        payload = { kind = 3, code = code }
    end
    syncState(vehicle, spec)
    if connection == nil then display(payload) else connection:sendEvent(Reply.new(payload)) end
end

function M:saveToXMLFile(xml, key)
    if not self.isServer then return end
    local spec = self[SPEC]
    local live = SoilBlendMixer.status(spec.token)
    local status = live or spec.savedHold
    local held = spec.held or (status ~= nil and status.held)
    if live ~= nil then held = live.held end
    if not held then return end
    status = status or {}
    xml:setValue(key .. "#held", true)
    xml:setValue(key .. "#reason", status.reason or "MIXER_UNRESOLVED")
    if status.fault ~= nil then xml:setValue(key .. "#fault", status.fault) end
    for _, field in ipairs(HOLD_FIELDS) do
        for index, slot in ipairs(status[field] or {}) do
            local unit = string.format("%s.%s.unit(%d)", key, field, index - 1)
            local productName = slot.fill == FillType.UNKNOWN and "UNKNOWN"
                or g_fillTypeManager:getFillTypeNameByIndex(slot.fill)
            if productName ~= nil then
                xml:setValue(unit .. "#fillType", productName)
                xml:setValue(unit .. "#litres", slot.level)
            end
        end
    end
    for index, entry in ipairs(status.ledger or {}) do
        local unit = string.format("%s.ledger.unit(%d)", key, index - 1)
        local productName = entry.fill == FillType.UNKNOWN and "UNKNOWN"
            or g_fillTypeManager:getFillTypeNameByIndex(entry.fill)
        if productName ~= nil then
            local row = SoilBlendMixer.encodeLedgerEntry(entry)
            xml:setValue(unit .. "#fillType", productName)
            xml:setValue(unit .. "#litres", row.litres)
            xml:setValue(unit .. "#surplus", row.surplus)
            xml:setValue(unit .. "#uncertain", row.uncertain)
            xml:setValue(unit .. "#unverified", row.unverified)
            xml:setValue(unit .. "#credited", row.credited)
            xml:setValue(unit .. "#debitUnknown", row.debitUnknown)
            xml:setValue(unit .. "#creditUnknown", row.creditUnknown)
        end
    end
end

function M:onWriteStream(streamId, connection)
    if not connection:getIsServer() then
        streamWriteBool(streamId, self[SPEC].held == true)
        streamWriteBool(streamId, self[SPEC].unavailable == true)
        streamWriteBool(streamId, self[SPEC].faulted == true)
    end
end

function M:onReadStream(streamId, connection)
    if connection:getIsServer() then
        self[SPEC].held = streamReadBool(streamId)
        self[SPEC].unavailable = streamReadBool(streamId)
        self[SPEC].faulted = streamReadBool(streamId)
    end
end

function M:onWriteUpdateStream(streamId, connection, dirtyMask)
    if connection:getIsServer() then return end
    local spec = self[SPEC]
    local changed = bit32.band(dirtyMask, spec.dirtyFlag) ~= 0
    streamWriteBool(streamId, changed)
    if changed then
        streamWriteBool(streamId, spec.held == true)
        streamWriteBool(streamId, spec.faulted == true)
    end
end

function M:onReadUpdateStream(streamId, timestamp, connection)
    if connection:getIsServer() and streamReadBool(streamId) then
        self[SPEC].held = streamReadBool(streamId)
        self[SPEC].faulted = streamReadBool(streamId)
    end
end
end
