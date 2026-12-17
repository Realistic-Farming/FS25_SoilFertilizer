--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SoilBlendMixer.lua, src/specializations/SFBlendMixer.lua
--!text: modDesc.xml, objects/blendMixer/blendMixer.xml

local fillByName, fillByIndex = {}, {}
for _, names in ipairs({ SoilConstants.PHYSICAL_FUNGICIDE_ORDER, SoilBlends.ORDER }) do
    for _, name in ipairs(names) do
        local fill = { index = #fillByIndex + 1, name = name, massPerLiter = 0.001 }
        fillByIndex[fill.index], fillByName[name] = fill, fill
    end
end
g_fillTypeManager = {
    getFillTypeByName = function(_, name) return fillByName[name] end,
    getFillTypeByIndex = function(_, index) return fillByIndex[index] end,
    getFillTypeIndexByName = function(_, name) return fillByName[name] and fillByName[name].index end,
    getFillTypeNameByIndex = function(_, index) return fillByIndex[index] and fillByIndex[index].name end,
}
FillType, ToolType = { UNKNOWN = 0 }, { UNDEFINED = 0 }
g_server = {}
local function fixture(a, b)
    local connection = {}
    local player = { farmId = 1, rootNode = 1, getIsInVehicle = function() return false end }
    local units = {
        { type = fillByName[a].index, level = 700, capacity = 1000 },
        { type = fillByName[b].index, level = 500, capacity = 1000 },
        { type = 0, level = 0, capacity = 2000 },
    }
    for _, unit in ipairs(units) do unit.fillMassNode, unit.updateMass = 2, true end
    local history = {}
    local mixer = { isServer = true, rootNode = 2, spec_fillUnit = { fillUnits = units } }
    mixer.components, mixer.maxComponentMass = { { node = 2, defaultMass = 0.1 } }, 101
    mixer.precalculatedMass = 0
    mixer.getUniqueId = function() return "mixer-1" end
    mixer.getOwnerFarmId = function() return 1 end
    mixer.getFillUnitFillType = function(_, i) return units[i].type end
    mixer.getFillUnitFillLevel = function(_, i) return units[i].level end
    mixer.getFillUnitCapacity = function(_, i) return units[i].capacity end
    mixer.getFillUnitFreeCapacity = function(self, i)
        if self:getAvailableComponentMass() <= 0.001 then return 0 end
        return units[i].capacity - units[i].level
    end
    mixer.getFillUnitSupportsToolTypeAndFillType = function() return true end
    mixer.getFillUnitAllowsFillType = function() return true end
    mixer.getIsFillAllowedFromFarm = function() return true end
    mixer.getAdditionalComponentMass = function()
        local mass = 0
        for i = 1, 3 do
            local fill = fillByIndex[units[i].type]
            if fill then mass = mass + units[i].level * fill.massPerLiter end
        end
        return mass
    end
    mixer.updateMass = function(self)
        self.serverMass = math.min(self.maxComponentMass - self.precalculatedMass,
            self.components[1].defaultMass + self:getAdditionalComponentMass())
    end
    mixer.getAvailableComponentMass = function(self)
        return math.max(0, self.maxComponentMass - self.precalculatedMass - self.serverMass)
    end
    mixer.addFillUnitFillLevel = function(self, farm, i, delta, fill)
        local unit = units[i]
        history[#history + 1] = { farm = farm, i = i, delta = delta, fill = fill }
        local before = unit.level
        if delta > 0 then
            if self:getAvailableComponentMass() <= 0.001 then return 0 end
            delta = math.min(delta, self:getAvailableComponentMass() / fillByIndex[fill].massPerLiter)
        end
        unit.level = math.max(0, math.min(unit.capacity, before + delta))
        unit.type = unit.level > 0 and fill or FillType.UNKNOWN
        return unit.level - before
    end
    g_currentMission = {
        missionInfo = { trailerFillLimit = true },
        playerSystem = { getPlayerByConnection = function(_, peer)
            if peer == connection then return player end
        end },
        vehicleSystem = { getVehicleByUniqueId = function(_, id)
            if id == "mixer-1" then return mixer end
        end },
        accessHandler = { canFarmAccess = function(_, farm, subject)
            return farm == 1 and subject == mixer
        end },
    }
    getWorldTranslation = function(node) return node, 0, 0 end
    g_localPlayer = player
    local state = SoilBlendMixer.bind and SoilBlendMixer.bind(mixer)
    local function run(peer)
        if state then return SoilBlendMixer.mix(state, peer) end
    end
    return { run = run, state = state, mixer = mixer, units = units,
        connection = connection, player = player, history = history }
end

for _, name in ipairs(SoilBlends.ORDER) do
    local pair = SoilBlends.getPartners(name)
    for order = 1, 2 do
        local f = fixture(pair[order], pair[3 - order])
        local result = f.run(f.connection)
        T.eq(name .. " volume, order " .. order, result and result.litres, 1000)
        T.eq(name .. " exact output, order " .. order, f.units[3].type, fillByName[name].index)
        T.eq(name .. " A residue, order " .. order, f.units[1].level, 200)
        T.eq(name .. " B empty, order " .. order, f.units[2].level, 0)
        T.eq(name .. " exactly three applied transfers, order " .. order, #f.history, 3)
    end
end

local a, b = SoilConstants.PHYSICAL_FUNGICIDE_ORDER[1], SoilConstants.PHYSICAL_FUNGICIDE_ORDER[2]
local same = fixture(a, a)
T.eq("same single chemical refused", same.run(same.connection), nil)
T.eq("same single chemical does not move stock", #same.history, 0)
local inaccessible = fixture(a, b)
inaccessible.player.farmId = 2
T.eq("foreign farm refused", inaccessible.run(inaccessible.connection), nil)
T.eq("foreign farm does not move stock", #inaccessible.history, 0)
local distant = fixture(a, b)
distant.player.rootNode = 20
T.eq("distant player refused", distant.run(distant.connection), nil)
T.eq("distant player does not move stock", #distant.history, 0)
local driving = fixture(a, b)
driving.player.getIsInVehicle = function() return true end
T.eq("a remote request from inside a vehicle cannot start the mix", driving.run(driving.connection), nil)
T.eq("a driving request leaves both chemicals alone", #driving.history, 0)
local residue = fixture(a, b)
residue.units[3].level, residue.units[3].type = 10, fillByName[a].index
T.eq("mixed output residue refused", residue.run(residue.connection), nil)
T.eq("refused residue does not move stock", #residue.history, 0)
local capped = fixture(a, b)
capped.units[3].capacity = 250
local small = capped.run(capped.connection)
T.eq("free output capacity limits equal inputs", small and small.litres, 250)
T.eq("capacity-limited first debit", capped.units[1].level, 575)
T.eq("capacity-limited second debit", capped.units[2].level, 375)
local mass = fixture(a, b)
mass.units[1].fillMassNode = 999
T.eq("mass limit refuses before first transfer", mass.run(mass.connection), nil)
T.eq("mass limit leaves both inputs alone", #mass.history, 0)
local extraAtBind = fixture(a, b)
SoilBlendMixer.unbind(extraAtBind.state)
extraAtBind.units[5] = {}
T.eq("a sparse fourth slot is refused at bind", SoilBlendMixer.bind(extraAtBind.mixer), nil)
local extraAfterBind = fixture(a, b)
extraAfterBind.units[5] = {}
T.eq("a sparse fourth slot added after bind is refused", extraAfterBind.run(extraAfterBind.connection), nil)
T.eq("sparse carrier never changes stock", #extraAfterBind.history, 0)
local atLimit = fixture(a, b)
atLimit.mixer.maxComponentMass, atLimit.mixer.precalculatedMass = 1.5, 0.2
atLimit.mixer:updateMass()
T.eq("native free capacity returns zero before input stock is removed",
    atLimit.mixer:getFillUnitFreeCapacity(3), 0)
local atLimitResult = atLimit.run(atLimit.connection)
T.eq("equal-density mix works at the mass ceiling after mass refresh",
    atLimitResult and atLimitResult.litres, 1000)
T.eq("the full mix conserves the represented vehicle mass",
    atLimit.mixer:getAdditionalComponentMass(), 1.2)
local overweight = fixture(a, b)
overweight.mixer.maxComponentMass, overweight.mixer.precalculatedMass = 1.35, 0.1
T.eq("precalculated wheel mass can make a full mixer overweight",
    overweight.run(overweight.connection), nil)
T.eq("the clamped native headroom cannot conceal an overweight starting state", #overweight.history, 0)
local heavier = fixture(a, b)
heavier.mixer.maxComponentMass = 1.3
local heavierBlend = fillByIndex[atLimit.units[3].type]
heavierBlend.massPerLiter = 0.0012
T.eq("a heavier blend at the mass ceiling cannot consume inputs",
    heavier.run(heavier.connection), nil)
T.eq("projected net mass refusal precedes any stock movement", #heavier.history, 0)
heavierBlend.massPerLiter = 0.001
local nearlyFull = fixture(a, b)
nearlyFull.units[3].level, nearlyFull.units[3].type = 1998, heavierBlend.index
local lastBatch = nearlyFull.run(nearlyFull.connection)
T.eq("nearly full output accepts only its remaining volume", lastBatch and lastBatch.litres, 2)
T.eq("nearly full output consumes equal one-litre input amounts", nearlyFull.units[2].level, 499)
local blockedAfter = fixture(a, b)
blockedAfter.mixer.getFillUnitFreeCapacity = function() return 0 end
T.eq("unavailable refreshed capacity returns a post-debit hold",
    blockedAfter.run(blockedAfter.connection), nil)
T.eq("no output call after a failed refreshed capacity check",
    #blockedAfter.history, 2)
T.eq("missing output capacity after inputs holds for reconciliation",
    SoilBlendMixer.status(blockedAfter.state).held, true)
local partial = fixture(a, b)
local add = partial.mixer.addFillUnitFillLevel
partial.mixer.addFillUnitFillLevel = function(self, farm, i, delta, fill)
    if i == 2 then delta = delta / 2 end
    return add(self, farm, i, delta, fill)
end
T.eq("clamped second input cannot create product", partial.run(partial.connection), nil)
T.eq("no output after unequal actual debits", partial.units[3].level, 0)
local hold = partial.state and SoilBlendMixer.status(partial.state)
T.eq("unexpected native result leaves the mixer held", hold and hold.held, true)
T.eq("hold retains the initial stock", hold and hold.before[2].level, 500)
T.eq("hold retains the observed partial debit", hold and hold.after[2].level, 250)
hold.after[2].level = 1
T.eq("status changes cannot corrupt the actual held evidence",
    SoilBlendMixer.status(partial.state).after[2].level, 250)
partial.run(partial.connection)
T.eq("held mixer never repeats either debit", #partial.history, 2)

local nested = fixture(a, b)
local nestedReason
local orig = nested.mixer.addFillUnitFillLevel
nested.mixer.addFillUnitFillLevel = function(self, farm, i, delta, fill)
    local _, why = nested.run(nested.connection)
    nestedReason = why
    return orig(self, farm, i, delta, fill)
end
local completed = nested.run(nested.connection)
T.eq("outer mix finishes with a reentrant request blocked", completed and completed.litres, 1000)
T.eq("reentrant request is busy", nestedReason, "BUSY")
T.eq("reentrant request makes no fourth transfer", #nested.history, 3)

local tiny = fixture(a, b)
tiny.units[2].level = 0.25
local tinyBatch = tiny.run(tiny.connection)
T.eq("a small second input produces only twice its actual quantity", tinyBatch and tinyBatch.litres, 0.5)
T.eq("the large input loses only the matching amount", tiny.units[1].level, 699.75)

local repeated = fixture(a, b)
local first = repeated.run(repeated.connection)
repeated.units[2].type, repeated.units[2].level = fillByName[b].index, 100
local second = repeated.run(repeated.connection)
T.eq("same canonical blend can top up the output", second and second.fillType, first and first.fillType)
T.eq("same blend output contains the two physically produced amounts", repeated.units[3].level, 1200)

local specName = "spec_FS25_SoilFertilizer.sfBlendMixer"
local saveKey = "vehicles.vehicle(0).FS25_SoilFertilizer.sfBlendMixer"
local function useSpecialization(f, savegame)
    f.mixer[specName] = {}
    f.mixer.getNextDirtyFlag = function() return 4 end
    f.mixer.raiseDirtyFlags = function(self, mask) self.dirtyMask = mask end
    SFBlendMixer.onPostLoad(f.mixer, savegame)
    return f.mixer[specName]
end
local peer = { getIsServer = function() return false end }
local server = { getIsServer = function() return true end }
local remote = fixture(a, b)
local remoteMission = g_currentMission
local replies = {}
remote.connection.getIsServer = peer.getIsServer
remote.connection.sendEvent = function(_, event) replies[#replies + 1] = event end
local remoteSpec = useSpecialization(remote)
NetworkUtil = {
    writeNodeObject = function(stream, object)
        streamWriteUInt8(stream, object == remote.mixer and 42 or 0)
    end,
    readNodeObject = function(stream)
        if streamReadUInt8(stream) == 42 then return remote.mixer end
    end
}
local function runRequest(connection, inspect)
    local stream = _sfMockStream()
    RFBlendMixerRequestEvent.new(remote.mixer, inspect):writeStream(stream)
    RFBlendMixerRequestEvent.emptyNew():readStream(stream, connection)
    T.eq("request carries the vehicle and selected action", _sfStreamFaults(stream), 0)
end
runRequest(server)
T.eq("clientbound request never performs a mix", #remote.history, 0)
runRequest(peer)
T.eq("unmapped peer never performs a mix", #remote.history, 0)
T.eq("unmapped peer receives no reply", #replies, 0)
remote.units[1].level = 0
runRequest(remote.connection)
T.eq("authenticated requester gets a specific missing-input response", replies[1].result.kind, 3)
T.eq("empty input does not perform a transfer", #remote.history, 0)
local function readReply(reply)
    local warning
    g_currentMission.showBlinkingWarning = function(_, text) warning = text end
    local stream = _sfMockStream()
    local recordsFloat = streamWriteFloat32
    streamWriteFloat32 = function(target, value)
        local binary32 = string.unpack("f", string.pack("f", value))
        recordsFloat(target, binary32)
    end
    reply:writeStream(stream)
    streamWriteFloat32 = recordsFloat
    local saved = g_server
    g_server, g_client = nil, { getServerConnection = function() return server end }
    RFBlendMixerReplyEvent.emptyNew():readStream(stream, server)
    g_server, g_client = saved, nil
    T.eq("result wire has the complete selected payload", _sfStreamFaults(stream), 0)
    return warning
end
T.eq("missing-input refusal says what the player can correct", readReply(replies[1]),
    "Fill both inputs with different fungicides.")
remote.units[1].level = 700
local remoteAdd = remote.mixer.addFillUnitFillLevel
remote.mixer.addFillUnitFillLevel = function(self, farm, i, delta, fill)
    if i == 2 then delta = delta / 2 end
    return remoteAdd(self, farm, i, delta, fill)
end
runRequest(remote.connection)
T.eq("authenticated request reaches the same vehicle transaction", #remote.history, 2)
T.eq("partial native transfer raises the held state", remoteSpec.held, true)
T.eq("changed held state marks the allocated dirty flag", remote.mixer.dirtyMask, 4)
runRequest(remote.connection, true)
T.eq("authenticated requester may inspect without replay", #remote.history, 2)
T.ok("the inspection includes the measured partial stock",
    readReply(replies[3]):find("200.00 / 250.00 / 0.00", 1, true))
T.ok("the client inspection identifies the exact original products",
    readReply(replies[3]):find(a .. " / " .. b .. " / empty", 1, true))
remote.player.farmId = 2
runRequest(remote.connection, true)
T.eq("a foreign farm receives a refusal and no stock snapshot", replies[4].result.kind, 3)
remote.player.farmId = 1
local disk = {}
local xml = {
    setValue = function(_, key, value) disk[key] = value end,
    getValue = function(_, key, default)
        if disk[key] ~= nil then return disk[key] end
        return default
    end,
}
SFBlendMixer.saveToXMLFile(remote.mixer, xml, saveKey)
T.eq("career XML keeps the latch", disk[saveKey .. "#held"], true)
T.eq("career XML records pre-operation chemical by name", disk[saveKey .. ".before.unit(1)#fillType"], b)
T.eq("career XML records observed second-input loss", disk[saveKey .. ".after.unit(1)#litres"], 250)

local lateJoin = { [specName] = {} }
local fullStateStream = _sfMockStream()
SFBlendMixer.onWriteStream(remote.mixer, fullStateStream, peer)
SFBlendMixer.onReadStream(lateJoin, fullStateStream, server)
T.eq("late join receives the held mixer state", lateJoin[specName].held, true)
T.eq("late join stream has no field underflow", _sfStreamFaults(fullStateStream), 0)
local updateStateStream = _sfMockStream()
bit32 = bit32 or { band = function(left, right) return left == right and left or 0 end }
lateJoin[specName].held = false
SFBlendMixer.onWriteUpdateStream(remote.mixer, updateStateStream, peer, remote.mixer.dirtyMask)
SFBlendMixer.onReadUpdateStream(lateJoin, updateStateStream, 0, server)
T.eq("existing peer receives the changed held state", lateJoin[specName].held, true)
T.eq("update stream has no field underflow", _sfStreamFaults(updateStateStream), 0)

local loaded = fixture(a, b)
loaded.units[1].level, loaded.units[2].level = 200, 250
local loadedSpec = useSpecialization(loaded, {
    key = "vehicles.vehicle(0)", xmlFile = xml, resetVehicles = true
})
T.eq("reload retains the incomplete latch", loadedSpec.held, true)
T.eq("reload retains the originally observed loss", SoilBlendMixer.status(loadedSpec.token).after[2].level, 250)
local _, noReplay = SFBlendMixer.sfRunBlendMix(loaded.mixer, loaded.connection)
T.eq("reloaded interrupted mix cannot replay", noReplay, "MIXER_HELD")

local function testRepair()
    g_currentMission = remoteMission
    local deposits = #remote.history
    remote.units[1].level, remote.units[2].level = 700, 500
    remote.units[2].type = fillByName[a].index
    runRequest(remote.connection, true)
    T.eq("restored volumes with the wrong product stay held", remoteSpec.held, true)
    T.ok("the reply identifies the wrong product even when litres match",
        readReply(replies[#replies]):find("Product differs in: B.", 1, true))
    remote.units[2].type = fillByName[b].index
    remote.units[2].level = 500.001
    runRequest(remote.connection, true)
    T.eq("non-round live mismatch stays held", remoteSpec.held, true)
    T.ok("the wire exposes a thousandth of a litre instead of two matching rounded volumes",
        readReply(replies[#replies]):find("-0.001000", 1, true))
    remote.units[2].level = 500.0000001
    runRequest(remote.connection, true)
    T.eq("an amount below display precision still does not clear the hold", remoteSpec.held, true)
    T.ok("the server reports a mismatch even when it cannot be displayed as a nonzero quantity",
        readReply(replies[#replies]):find("A smaller stock difference is present in B.", 1, true))
    remote.units[2].level = 500
    remote.mixer.spec_fillUnit.fillTrigger = { isFilling = true }
    runRequest(remote.connection, true)
    T.eq("an active native fill prevents verification", remoteSpec.held, true)
    remote.mixer.spec_fillUnit.fillTrigger.isFilling = false
    runRequest(remote.connection, true)
    T.eq("exact original stock clears the held state", remoteSpec.held, false)
    T.eq("repair is verification only and never repeats a withdrawal", #remote.history, deposits)
    T.eq("requester receives the specific measured recovery outcome", readReply(replies[#replies]),
        "Original stock verified. Mixer is available.")
    runRequest(remote.connection, true)
    T.eq("retrying inspection after repair still never mixes", #remote.history, deposits)

    local unavailable = fixture(a, b)
    unavailable.mixer.spec_fillUnit.fillUnits[4] = {}
    local savedSpec = useSpecialization(unavailable, { key = "vehicles.vehicle(0)", xmlFile = xml })
    T.eq("an invalid binding has no live transaction token", savedSpec.token, nil)
    T.eq("the existing partial transfer remains held after unavailable load", savedSpec.held, true)
    local inspected
    unavailable.connection.sendEvent = function(_, event) inspected = event end
    SFBlendMixer.respond(unavailable.mixer, unavailable.connection, true)
    T.eq("authorized inspection reads the saved evidence without live binding", inspected.result.kind, 2)
    T.ok("the unreadable live stock is distinct from a measured stock mismatch",
        readReply(inspected):find("Current stock could not be read.", 1, true))
    T.eq("unavailable carrier retains original observed debit", inspected.result.after[2].level, 250)
    unavailable.player.farmId = 2
    SFBlendMixer.respond(unavailable.mixer, unavailable.connection, true)
    T.eq("unavailable carrier leaks no saved stock to another farm", inspected.result.kind, 3)
end
testRepair()
T.eq("reloaded interrupted mix does not change either input", #loaded.history, 0)
local host = fixture(a, b)
useSpecialization(host)
local hostWarning
g_currentMission.showBlinkingWarning = function(_, value) hostWarning = value end
SFBlendMixer.respond(host.mixer, nil, false)
T.eq("host sees the measured output quantity", hostWarning, "Mixed 1000.00 L of fungicide.")

local xmlSource, manifest = SOURCE_TEXT["objects/blendMixer/blendMixer.xml"], SOURCE_TEXT["modDesc.xml"]
T.ok("shop points to the packaged mixer file",
    manifest:find('<storeItem xmlFilename="objects/blendMixer/blendMixer.xml"', 1, true))
T.ok("the shop vehicle uses the configured mixer specialization type",
    xmlSource:find('<vehicle type="sfBlendMixerTrailer"', 1, true)
        and manifest:find('<type name="sfBlendMixerTrailer"', 1, true))
local configured = {}
for fillTypes in xmlSource:gmatch('<fillUnit fillTypes="([^"]+)"') do
    local types, count = {}, 0
    for name in fillTypes:gmatch("%S+") do
        T.eq("configured compartment lists each product only once", types[name], nil)
        types[name], count = true, count + 1
    end
    configured[#configured + 1] = { types = types, count = count }
end
T.eq("purchased mixer specifies exactly three volumes", #configured, 3)
for input = 1, 2 do
    T.eq("each input can carry the eight bought singles", configured[input].count, 8)
    for _, name in ipairs(SoilConstants.PHYSICAL_FUNGICIDE_ORDER) do
        T.eq("physical compartment can receive " .. name, configured[input].types[name], true)
    end
end
T.eq("output lists exactly the 28 canonical blends", configured[3].count, 28)
for _, name in ipairs(SoilBlends.ORDER) do
    T.eq("physical output can carry " .. name, configured[3].types[name], true)
end
T.ok("native refill trigger draws exclusively from output slot 3",
    xmlSource:find('<fillTriggerVehicle triggerNode="outputTrigger" fillUnitIndex="3"', 1, true))

local ports = fixture(a, b)
local fill = ports.mixer.spec_fillUnit
ports.mixer.xmlFile = { getValue = function() return true end }
ports.units[1].exactFillRootNode = 41
fill.exactFillRootNodeToFillUnit = { [41] = ports.units[1] }
fill.exactFillRootNodeToExtraDistance = { [41] = 0 }
clone = function(node)
    T.eq("the second inlet clones the first fillable collision shape", node, 41)
    return 42
end
CollisionFlag = { FILLABLE = 0x40000000, getHasGroupFlagSet = function(node)
    return node == 42
end }
getTranslation = function() return 0, 0, 0 end
getScale = function() return 1, 1, 1 end
getParent = function() return 2 end
link = function(parent, child)
    T.eq("the second inlet is parented to the mixer component", parent, 2)
    T.eq("only the cloned inlet is linked", child, 42)
end
local livePositions, registeredNode = {}
setTranslation = function(node, x) livePositions[node] = x end
setScale = function() end
g_currentMission.addNodeObject = function(_, node, vehicle)
    T.eq("the second inlet registers the mixer itself for native trigger lookup", vehicle, ports.mixer)
    registeredNode = node
end
local portSpec = useSpecialization(ports)
T.eq("both physical inlet receivers allow the mixer to arm", portSpec.held, false)
T.eq("left collision remains mapped to input A", fill.exactFillRootNodeToFillUnit[41], ports.units[1])
T.eq("new collision maps to input B", fill.exactFillRootNodeToFillUnit[42], ports.units[2])
T.eq("only the additional node was registered", registeredNode, 42)
T.eq("input A receiver is 3 m outboard on mixer right", livePositions[41], 3.00)
T.eq("input B receiver is 3 m outboard on mixer left", livePositions[42], -3.00)
T.ok("both receiver centres clear declared widths with at least 0.75 m nominal margin",
    math.abs(livePositions[41]) - (2.05 + 2.40) * 0.5 >= 0.75
        and math.abs(livePositions[42]) - (2.05 + 2.40) * 0.5 >= 0.75)
fill.fillTrigger = { isFilling = true }
local _, whileLoading = SFBlendMixer.sfRunBlendMix(ports.mixer, ports.connection)
T.eq("mixing does not compete with an active native filling cycle", whileLoading, "MIXER_FILL_ACTIVE")
T.eq("active filling leaves both inputs and output alone", #ports.history, 0)

local noInlet = fixture(a, b)
local function preparePorts(f)
    f.mixer.xmlFile = { getValue = function() return true end }
    f.units[1].exactFillRootNode = 41
    f.mixer.spec_fillUnit.exactFillRootNodeToFillUnit = { [41] = f.units[1] }
    f.mixer.spec_fillUnit.exactFillRootNodeToExtraDistance = { [41] = 0 }
    g_currentMission.addNodeObject = function() end
end
preparePorts(noInlet)
local normalClone = clone
clone = function() return 0 end
local brokenPorts = useSpecialization(noInlet)
T.eq("failed inlet installation reports equipment unavailable", brokenPorts.unavailable, true)
T.eq("failed inlet installation does not pretend stock was spent", brokenPorts.held, false)
local emptySave = {}
local emptyXML = {
    setValue = function(_, key, value) emptySave[key] = value end,
    getValue = function(_, key, default)
        if emptySave[key] ~= nil then return emptySave[key] end
        return default
    end,
}
SFBlendMixer.saveToXMLFile(noInlet.mixer, emptyXML, saveKey)
T.eq("unavailable inlet does not persist a transaction hold", emptySave[saveKey .. "#held"], nil)
local repaired = fixture(a, b)
preparePorts(repaired)
clone = normalClone
local repairedPorts = useSpecialization(repaired, { key = "vehicles.vehicle(0)", xmlFile = emptyXML })
T.eq("repair and reload restore the equipment state", repairedPorts.unavailable, false)
T.eq("repaired mixer reload has no fabricated transaction hold", repairedPorts.held, false)
T.eq("unavailable inlet never moved either input", #noInlet.history, 0)
