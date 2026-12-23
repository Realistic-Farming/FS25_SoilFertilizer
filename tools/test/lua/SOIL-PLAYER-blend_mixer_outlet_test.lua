--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/SoilBlendMixer.lua, src/specializations/SFBlendMixer.lua
--!text: modDesc.xml, objects/blendMixer/blendMixer.xml, translations/translation_en.xml, src/specializations/SFBlendMixer.lua

-- Recovery outlet for a held mixer. The vehicles and the output trigger below
-- are ports of the shipped FS25 FillUnit and FillTrigger code, so the
-- specialization is exercised through the same calls the game makes.
local function section(name, fn)
    local ok, err = pcall(fn)
    T.ok(name .. " runs to completion", ok, tostring(err))
end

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
FillType, ToolType = { UNKNOWN = 0 }, { UNDEFINED = 0, TRIGGER = 9 }
FarmManager.SPECTATOR_FARM_ID = 15
g_server = {}
bit32 = bit32 or { band = function(left, right) return left == right and left or 0 end }

local registry, nodes, players, contractors, forcedAccess = {}, {}, {}, {}, {}
local mission

-- FillTrigger (triggers/FillTrigger.lua): the object a mixer outlet really owns.
local FillTrigger_mt = {}
FillTrigger_mt.__index = FillTrigger_mt
local function newTrigger(source, fillUnitIndex, litersPerSecond)
    return setmetatable({ sourceObject = source, vehiclesTriggerCount = {}, vehicleToFillUnitIndices = {},
        fillUnitIndex = fillUnitIndex, fillLitersPerSecond = litersPerSecond, isEnabled = true }, FillTrigger_mt)
end
function FillTrigger_mt:getCurrentFillType()
    return self.sourceObject:getFillUnitFillType(self.fillUnitIndex)
end
function FillTrigger_mt:getIsActivatable(vehicle)
    return self.sourceObject:getFillUnitFillLevel(self.fillUnitIndex) > 0
        and mission.accessHandler:canFarmAccess(vehicle:getActiveFarm(), self.sourceObject)
end
function FillTrigger_mt:fillVehicle(vehicle, delta, dt)
    delta = math.min(delta, self.fillLitersPerSecond * 0.001 * dt)
    local farmId = vehicle:getActiveFarm()
    local level = self.sourceObject:getFillUnitFillLevel(self.fillUnitIndex)
    if level > 0 and mission.accessHandler:canFarmAccess(farmId, self.sourceObject) then
        delta = math.min(delta, level)
        if delta <= 0 then return 0 end
        local fillType = self:getCurrentFillType()
        local fillUnitIndex
        for _, index in pairs(self.vehicleToFillUnitIndices[vehicle] or {}) do
            if vehicle:getFillUnitCanBeFilled(index, fillType) then fillUnitIndex = index break end
        end
        if fillUnitIndex == nil then return 0 end
        delta = vehicle:addFillUnitFillLevel(farmId, fillUnitIndex, delta, fillType, ToolType.TRIGGER, nil)
        if delta > 0 then
            self.sourceObject:addFillUnitFillLevel(farmId, self.fillUnitIndex, -delta, fillType, ToolType.TRIGGER, nil)
            return delta
        end
        return delta
    end
    return 0
end
function FillTrigger_mt:fillTriggerCallback(_, otherId, onEnter, onLeave)
    if not (self.isEnabled and (onEnter or onLeave)) then return end
    local vehicle = mission:getNodeObject(otherId)
    if vehicle == nil or vehicle.addFillUnitTrigger == nil or vehicle == self or vehicle == self.sourceObject then return end
    local count = self.vehiclesTriggerCount[vehicle] or 0
    if onEnter then
        local fillType = self:getCurrentFillType()
        local fillUnitIndex = vehicle:getFillUnitIndexFromNode(otherId)
        if fillUnitIndex ~= nil and not vehicle:getFillUnitCanBeFilled(fillUnitIndex, fillType) then fillUnitIndex = nil end
        if fillUnitIndex ~= nil then
            self.vehiclesTriggerCount[vehicle] = count + 1
            self.vehicleToFillUnitIndices[vehicle] = self.vehicleToFillUnitIndices[vehicle] or {}
            self.vehicleToFillUnitIndices[vehicle][otherId] = fillUnitIndex
            if count == 0 then vehicle:addFillUnitTrigger(self, fillType, fillUnitIndex) end
        end
    else
        self.vehiclesTriggerCount[vehicle] = count - 1
        if self.vehicleToFillUnitIndices[vehicle] ~= nil then
            self.vehicleToFillUnitIndices[vehicle][otherId] = nil
            if next(self.vehicleToFillUnitIndices[vehicle]) == nil then self.vehicleToFillUnitIndices[vehicle] = nil end
        end
        if count <= 1 then
            self.vehiclesTriggerCount[vehicle] = nil
            vehicle:removeFillUnitTrigger(self)
        end
    end
end

-- Vehicle: the FillUnit behaviour a mixer, a trailer or a bowser relies on.
local Vehicle = {}
Vehicle.__index = Vehicle
local serial = 0
local function newVehicle(cfg)
    serial = serial + 1
    local v = setmetatable({ isServer = cfg.isServer ~= false, rootNode = cfg.rootNode or 2, units = {}, history = {},
        triggers = {}, uniqueId = cfg.id or ("vehicle-" .. serial), owner = cfg.owner or 1, activeFarm = cfg.activeFarm,
        changeThreshold = 0.05, nodeToUnit = {}, maxComponentMass = cfg.maxMass or 101, precalculatedMass = 0 }, Vehicle)
    v.components = { { node = 2, defaultMass = 0.1 } }
    for index, spec in ipairs(cfg.units) do
        v.units[index] = { type = spec.type or 0, level = spec.level or 0, capacity = spec.capacity,
            accepts = spec.accepts, fillMassNode = 2, updateMass = true }
        if spec.node then v.nodeToUnit[spec.node] = index end
    end
    v.spec_fillUnit = { fillUnits = v.units, fillTrigger = { isFilling = false } }
    v:updateMass()
    return v
end
function Vehicle:getUniqueId() return self.uniqueId end
function Vehicle:getOwnerFarmId() return self.owner end
function Vehicle:getActiveFarm() return self.activeFarm or self.owner end
function Vehicle:getIsFillAllowedFromFarm() return true end
function Vehicle:getFillUnitFillType(i) return self.units[i].type end
function Vehicle:getFillUnitFillLevel(i) return self.units[i].level end
function Vehicle:getFillUnitCapacity(i) return self.units[i].capacity end
function Vehicle:getAdditionalComponentMass()
    local mass = 0
    for _, unit in ipairs(self.units) do
        local fill = fillByIndex[unit.type]
        if fill then mass = mass + unit.level * fill.massPerLiter end
    end
    return mass
end
function Vehicle:updateMass()
    self.serverMass = math.min(self.maxComponentMass - self.precalculatedMass,
        self.components[1].defaultMass + self:getAdditionalComponentMass())
end
function Vehicle:getAvailableComponentMass()
    return math.max(0, self.maxComponentMass - self.precalculatedMass - self.serverMass)
end
function Vehicle:getFillUnitFreeCapacity(i)
    if self:getAvailableComponentMass() <= 0.001 then return 0 end
    return self.units[i].capacity - self.units[i].level
end
function Vehicle:getFillUnitSupportsFillType(i, fill)
    local accepts = self.units[i].accepts
    return fill ~= nil and fill ~= FillType.UNKNOWN and (accepts == nil or accepts[fill] == true)
end
function Vehicle:getFillUnitSupportsToolTypeAndFillType(i, _, fill) return self:getFillUnitSupportsFillType(i, fill) end
function Vehicle:getFillUnitAllowsFillType(i, fill)
    local unit = self.units[i]
    if not self:getFillUnitSupportsFillType(i, fill) then return false end
    return unit.type == fill or unit.level / math.max(unit.capacity, 0.0001) <= self.changeThreshold
end
function Vehicle:getFillUnitCanBeFilled(i, fill)
    return self:getFillUnitAllowsFillType(i, fill) and self:getFillUnitFreeCapacity(i, fill) > 0
end
function Vehicle:getFillUnitIndexFromNode(node) return self.nodeToUnit[node] end
function Vehicle:addFillUnitFillLevel(farm, i, delta, fill, tool)
    local unit = self.units[i]
    self.history[#self.history + 1] = { farm = farm, i = i, delta = delta, fill = fill }
    if unit == nil then return 0 end
    if delta < 0 and not mission.accessHandler:canFarmAccess(farm, self, true) then return 0 end
    if delta > 0 and self:getAvailableComponentMass() <= 0.001 then return 0 end
    if not self:getFillUnitSupportsToolTypeAndFillType(i, tool, fill) then return 0 end
    if delta > 0 and mission.missionInfo.trailerFillLimit then
        delta = math.min(delta, self:getAvailableComponentMass() / fillByIndex[fill].massPerLiter)
    end
    local before = unit.level
    if unit.type ~= fill then
        if delta <= 0 or not self:getFillUnitAllowsFillType(i, fill) then return 0 end
        before, unit.level, unit.type = 0, 0, fill
    end
    unit.level = math.max(0, math.min(unit.capacity, before + delta))
    if unit.level < 0.00001 then unit.level, unit.type = 0, FillType.UNKNOWN else unit.type = fill end
    self:updateMass()
    return unit.level - before
end
function Vehicle:addFillUnitTrigger(trigger) self.triggers[#self.triggers + 1] = trigger end
function Vehicle:removeFillUnitTrigger(trigger)
    for index = #self.triggers, 1, -1 do
        if self.triggers[index] == trigger then table.remove(self.triggers, index) end
    end
    if self.spec_fillUnit.fillTrigger.currentTrigger == trigger then self:setFillUnitIsFilling(false) end
end
function Vehicle:setFillUnitIsFilling(state)
    local fillTrigger = self.spec_fillUnit.fillTrigger
    fillTrigger.isFilling, fillTrigger.currentTrigger = false, nil
    if not state then return end
    for _, trigger in ipairs(self.triggers) do
        if trigger:getIsActivatable(self) then
            fillTrigger.isFilling, fillTrigger.currentTrigger = true, trigger
            return
        end
    end
end
function Vehicle:onUpdateTick(dt)
    local fillTrigger = self.spec_fillUnit.fillTrigger
    if fillTrigger.isFilling then
        local delta = fillTrigger.currentTrigger:fillVehicle(self, 1000 * dt * 0.001, dt)
        if delta <= 0 then self:setFillUnitIsFilling(false) end
    end
end

local pair0 = SoilBlends.getPartners(SoilBlends.ORDER[1])
local a, b, blendName = pair0[1], pair0[2], SoilBlends.ORDER[1]
local aIndex, bIndex, blendIndex = fillByName[a].index, fillByName[b].index, fillByName[blendName].index

local function newMission()
    local m = { missionInfo = { trailerFillLimit = true } }
    m.playerSystem = { getPlayerByConnection = function(_, peer) return players[peer] end }
    m.vehicleSystem = { getVehicleByUniqueId = function(_, id) return registry[id] end }
    m.accessHandler = { canFarmAccess = function(_, farm, subject, requiresOwnership)
        if subject == nil then return false end
        if forcedAccess[subject] ~= nil then return forcedAccess[subject] end
        local owner = subject:getOwnerFarmId()
        if farm == owner then return true end
        if requiresOwnership then return false end
        return contractors[farm] ~= nil and contractors[farm][owner] == true
    end }
    m.getNodeObject = function(_, node) return nodes[node] end
    return m
end

local specName = "spec_FS25_SoilFertilizer.sfBlendMixer"
local saveKey = "vehicles.vehicle(0).FS25_SoilFertilizer.sfBlendMixer"
local function useSpecialization(w, savegame)
    local m = w.mixer
    m[specName] = {}
    m.getNextDirtyFlag = function() return 4 end
    m.raiseDirtyFlags = function(self, mask) self.dirtyMask = mask end
    SFBlendMixer.onPostLoad(m, savegame)
    return m[specName]
end

local function makeWorld(opts)
    opts = opts or {}
    registry, nodes, players, contractors, forcedAccess = {}, {}, {}, {}, {}
    mission = newMission()
    g_currentMission = mission
    getWorldTranslation = function(node) return node, 0, 0 end
    local connection = {}
    local player = { farmId = 1, rootNode = 1, getIsInVehicle = function() return false end }
    players[connection] = player
    g_localPlayer = player
    local mixer = newVehicle({ id = "mixer-1", rootNode = 2, isServer = not opts.client, units = {
        { type = opts.aFill or aIndex, level = opts.a or 700, capacity = 1000 },
        { type = opts.bFill or bIndex, level = opts.b or 500, capacity = 1000 },
        { type = 0, level = 0, capacity = 2000 } } })
    if opts.extraUnit then mixer.units[4] = {} end
    registry["mixer-1"] = mixer
    mixer.spec_fillTriggerVehicle = { fillUnitIndex = 3, litersPerSecond = 150, fillTrigger = newTrigger(mixer, 3, 150) }
    if opts.noTrigger == "spec" then mixer.spec_fillTriggerVehicle = nil
    elseif opts.noTrigger == "trigger" then mixer.spec_fillTriggerVehicle.fillTrigger = nil
    elseif opts.noTrigger == "methods" then
        mixer.spec_fillTriggerVehicle.fillTrigger = { isFilling = false, fillUnitIndex = 3 }
    elseif opts.noTrigger == "unit" then mixer.spec_fillTriggerVehicle.fillTrigger = newTrigger(mixer, 2, 150) end
    local outletSpec = mixer.spec_fillTriggerVehicle
    local w = { mixer = mixer, connection = connection, player = player, units = mixer.units, replies = {},
        trigger = outletSpec and outletSpec.fillTrigger }
    if opts.interaction then
        mixer.isClient = true
        mission.activatableObjectsSystem = { addActivatable = function(_, item)
            w.interaction = item
            w.registeredActivateText = item.activateText
        end, removeActivatable = function() end }
    end
    connection.getIsServer = function() return false end
    connection.sendEvent = function(_, event) w.replies[#w.replies + 1] = event end
    w.token = SoilBlendMixer.bind(mixer)
    w.spec = useSpecialization(w, opts.savegame)
    return w
end

-- A mix whose last transfer fails: "blocked" never credits the output, "half"
-- credits only half of it. Either leaves a real held mixer.
local function mixHold(w, how)
    local m = w.mixer
    if how == "blocked" then
        m.getFillUnitFreeCapacity = function() return 0 end
    elseif how == "half" then
        m.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
            if i == 3 then delta = delta / 2 end
            return Vehicle.addFillUnitFillLevel(self, farm, i, delta, fill, tool, pos)
        end
    end
    local result, reason = SFBlendMixer.sfRunBlendMix(m, w.connection)
    m.getFillUnitFreeCapacity, m.addFillUnitFillLevel = nil, nil
    return result, reason
end

local nextNode = 100
local function trailer(opts)
    opts = opts or {}
    nextNode = nextNode + 1
    local specs = opts.units or { { level = opts.level, type = opts.type, capacity = opts.capacity,
        accepts = opts.accepts, enter = true } }
    local units = {}
    for index, spec in ipairs(specs) do
        units[index] = { level = spec.level or 0, type = spec.type or 0, capacity = spec.capacity or 5000,
            accepts = spec.accepts, node = spec.enter and nextNode or nil }
    end
    local v = newVehicle({ id = opts.id or ("trailer-" .. nextNode), owner = opts.owner or 1,
        activeFarm = opts.activeFarm, maxMass = opts.maxMass, rootNode = opts.rootNode,
        isServer = opts.isServer, units = units })
    v.node = nextNode
    nodes[nextNode] = v
    if not opts.unregistered then registry[v.uniqueId] = v end
    return v
end
local function enter(w, v) w.trigger:fillTriggerCallback(0, v.node, true, false) end
local function leave(w, v) w.trigger:fillTriggerCallback(0, v.node, false, true) end
local function pump(v, maxTicks)
    local level = v.units[1].level
    v:setFillUnitIsFilling(true)
    local ticks = 0
    while v.spec_fillUnit.fillTrigger.isFilling and ticks < (maxTicks or 50) do
        v:onUpdateTick(1000)
        ticks = ticks + 1
    end
    v:setFillUnitIsFilling(false)
    return v.units[1].level - level, ticks
end
local function drain(w, opts)
    local v = trailer(opts)
    enter(w, v)
    return v, pump(v)
end
local function stock(w) return { w.units[1].level, w.units[2].level, w.units[3].level } end
local function nativeWrites(w) return #w.mixer.history end

-- Fixture controls: the port behaves like the shipped code, hazards included.
section("fixture controls", function()
    local w = makeWorld()
    w.units[3].type, w.units[3].level = blendIndex, 300
    local free = trailer()
    enter(w, free)
    T.eq("control: a native output trigger serves slot 3 to a farm trailer", select(1, pump(free)), 300)
    T.eq("control: the served stock leaves the output", w.units[3].level, 0)
    local stale = makeWorld()
    stale.units[3].type, stale.units[3].level = blendIndex, 300
    local other = trailer({ level = 100, type = bIndex, capacity = 100000 })
    enter(stale, other)
    pump(other)
    T.eq("control: the native fill silently replaces a small residue of another product", other.units[1].type, blendIndex)
    T.eq("control: the erased residue is gone and not reported", other.units[1].level, 300)
    local capped = makeWorld()
    capped.units[3].type, capped.units[3].level = blendIndex, 300
    local small = trailer({ capacity = 10.5 })
    enter(capped, small)
    T.near("control: native capacity clamps the credit", pump(small), 10.5, 1e-9)
    T.near("control: native debits exactly the credited amount", capped.units[3].level, 289.5, 1e-9)
end)

local function outlet(w)
    if SoilBlendMixer.outletState == nil then return nil end
    local held, faulted, busy = SoilBlendMixer.outletState(w.token)
    return { held = held, faulted = faulted, busy = busy }
end
local function served(w) return SoilBlendMixer.servedUnit and SoilBlendMixer.servedUnit(w.mixer) end

section("not held: the outlet is the native output outlet", function()
    local w = makeWorld()
    local state = outlet(w) or {}
    T.eq("a healthy mixer is not held", state.held, false)
    T.eq("a healthy mixer is not faulted", state.faulted, false)
    T.eq("a healthy mixer is not busy", state.busy, false)
    w.units[3].type, w.units[3].level = blendIndex, 300
    local v, got = drain(w)
    T.near("not held: the outlet serves exactly the output", got, 300, 1e-9)
    T.eq("not held: input A is never offered", w.units[1].level, 700)
    T.eq("not held: input B is never offered", w.units[2].level, 500)
    T.eq("not held: the trigger target is the output", w.trigger.fillUnitIndex, 3)
    T.eq("not held: no recovery record exists", SoilBlendMixer.status(w.token).ledger, nil)
    local empty = makeWorld()
    local _, leaked = drain(empty)
    T.eq("not held, empty output: the inputs do not leak", leaked, 0)
    T.eq("not held, empty output: nothing is written", nativeWrites(empty), 0)
    local contract = makeWorld()
    contractors[2] = { [1] = true }
    contract.units[3].type, contract.units[3].level = blendIndex, 300
    local _, shared = drain(contract, { owner = 2 })
    local control = makeWorld()
    contractors[2] = { [1] = true }
    control.units[3].type, control.units[3].level = blendIndex, 300
    control.trigger = newTrigger(control.mixer, 3, 150)
    local _, nativeShared = drain(control, { owner = 2 })
    T.ok("control: the untouched native outlet served the contracting farm", nativeShared > 0)
    T.near("not held: a contracting farm is served exactly as the native outlet does", shared, nativeShared, 1e-9)
    T.near("not held: the output is left exactly as the native outlet leaves it",
        contract.units[3].level, control.units[3].level, 1e-9)
end)

section("held mixer serves output, then A, then B", function()
    local w = makeWorld()
    local result, reason = mixHold(w, "half")
    T.eq("setup: the half-credited output leaves the mixer held", reason, "MIXER_PARTIAL_TRANSFER")
    T.near("setup: input A residue", w.units[1].level, 200, 1e-9)
    T.near("setup: input B drained", w.units[2].level, 0, 1e-9)
    T.near("setup: output holds half the blend", w.units[3].level, 500, 1e-9)
    T.eq("the output is served first", served(w), 3)
    local state = outlet(w) or {}
    T.eq("a held mixer reports held", state.held, true)
    T.eq("an unfaulted held mixer is not faulted", state.faulted, false)
    local t1, got1 = drain(w)
    T.near("the output stock is recovered", got1, 500, 1e-9)
    T.eq("the recipient carries the blend", t1.units[1].type, blendIndex)
    T.near("the output is emptied by the recovery", w.units[3].level, 0, 1e-9)
    T.eq("the trigger target is restored after each fill", w.trigger.fillUnitIndex, 3)
    T.eq("input A is served once the output is empty", served(w), 1)
    local again = pump(t1)
    T.eq("a recipient already holding the blend takes nothing else", again, 0)
    T.eq("a plain refusal is not a fault", SoilBlendMixer.status(w.token).fault, nil)
    T.near("a refusal leaves input A alone", w.units[1].level, 200, 1e-9)
    local t2, got2 = drain(w)
    T.near("input A is recovered into its own recipient", got2, 200, 1e-9)
    T.eq("the recipient carries the original product", t2.units[1].type, aIndex)
    T.eq("input B is empty so nothing is served", served(w), nil)
    local _, got3 = drain(w)
    T.eq("an empty mixer serves nothing", got3, 0)
    local status = SoilBlendMixer.status(w.token)
    T.ok("the recovery record exists", status.ledger ~= nil)
    local ledger = status.ledger or { {}, {}, {} }
    T.near("the record holds the recovered output", ledger[3].litres, 500, 1e-9)
    T.eq("the record names the recovered blend", ledger[3].fill, blendIndex)
    T.near("the record holds the recovered input A", ledger[1].litres, 200, 1e-9)
    T.eq("the record names the original product", ledger[1].fill, aIndex)
    T.eq("input B has nothing recovered", ledger[2].litres, 0)
    T.eq("clean transfers carry no uncertainty", ledger[3].uncertain == true or ledger[1].uncertain == true, false)
    T.eq("recovery alone does not release the hold", status.held, true)
    T.eq("the baseline is kept for the later release", status.before ~= nil, true)
    local order = makeWorld()
    mixHold(order, "blocked")
    T.eq("with the output empty the first filled input is served", served(order), 1)
    order.units[1].level = 0
    order.units[2].type, order.units[2].level = bIndex, 40
    T.eq("input B is served last", served(order), 2)
end)

section("equal, fractional and tiny measured quantities", function()
    local cases = {
        { name = "equal", a = 700, b = 500 },
        { name = "fractional", a = 700.123456, b = 500.654321 },
        { name = "tiny", a = 0.00005, b = 0.00003 },
    }
    for _, case in ipairs(cases) do
        local w = makeWorld({ a = case.a, b = case.b })
        mixHold(w, "half")
        local left = stock(w)
        local t1, got1 = drain(w)
        local t2, got2 = drain(w)
        T.near(case.name .. ": output recovered as measured", got1, left[3], 1e-12)
        T.near(case.name .. ": input A recovered as measured", got2, left[1], 1e-12)
        T.near(case.name .. ": the recipient holds the measured output", t1.units[1].level, left[3], 1e-12)
        T.eq(case.name .. ": the mixer is drained exactly", w.units[3].level + w.units[1].level, 0)
        local ledger = (SoilBlendMixer.status(w.token).ledger or { {}, {}, {} })
        T.near(case.name .. ": the record equals the output transfer", ledger[3].litres, left[3], 1e-12)
        T.near(case.name .. ": the record equals the input transfer", ledger[1].litres, left[1], 1e-12)
        T.eq(case.name .. ": every move is a clean transfer", ledger[3].uncertain == true, false)
    end
    local fractional = makeWorld({ a = 700.123456, b = 500.654321 })
    mixHold(fractional, "half")
    T.near("a non-round residue is carried through the hold", fractional.units[1].level, 199.469135, 1e-9)
    T.near("a non-round blend stays unrounded", fractional.units[3].level, 500.654321, 1e-9)
end)

section("incompatible recipients", function()
    local w = makeWorld()
    mixHold(w, "half")
    local before, writes = stock(w), nativeWrites(w)
    local wrong = trailer({ accepts = { [bIndex] = true } })
    enter(w, wrong)
    T.eq("a trailer that cannot take the served product is never registered",
        w.trigger.vehicleToFillUnitIndices[wrong], nil)
    T.eq("an unregistered recipient receives nothing", (pump(wrong)), 0)
    T.eq("an unregistered recipient causes no mixer write", nativeWrites(w), writes)
    T.eq("an unregistered recipient receives no write", #wrong.history, 0)
    local diluted = trailer({ level = 100, type = bIndex, capacity = 100000 })
    enter(w, diluted)
    T.ok("control: the native trigger registers a mostly empty tank of another product",
        w.trigger.vehicleToFillUnitIndices[diluted] ~= nil)
    T.eq("the other product is not erased by the blend", (pump(diluted)), 0)
    T.eq("the diluted tank keeps its own product", diluted.units[1].type, bIndex)
    T.near("the diluted tank keeps its own litres", diluted.units[1].level, 100, 1e-12)
    T.eq("the diluted tank received no native write", #diluted.history, 0)
    T.eq("the refusal moved no mixer stock", nativeWrites(w), writes)
    local calls = 0
    local credit, why = SoilBlendMixer.recover(w.token, diluted, function() calls = calls + 1 return 0 end)
    T.eq("the refusal returns no credit", credit, 0)
    T.eq("the refusal names the product conflict", why, "MIXER_RECIPIENT_PRODUCT")
    T.eq("a refused recipient never reaches the native transfer", calls, 0)
    local noGetter = SoilBlendMixer.recover(w.token, { isServer = true }, function() calls = calls + 1 return 0 end)
    T.eq("a table that is not a vehicle is refused", noGetter, 0)
    T.eq("no refused call reaches the transfer", calls, 0)
    T.eq("a refusal is not a fault", SoilBlendMixer.status(w.token).fault, nil)
    T.eq("a refusal writes no recovery record", SoilBlendMixer.status(w.token).ledger, nil)
    local after = stock(w)
    T.eq("a refusal leaves the mixer stock", after[1] + after[2] + after[3], before[1] + before[2] + before[3])
end)

section("capacity and mass refusals", function()
    local w = makeWorld()
    mixHold(w, "half")
    local writes = nativeWrites(w)
    local full = trailer({ level = 100, type = blendIndex, capacity = 100 })
    enter(w, full)
    T.eq("a full recipient is not registered", w.trigger.vehicleToFillUnitIndices[full], nil)
    T.eq("a full recipient receives nothing", (pump(full)), 0)
    T.eq("a full recipient causes no mixer write", nativeWrites(w), writes)
    local small, got = drain(w, { capacity = 10.5 })
    T.near("free capacity limits the credit to the exact litres", got, 10.5, 1e-9)
    T.near("the mixer is debited exactly the credit", w.units[3].level, 489.5, 1e-9)
    T.eq("a capacity limit is not a fault", SoilBlendMixer.status(w.token).fault, nil)
    local heavy, gotMass = drain(w, { maxMass = 0.1 + 0.02525 })
    T.near("the weight limit allows exactly its headroom", gotMass, 25.25, 1e-9)
    T.near("the mixer is debited the mass-limited credit", w.units[3].level, 489.5 - 25.25, 1e-9)
    local limit, gotNone = drain(w, { maxMass = 0.1 })
    T.eq("a recipient at its weight limit receives nothing", gotNone, 0)
    T.eq("a recipient at its weight limit gets no write", #limit.history, 0)
    local ledger = (SoilBlendMixer.status(w.token).ledger or { {}, {}, {} })
    T.near("the record counts both measured partial transfers", ledger[3].litres, 10.5 + 25.25, 1e-9)
    T.eq("limit refusals leave no uncertainty", ledger[3].uncertain == true, false)
    T.eq("the mixer remains held", SoilBlendMixer.status(w.token).held, true)
end)

local function answer(w)
    return w.replies[#w.replies] and w.replies[#w.replies].result
end

-- Each case forces a different kind of untrustworthy native transfer.
local faults = {
    nodebit = { reason = "MIXER_PARTIAL_TRANSFER", out = 500, rec = 150, litres = 0, surplus = 150 },
    halfcredit = { reason = "MIXER_PARTIAL_TRANSFER", out = 350, rec = 75, litres = 150, surplus = -75 },
    errorafter = { reason = "MIXER_CALLBACK_FAILED", out = 500, rec = 150, litres = 0, surplus = 150 },
    errorbefore = { reason = "MIXER_CALLBACK_FAILED", out = 500, rec = 0 },
    unreadable = { reason = "MIXER_STOCK_UNVERIFIED", out = 350, rec = 150, unverified = true },
    otherslot = { reason = "MIXER_STOCK_CHANGED", out = 350, rec = 150, litres = 150, surplus = 0 },
}
local function inject(w, rec, kind)
    local mixer = w.mixer
    if kind == "nodebit" then
        mixer.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
            if i == 3 and delta < 0 then return 0 end
            return Vehicle.addFillUnitFillLevel(self, farm, i, delta, fill, tool, pos)
        end
    elseif kind == "otherslot" then
        mixer.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
            if i == 3 and delta < 0 then Vehicle.addFillUnitFillLevel(self, farm, 1, -1, aIndex, tool, pos) end
            return Vehicle.addFillUnitFillLevel(self, farm, i, delta, fill, tool, pos)
        end
    elseif kind == "halfcredit" then
        rec.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
            Vehicle.addFillUnitFillLevel(self, farm, i, delta / 2, fill, tool, pos)
            return delta
        end
    elseif kind == "errorafter" then
        rec.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
            Vehicle.addFillUnitFillLevel(self, farm, i, delta, fill, tool, pos)
            error("native failure after the credit")
        end
    elseif kind == "errorbefore" then
        rec.addFillUnitFillLevel = function() error("native failure before any change") end
    elseif kind == "unreadable" then
        rec.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
            local applied = Vehicle.addFillUnitFillLevel(self, farm, i, delta, fill, tool, pos)
            w.blind = true
            return applied
        end
        mixer.getFillUnitFillLevel = function(self, i)
            if w.blind then return nil end
            return Vehicle.getFillUnitFillLevel(self, i)
        end
    elseif kind == "unreadablerec" then
        rec.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
            local applied = Vehicle.addFillUnitFillLevel(self, farm, i, delta, fill, tool, pos)
            w.blind = true
            return applied
        end
        rec.getFillUnitFillLevel = function(self, i)
            if w.blind then error("recipient unreadable") end
            return Vehicle.getFillUnitFillLevel(self, i)
        end
    end
end
local function heal(w, rec)
    w.mixer.addFillUnitFillLevel, w.mixer.getFillUnitFillLevel, rec.addFillUnitFillLevel = nil, nil, nil
    rec.getFillUnitFillLevel = nil
    w.blind = false
end

section("uncertain partial transfers", function()
    for _, kind in ipairs({ "nodebit", "halfcredit", "errorafter", "errorbefore", "unreadable", "otherslot" }) do
        local want = faults[kind]
        local w = makeWorld()
        mixHold(w, "half")
        local rec = trailer()
        enter(w, rec)
        inject(w, rec, kind)
        local credit = pump(rec)
        local status = SoilBlendMixer.status(w.token)
        T.eq(kind .. ": the native fill is stopped", credit == 0 or credit == want.rec, true)
        T.near(kind .. ": the recipient holds only what it measurably received", rec.units[1].level, want.rec, 1e-9)
        T.near(kind .. ": the mixer output is what the native code left", w.units[3].level, want.out, 1e-9)
        T.eq(kind .. ": the fault is named", status.fault, want.reason)
        T.eq(kind .. ": the mixer stays held", status.held, true)
        local state = outlet(w) or {}
        T.eq(kind .. ": the outlet reports the fault", state.faulted, true)
        T.eq(kind .. ": the outlet is closed", w.trigger:getIsActivatable(rec), false)
        local ledger = status.ledger
        if want.litres ~= nil then
            T.ok(kind .. ": the measured transfer is recorded", ledger ~= nil)
            ledger = ledger or { {}, {}, {} }
            T.near(kind .. ": recorded litres are the measured debit", ledger[3].litres, want.litres, 1e-9)
            T.near(kind .. ": the unexplained difference is recorded", ledger[3].surplus, want.surplus, 1e-9)
            T.eq(kind .. ": the record is uncertain", ledger[3].uncertain, true)
        elseif want.unverified then
            T.eq(kind .. ": the unreadable result is recorded as unverified", ledger and ledger[3].unverified, true)
            T.eq(kind .. ": the unreadable result is uncertain", ledger and ledger[3].uncertain, true)
        else
            T.eq(kind .. ": a failure that changed nothing records no quantity", ledger, nil)
        end
        local writes, recWrites = nativeWrites(w), #rec.history
        T.eq(kind .. ": a fault does not repeat the move", pump(rec), 0)
        T.eq(kind .. ": no repeat writes the mixer", nativeWrites(w), writes)
        T.eq(kind .. ": no repeat writes the recipient", #rec.history, recWrites)
        if kind == "unreadable" then
            SFBlendMixer.respond(w.mixer, w.connection, true)
            T.eq("unreadable: a blind inspection cannot acknowledge the fault",
                SoilBlendMixer.status(w.token).fault, "MIXER_STOCK_UNVERIFIED")
        end
        heal(w, rec)
        SFBlendMixer.respond(w.mixer, w.connection, true)
        T.eq(kind .. ": a successful inspection acknowledges the fault", SoilBlendMixer.status(w.token).fault, nil)
        T.eq(kind .. ": the inspection reports the acknowledgement", answer(w) and answer(w).faultAcknowledged, true)
        T.eq(kind .. ": the mixer stays held after acknowledgement", SoilBlendMixer.status(w.token).held, true)
        local remaining = w.units[3].level
        local moved = pump(rec)
        T.near(kind .. ": recovery then continues from measured stock", moved, remaining, 1e-9)
        T.near(kind .. ": the output is drained after acknowledgement", w.units[3].level, 0, 1e-9)
        local after = SoilBlendMixer.status(w.token).ledger
        if want.litres ~= nil or want.unverified then
            T.eq(kind .. ": the earlier uncertainty is not erased", after and after[3].uncertain, true)
        end
    end
end)

section("foreign and unknown recipients", function()
    local w = makeWorld()
    mixHold(w, "half")
    contractors[2] = { [1] = true }
    local writes = nativeWrites(w)
    local cases = {
        { name = "a contracting farm's trailer", opts = { owner = 2 }, closed = true },
        { name = "a farm-1 trailer driven by farm 2", opts = { owner = 1, activeFarm = 2 }, closed = true },
        { name = "a farm-2 trailer driven by farm 1", opts = { owner = 2, activeFarm = 1 }, closed = true },
        { name = "a spectator-owned trailer", opts = { owner = FarmManager.SPECTATOR_FARM_ID }, closed = true },
        { name = "a trailer the vehicle registry does not know", opts = { unregistered = true } },
    }
    for _, case in ipairs(cases) do
        local v = trailer(case.opts)
        enter(w, v)
        if case.closed then
            T.eq(case.name .. " cannot activate the outlet", w.trigger:getIsActivatable(v), false)
        end
        T.eq(case.name .. " is refused by the transfer itself", w.trigger:fillVehicle(v, 100, 1000), 0)
        T.eq(case.name .. " receives nothing", (pump(v)), 0)
        T.eq(case.name .. " receives no write", #v.history, 0)
        T.eq(case.name .. " causes no mixer write", nativeWrites(w), writes)
    end
    local calls = 0
    local own = SoilBlendMixer.recover(w.token, w.mixer, function() calls = calls + 1 return 0 end)
    T.eq("the mixer is never its own recipient", own, 0)
    T.eq("a mixer recipient never reaches the transfer", calls, 0)
    T.eq("refusals are not faults", SoilBlendMixer.status(w.token).fault, nil)
    T.eq("refusals leave the stock held", stock(w)[3], 500)
    local same, got = drain(w)
    T.near("control: the owning farm's trailer is served", got, 500, 1e-9)
end)

section("concurrent and re-entrant use", function()
    local w = makeWorld()
    mixHold(w, "blocked")
    local rec, rival = trailer(), trailer()
    enter(w, rec)
    enter(w, rival)
    local before = SoilBlendMixer.status(w.token)
    local seen = {}
    local native = Vehicle.addFillUnitFillLevel
    rec.addFillUnitFillLevel = function(self, farm, i, delta, fill, tool, pos)
        if not seen.done then
            seen.done = true
            seen.mix = { SoilBlendMixer.mix(w.token, w.connection) }
            seen.verify = { SoilBlendMixer.verifyRepair(w.token, w.connection) }
            seen.inspect = { SoilBlendMixer.inspect(w.token, w.connection) }
            seen.reconcile = { SoilBlendMixer.reconcile(w.token, w.connection) }
            seen.recover = { SoilBlendMixer.recover(w.token, rival, function() seen.nested = true return 0 end) }
            seen.restore = SoilBlendMixer.restoreHold(w.token, "MIXER_PARTIAL_TRANSFER", before.before, before.after)
            seen.state = outlet(w)
            seen.activatable = w.trigger:getIsActivatable(rival)
            seen.rivalFill = w.trigger:fillVehicle(rival, 100, 1000)
            local aLevel, bType, bLevel = w.units[1].level, w.units[2].type, w.units[2].level
            w.units[1].level, w.units[2].type, w.units[2].level = 0, bIndex, 50
            seen.fillType, seen.unit = w.trigger:getCurrentFillType(), w.trigger.fillUnitIndex
            w.units[1].level, w.units[2].type, w.units[2].level = aLevel, bType, bLevel
            SFBlendMixer.respond(w.mixer, w.connection, true)
            seen.faultedDuring, seen.dirtyDuring = w.spec.faulted, w.mixer.dirtyMask
        end
        return native(self, farm, i, delta, fill, tool, pos)
    end
    w.mixer.dirtyMask = nil
    local credit = pump(rec)
    T.near("the outer recovery completes", credit, 200, 1e-9)
    T.eq("a mix during recovery is busy", seen.mix[2], "BUSY")
    T.eq("a repair check during recovery is busy", seen.verify[2], "BUSY")
    T.eq("an inspection during recovery is busy", seen.inspect[2], "BUSY")
    T.eq("a release during recovery is busy", seen.reconcile[2], "BUSY")
    T.eq("a second recovery during recovery is busy", seen.recover[2], "BUSY")
    T.eq("the busy recovery never reaches its transfer", seen.nested, nil)
    T.eq("a hold cannot be replaced during recovery", seen.restore, false)
    T.eq("the outlet reports busy", seen.state and seen.state.busy, true)
    T.eq("a rival cannot activate during recovery", seen.activatable, false)
    T.eq("a rival cannot draw during recovery", seen.rivalFill, 0)
    T.eq("the busy trigger keeps its chosen product", seen.fillType, aIndex)
    T.eq("the busy trigger keeps its chosen compartment", seen.unit, 1)
    T.eq("the pending latch is not replicated mid-transfer", seen.faultedDuring, false)
    T.eq("the pending latch raises no dirty flag mid-transfer", seen.dirtyDuring, nil)
    T.eq("a client request during recovery gets the busy answer", answer(w) and answer(w).code ~= nil, true)
    local _, again = SoilBlendMixer.mix(w.token, w.connection)
    T.eq("a held mixer never mixes again", again, "MIXER_HELD")
    local twins = makeWorld()
    mixHold(twins, "half")
    local left, right = trailer(), trailer()
    enter(twins, left)
    enter(twins, right)
    left:setFillUnitIsFilling(true)
    right:setFillUnitIsFilling(true)
    for _ = 1, 8 do
        left:onUpdateTick(1000)
        right:onUpdateTick(1000)
    end
    T.near("two recipients share the output without loss", left.units[1].level + right.units[1].level, 500, 1e-9)
    T.near("two recipients empty the output exactly once", twins.units[3].level, 0, 1e-9)
    local shared = SoilBlendMixer.status(twins.token).ledger or { {}, {}, {} }
    T.near("the record counts each litre once", shared[3].litres, 500, 1e-9)
    T.eq("interleaved clean transfers raise no fault", SoilBlendMixer.status(twins.token).fault, nil)
end)

local function newXml()
    local store = {}
    return store, {
        setValue = function(_, key, value) store[key] = value end,
        getValue = function(_, key, default)
            if store[key] ~= nil then return store[key] end
            return default
        end,
    }
end
local function save(w)
    local store, xml = newXml()
    SFBlendMixer.saveToXMLFile(w.mixer, xml, saveKey)
    return store, xml
end
local function reload(xml, opts)
    opts = opts or {}
    opts.savegame = { key = "vehicles.vehicle(0)", xmlFile = xml, resetVehicles = true }
    return makeWorld(opts)
end
local function setStock(w, a, b, out, outType)
    w.units[1].level, w.units[1].type = a, a > 0 and aIndex or 0
    w.units[2].level, w.units[2].type = b, b > 0 and bIndex or 0
    w.units[3].level, w.units[3].type = out, out > 0 and (outType or blendIndex) or 0
end
local function faultedWorld(kind)
    local w = makeWorld()
    mixHold(w, "half")
    local rec = trailer()
    enter(w, rec)
    inject(w, rec, kind or "nodebit")
    pump(rec)
    heal(w, rec)
    return w, rec
end
local led = ".ledger.unit(%d)#%s"
local function ledgerKey(slot, field) return saveKey .. string.format(led, slot - 1, field) end

section("reloaded hold", function()
    local w = makeWorld()
    mixHold(w, "half")
    drain(w)
    local store, xml = save(w)
    T.eq("career XML keeps the latch", store[saveKey .. "#held"], true)
    T.eq("career XML keeps the baseline", store[saveKey .. ".before.unit(0)#litres"], 700)
    T.near("career XML keeps the recovered output litres", store[ledgerKey(3, "litres")] or -1, 500, 1e-9)
    T.eq("career XML names the recovered product", store[ledgerKey(3, "fillType")], blendName)
    T.eq("career XML has no fault for a clean recovery", store[saveKey .. "#fault"], nil)
    local f = reload(xml)
    setStock(f, 200, 0, 0)
    local status = SoilBlendMixer.status(f.token)
    T.eq("reload keeps the held mixer", status.held, true)
    T.eq("reload keeps the stop reason", status.reason, "MIXER_PARTIAL_TRANSFER")
    T.eq("reload keeps the baseline", status.before and status.before[1].level, 700)
    T.ok("reload keeps the recovery record", status.ledger ~= nil)
    local ledger = status.ledger or { {}, {}, {} }
    T.near("reload keeps the recovered output", ledger[3].litres, 500, 1e-9)
    T.eq("reload keeps the recovered product", ledger[3].fill, blendIndex)
    T.eq("reload keeps a clean record clean", ledger[3].uncertain == true, false)
    T.eq("the reloaded replica knows it is held", f.spec.held, true)
    local _, noReplay = SFBlendMixer.sfRunBlendMix(f.mixer, f.connection)
    T.eq("a reloaded hold cannot replay the mix", noReplay, "MIXER_HELD")
    T.eq("reload wrote nothing to the mixer", nativeWrites(f), 0)
    T.eq("the reloaded outlet serves the remaining input", served(f), 1)
    local t, got = drain(f)
    T.near("the reloaded hold recovers the residue", got, 200, 1e-9)
    local after = SoilBlendMixer.status(f.token).ledger or { {}, {}, {} }
    T.near("the record accumulates across the reload", after[3].litres, 500, 1e-9)
    T.near("the new recovery joins the reloaded record", after[1].litres, 200, 1e-9)
    local store2, xml2 = save(f)
    T.near("the next save carries both quantities", (store2[ledgerKey(1, "litres")] or -1) + (store2[ledgerKey(3, "litres")] or -1), 700, 1e-9)
    local g = reload(xml2)
    setStock(g, 0, 0, 0)
    SFBlendMixer.respond(g.mixer, g.connection, true)
    T.eq("a twice reloaded hold can still be released", answer(g) and answer(g).kind, 4)
    T.eq("the release clears the hold", SoilBlendMixer.status(g.token).held, false)
    T.eq("the release clears the replica", g.spec.held, false)
    local clean = save(g)
    T.eq("a released mixer saves nothing", next(clean), nil)
    local h = reload(xml2)
    setStock(h, 0, 0, 0)
    SoilBlendMixer.reconcile(h.token, h.connection)
    T.eq("the live record is released", SoilBlendMixer.status(h.token).held, false)
    T.eq("the replica has not caught up yet", h.spec.held, true)
    T.eq("a mixer released behind the replica saves nothing", next((save(h))), nil)

    local noRecovery = makeWorld()
    mixHold(noRecovery, "blocked")
    local plain, plainXml = save(noRecovery)
    T.eq("a hold with no recovery saves no record", plain[ledgerKey(1, "litres")], nil)
    local fresh = reload(plainXml)
    T.eq("absent record keys give no record", SoilBlendMixer.status(fresh.token).ledger, nil)
    T.eq("absent fault key gives no fault", SoilBlendMixer.status(fresh.token).fault, nil)
    T.eq("the old format still reloads held", SoilBlendMixer.status(fresh.token).held, true)
end)

section("reloaded fault", function()
    local w = faultedWorld("nodebit")
    local store, xml = save(w)
    T.eq("career XML keeps the standing fault", store[saveKey .. "#fault"], "MIXER_PARTIAL_TRANSFER")
    T.near("career XML keeps the unexplained surplus", store[ledgerKey(3, "surplus")] or 0, 150, 1e-9)
    T.eq("career XML keeps the uncertainty", store[ledgerKey(3, "uncertain")], true)
    local f = reload(xml)
    setStock(f, 200, 0, 500)
    local state = outlet(f) or {}
    T.eq("a reloaded fault stays a fault", SoilBlendMixer.status(f.token).fault, "MIXER_PARTIAL_TRANSFER")
    T.eq("a reloaded fault closes the outlet", state.faulted, true)
    T.eq("the reloaded replica knows the fault", f.spec.faulted, true)
    local rec = trailer()
    enter(f, rec)
    T.eq("a reloaded fault serves nothing", pump(rec), 0)
    T.eq("a reloaded fault writes nothing", nativeWrites(f), 0)
    SFBlendMixer.respond(f.mixer, f.connection, true)
    T.eq("an inspection after reload acknowledges the fault", SoilBlendMixer.status(f.token).fault, nil)
    T.near("recovery then continues after the reload", (pump(rec)), 500, 1e-9)
    local ledger = SoilBlendMixer.status(f.token).ledger or { {}, {}, {} }
    T.near("the reloaded surplus is kept", ledger[3].surplus, 150, 1e-9)
    T.near("the measured quantity is added to it", ledger[3].litres, 500, 1e-9)

    local stale = faultedWorld("unreadable")
    local staleStore, staleXml = save(stale)
    T.eq("an unreadable result is saved as the fault", staleStore[saveKey .. "#fault"], "MIXER_STOCK_UNVERIFIED")
    T.eq("an unverified record is saved", staleStore[ledgerKey(3, "unverified")], true)
    local back = reload(staleXml)
    local backLedger = SoilBlendMixer.status(back.token).ledger or { {}, {}, {} }
    T.eq("the unverified record survives a reload", backLedger[3].unverified, true)
end)

section("malformed saved records", function()
    local base = makeWorld()
    mixHold(base, "half")
    drain(base)
    local cases = {
        { name = "a missing quantity", edit = function(s) s[ledgerKey(1, "litres")] = nil end },
        { name = "a missing product", edit = function(s) s[ledgerKey(3, "fillType")] = nil end },
        { name = "a negative quantity", edit = function(s) s[ledgerKey(3, "litres")] = -5 end },
        { name = "a text quantity", edit = function(s) s[ledgerKey(3, "litres")] = "many" end },
        { name = "a non-finite quantity", edit = function(s) s[ledgerKey(3, "litres")] = 0 / 0 end },
        { name = "an unknown product", edit = function(s) s[ledgerKey(3, "fillType")] = "NO_SUCH_PRODUCT" end },
        { name = "a text flag", edit = function(s) s[ledgerKey(3, "uncertain")] = "yes" end },
    }
    for _, case in ipairs(cases) do
        local store, xml = save(base)
        case.edit(store)
        local f = reload(xml)
        local status = SoilBlendMixer.status(f.token)
        T.eq(case.name .. " still reloads the hold", status.held, true)
        T.ok(case.name .. " gives a record", status.ledger ~= nil)
        local ledger = status.ledger or { {}, {}, {} }
        for slot = 1, 3 do
            T.eq(case.name .. " marks slot " .. slot .. " unverified", ledger[slot].unverified, true)
            T.eq(case.name .. " marks slot " .. slot .. " uncertain", ledger[slot].uncertain, true)
            T.eq(case.name .. " invents no litres in slot " .. slot, ledger[slot].litres, 0)
        end
        T.eq(case.name .. " never invents a fault", status.fault, nil)
    end
    local store, xml = save(base)
    store[saveKey .. "#fault"] = "not a reason"
    local f = reload(xml)
    T.eq("a garbage fault is kept as an unverified fault", SoilBlendMixer.status(f.token).fault, "MIXER_STOCK_UNVERIFIED")
    T.eq("a garbage fault closes the outlet", (outlet(f) or {}).faulted, true)
    local bad = makeWorld()
    mixHold(bad, "half")
    local badStore, badXml = save(bad)
    badStore[saveKey .. "#fault"] = false
    local g = reload(badXml)
    T.eq("an unreadable fault flag is kept as an unverified fault", SoilBlendMixer.status(g.token).fault, "MIXER_STOCK_UNVERIFIED")
end)

section("saved incident without a live carrier", function()
    local w = faultedWorld("nodebit")
    local _, xml = save(w)
    local f = reload(xml, { extraUnit = true })
    T.eq("an invalid carrier has no live transaction token", f.spec.token, nil)
    T.eq("the carrier is unavailable", f.spec.unavailable, true)
    T.eq("the saved incident stays held", f.spec.held, true)
    T.eq("the saved incident is replicated as faulted", f.spec.faulted, true)
    local hold = f.spec.savedHold or {}
    T.eq("the saved fault is carried", hold.fault, "MIXER_PARTIAL_TRANSFER")
    T.ok("the saved record is carried", hold.ledger ~= nil)
    T.near("the carried record keeps its quantity", hold.ledger and hold.ledger[3].surplus or 0, 150, 1e-9)
    local again, againXml = save(f)
    T.eq("saving again keeps the fault", again[saveKey .. "#fault"], "MIXER_PARTIAL_TRANSFER")
    T.near("saving again keeps the surplus", again[ledgerKey(3, "surplus")] or 0, 150, 1e-9)
    local seen
    f.connection.sendEvent = function(_, event) seen = event end
    SFBlendMixer.respond(f.mixer, f.connection, true)
    T.eq("the saved incident can be inspected", seen and seen.result.kind, 2)
    T.near("the inspection carries the saved record", seen and seen.result.ledger and seen.result.ledger[3].surplus or 0, 150, 1e-9)
    T.eq("an inspection without a live carrier acknowledges nothing", seen and seen.result.faultAcknowledged == true, false)
    T.eq("the saved fault is still there", f.spec.savedHold.fault, "MIXER_PARTIAL_TRANSFER")
    setStock(f, 200, 0, 100)
    local rec = trailer()
    enter(f, rec)
    T.near("a held mixer without a carrier does not fill through the native outlet", (pump(rec)), 0, 1e-9)
    T.eq("the held output stock is untouched", f.units[3].level, 100)
    T.eq("without a carrier the inputs are not offered", f.units[1].level, 200)
    f.player.farmId = 2
    SFBlendMixer.respond(f.mixer, f.connection, true)
    T.eq("a foreign farm gets no saved record", seen.result.kind, 3)
end)

local function reconcileToken(token, connection)
    if SoilBlendMixer.reconcile == nil then return nil, "MISSING_RECONCILE" end
    return SoilBlendMixer.reconcile(token, connection)
end
local function reconcile(w) return reconcileToken(w.token, w.connection) end

section("release: a drained mixer is released and the difference is reported", function()
    local w = makeWorld()
    mixHold(w, "half")
    drain(w)
    drain(w)
    local left = stock(w)
    T.eq("setup: the mixer is physically drained", left[1] + left[2] + left[3], 0)
    local writes = nativeWrites(w)
    local report, reason = reconcile(w)
    T.ok("a drained held mixer is released", report ~= nil, tostring(reason))
    report = report or { slots = { {}, {}, {} } }
    T.eq("the report says released", report.released, true)
    local want = { { 700, 200, 500 }, { 500, 0, 500 }, { 0, 500, -500 } }
    for slot = 1, 3 do
        local s = report.slots[slot]
        T.near("slot " .. slot .. " reports the original stock", s.before, want[slot][1], 1e-9)
        T.near("slot " .. slot .. " reports the recovered stock", s.recovered, want[slot][2], 1e-9)
        T.near("slot " .. slot .. " reports the difference", s.difference, want[slot][3], 1e-9)
        T.eq("slot " .. slot .. " flags a volume difference", s.volume, true)
        T.eq("slot " .. slot .. " flags no product difference", s.product, false)
        T.eq("slot " .. slot .. " is not uncertain", s.uncertain, false)
    end
    T.eq("a clean recovery is not uncertain overall", report.uncertain, false)
    local status = SoilBlendMixer.status(w.token)
    T.eq("the release clears the hold", status.held, false)
    T.eq("the release clears the baseline", status.before, nil)
    T.eq("the release clears the stop reason", status.reason, nil)
    T.eq("the release clears the recovery record", status.ledger, nil)
    T.eq("the release clears any fault", status.fault, nil)
    T.eq("a release never writes to the mixer", nativeWrites(w), writes)
    T.eq("a release never changes stock", stock(w)[1] + stock(w)[2] + stock(w)[3], 0)
    setStock(w, 700, 500, 0)
    local mixed = SoilBlendMixer.mix(w.token, w.connection)
    T.near("the released mixer mixes again from fresh stock", mixed and mixed.litres, 1000, 1e-9)
    local _, again = reconcile(w)
    T.eq("a second release finds no hold", again, "MIXER_NO_HOLD")

    local sync = makeWorld()
    mixHold(sync, "half")
    drain(sync)
    drain(sync)
    sync.mixer.dirtyMask = nil
    SFBlendMixer.respond(sync.mixer, sync.connection, true)
    local reply = answer(sync) or {}
    T.eq("the request path answers with the release", reply.kind, 4)
    T.eq("the request path replicates the release", sync.spec.held, false)
    T.eq("the release marks the dirty flag", sync.mixer.dirtyMask, 4)
    setStock(sync, 700, 500, 0)
    local result = SFBlendMixer.sfRunBlendMix(sync.mixer, sync.connection)
    T.near("the released replica can mix", result and result.litres, 1000, 1e-9)
end)

section("release: non-round measured quantities", function()
    local w = makeWorld({ a = 700.123456, b = 500.654321 })
    mixHold(w, "half")
    drain(w)
    drain(w)
    local report = reconcile(w)
    T.ok("a fractional recovery is released", report ~= nil)
    report = report or { slots = { {}, {}, {} } }
    T.near("fractional input A recovered", report.slots[1].recovered, 199.469135, 1e-9)
    T.near("fractional input A difference", report.slots[1].difference, 500.654321, 1e-9)
    T.near("fractional input B difference", report.slots[2].difference, 500.654321, 1e-9)
    T.near("fractional output recovered", report.slots[3].recovered, 500.654321, 1e-9)
    T.near("fractional output difference", report.slots[3].difference, -500.654321, 1e-9)
end)

section("release refusals leave the hold and the record alone", function()
    local notDrained = makeWorld()
    mixHold(notDrained, "half")
    drain(notDrained)
    local report, reason = reconcile(notDrained)
    T.eq("stock still in the mixer blocks the release", report, nil)
    T.eq("stock still in the mixer is named", reason, "MIXER_STOCK_CHANGED")
    local status = SoilBlendMixer.status(notDrained.token)
    T.eq("a refused release keeps the hold", status.held, true)
    T.near("a refused release keeps the record", status.ledger and status.ledger[3].litres or -1, 500, 1e-9)
    SFBlendMixer.respond(notDrained.mixer, notDrained.connection, true)
    local reply = answer(notDrained) or {}
    T.eq("the request path falls back to an inspection", reply.kind, 2)
    T.ok("the inspection shows what is still to restore", reply.delta ~= nil)
    T.eq("the replica stays held", notDrained.spec.held, true)

    local noBaseline = makeWorld()
    setStock(noBaseline, 0, 0, 0)
    T.eq("setup: a hold with no baseline can be recorded",
        SoilBlendMixer.restoreHold(noBaseline.token, "MIXER_UNRESOLVED", nil, nil), true)
    local missing, why = reconcile(noBaseline)
    T.eq("a missing baseline is not released", missing, nil)
    T.eq("a missing baseline is unverified", why, "MIXER_STOCK_UNVERIFIED")
    T.eq("a missing baseline keeps the hold", SoilBlendMixer.status(noBaseline.token).held, true)

    local noBaselineStocked = makeWorld()
    setStock(noBaselineStocked, 120, 0, 40)
    T.eq("setup: a stocked hold with no baseline can be recorded",
        SoilBlendMixer.restoreHold(noBaselineStocked.token, "MIXER_UNRESOLVED", nil, nil), true)
    local blindStocked, blindWhy = reconcile(noBaselineStocked)
    T.eq("a stocked mixer with no baseline is not released", blindStocked, nil)
    T.eq("a stocked mixer with no baseline is named unverified, not changed", blindWhy, "MIXER_STOCK_UNVERIFIED")
    T.eq("a stocked mixer with no baseline keeps the hold", SoilBlendMixer.status(noBaselineStocked.token).held, true)

    local blind = makeWorld()
    mixHold(blind, "half")
    drain(blind)
    drain(blind)
    blind.mixer.getFillUnitFillLevel = function() return nil end
    local unread, unreadWhy = reconcile(blind)
    T.eq("an unreadable mixer is not released", unread, nil)
    T.eq("an unreadable mixer is unverified", unreadWhy, "MIXER_STOCK_UNVERIFIED")
    T.eq("an unreadable mixer keeps the hold", SoilBlendMixer.status(blind.token).held, true)
    blind.mixer.getFillUnitFillLevel = nil
    T.ok("the refusal was not sticky", reconcile(blind) ~= nil)

    local foreign = makeWorld()
    mixHold(foreign, "half")
    drain(foreign)
    drain(foreign)
    foreign.player.farmId = 2
    local denied, deniedWhy = reconcile(foreign)
    T.eq("a foreign farm cannot release the mixer", denied, nil)
    T.eq("a foreign farm is refused for access", deniedWhy, "MIXER_ACCESS")
    SFBlendMixer.respond(foreign.mixer, foreign.connection, true)
    T.eq("a foreign farm gets a plain refusal", answer(foreign) and answer(foreign).kind, 3)
    T.eq("a foreign farm gets the access refusal", answer(foreign) and answer(foreign).code, 1)
    T.eq("a foreign farm leaves the hold", SoilBlendMixer.status(foreign.token).held, true)
    foreign.player.farmId = 1
    foreign.player.getIsInVehicle = function() return true end
    local _, seated = reconcile(foreign)
    T.eq("a player in a vehicle cannot release the mixer", seated, "MIXER_ACCESS")
    foreign.player.getIsInVehicle = function() return false end
    T.ok("the owner on foot can release it", reconcile(foreign) ~= nil)

    local filling = makeWorld()
    mixHold(filling, "half")
    drain(filling)
    drain(filling)
    filling.mixer.spec_fillUnit.fillTrigger.isFilling = true
    local busy, busyWhy = reconcile(filling)
    T.eq("a mixer being loaded is not released", busy, nil)
    T.eq("a mixer being loaded is named", busyWhy, "MIXER_FILL_ACTIVE")
    filling.mixer.spec_fillUnit.fillTrigger.isFilling = false
    T.ok("loading stopped, the release works", reconcile(filling) ~= nil)

    local healthy = makeWorld()
    local _, none = reconcile(healthy)
    T.eq("a mixer that is not held has nothing to release", none, "MIXER_NO_HOLD")
    local _, stray = reconcileToken({}, healthy.connection)
    T.eq("an unknown token is unavailable", stray, "MIXER_UNAVAILABLE")
    local _, absent = reconcileToken(nil, healthy.connection)
    T.eq("a missing token is unavailable", absent, "MIXER_UNAVAILABLE")
end)

section("release reports a different product loudly but still releases", function()
    local w = makeWorld()
    mixHold(w, "blocked")
    w.units[1].level, w.units[1].type = 0, 0
    w.units[1].type, w.units[1].level = bIndex, 40
    local t, got = drain(w)
    T.near("the substituted product is recovered as measured", got, 40, 1e-9)
    T.eq("the recipient holds the substituted product", t.units[1].type, bIndex)
    local report = reconcile(w)
    T.ok("a product difference does not block the release", report ~= nil)
    report = report or { slots = { {}, {}, {} } }
    T.eq("the substituted product is flagged on slot 1", report.slots[1].product, true)
    T.eq("an untouched compartment is not flagged", report.slots[2].product, false)
    T.eq("an empty output is not flagged", report.slots[3].product, false)
    T.near("the loss is reported as a difference", report.slots[1].difference, 660, 1e-9)
    T.eq("the release clears the hold", SoilBlendMixer.status(w.token).held, false)
end)

section("release keeps uncertain and unverified quantities visible", function()
    local w = faultedWorld("nodebit")
    setStock(w, 0, 0, 0)
    local blocked, why = reconcile(w)
    T.eq("a standing fault blocks the release", blocked, nil)
    T.eq("a standing fault is unverified", why, "MIXER_STOCK_UNVERIFIED")
    T.eq("a standing fault keeps the hold", SoilBlendMixer.status(w.token).held, true)
    local snapshot = SoilBlendMixer.inspect(w.token, w.connection) or {}
    T.eq("an inspection acknowledges the fault", snapshot.faultAcknowledged, true)
    T.eq("an inspection clears the standing fault", SoilBlendMixer.status(w.token).fault, nil)
    local report = reconcile(w)
    T.ok("after the acknowledgement the release works", report ~= nil)
    report = report or { slots = { {}, {}, {} } }
    T.eq("the release reports the uncertainty", report.uncertain, true)
    T.eq("the uncertain slot is flagged", report.slots[3].uncertain, true)
    T.near("the unexplained quantity is reported", report.slots[3].surplus, 150, 1e-9)
    T.eq("the release clears the hold", SoilBlendMixer.status(w.token).held, false)

    local blind = faultedWorld("unreadable")
    setStock(blind, 0, 0, 0)
    SoilBlendMixer.inspect(blind.token, blind.connection)
    local unread = reconcile(blind) or { slots = { {}, {}, {} } }
    T.eq("an unreadable transfer is reported as unverified", unread.slots[3].unverified, true)
    T.eq("an unreadable transfer is uncertain overall", unread.uncertain, true)
end)

section("exact-baseline repair still works and respects a fault", function()
    local w = makeWorld()
    mixHold(w, "blocked")
    drain(w)
    setStock(w, 700, 500, 0)
    T.eq("the original stock verifies the repair", SoilBlendMixer.verifyRepair(w.token, w.connection), true)
    local status = SoilBlendMixer.status(w.token)
    T.eq("the repair clears the hold", status.held, false)
    T.eq("the repair clears the recovery record", status.ledger, nil)
    local f = faultedWorld("nodebit")
    setStock(f, 700, 500, 0)
    local refused, why = SoilBlendMixer.verifyRepair(f.token, f.connection)
    T.eq("a standing fault refuses even an exact baseline", refused, nil)
    T.eq("a standing fault is unverified", why, "MIXER_STOCK_UNVERIFIED")
    T.eq("the refusal keeps the hold", SoilBlendMixer.status(f.token).held, true)
    SoilBlendMixer.inspect(f.token, f.connection)
    T.eq("after the acknowledgement the exact baseline repairs", SoilBlendMixer.verifyRepair(f.token, f.connection), true)
    T.eq("the repair clears the record", SoilBlendMixer.status(f.token).ledger, nil)
    local over = makeWorld()
    mixHold(over, "half")
    setStock(over, 700, 500, 0)
    SFBlendMixer.respond(over.mixer, over.connection, true)
    T.eq("the request path still reports the repair", answer(over) and answer(over).code, 15)
    T.eq("the request path releases the replica", over.spec.held, false)
end)

section("every canonical recipe recovers and releases", function()
    T.eq("there are 28 canonical recipes", #SoilBlends.ORDER, 28)
    for _, name in ipairs(SoilBlends.ORDER) do
        local pair = SoilBlends.getPartners(name)
        local w = makeWorld({ aFill = fillByName[pair[1]].index, bFill = fillByName[pair[2]].index })
        local _, reason = mixHold(w, "half")
        T.eq(name .. ": the held mix is the partial transfer", reason, "MIXER_PARTIAL_TRANSFER")
        local out, gotOut = drain(w)
        local rest, gotRest = drain(w)
        T.near(name .. ": the blend is recovered", gotOut, 500, 1e-9)
        T.eq(name .. ": the recipient holds the exact blend", out.units[1].type, fillByName[name].index)
        T.near(name .. ": the residue is recovered", gotRest, 200, 1e-9)
        T.eq(name .. ": the recipient holds the exact input", rest.units[1].type, fillByName[pair[1]].index)
        local report = reconcile(w)
        T.ok(name .. ": the drained mixer is released", report ~= nil)
        T.eq(name .. ": the release reports no product difference",
            report and (report.slots[1].product or report.slots[2].product or report.slots[3].product), false)
    end
end)

-- Each gate of the transaction is decisive on its own: these call the module
-- directly, so a refusal here cannot be explained by the trigger seam above it.
local function probe(w, rec, script)
    local calls = {}
    local credit, why = SoilBlendMixer.recover(w.token, rec, function(unit)
        calls[#calls + 1] = unit
        if script ~= nil then return script(unit) end
        return 0
    end)
    return credit, why, calls
end
local function heldWorld(opts)
    local w = makeWorld(opts)
    mixHold(w, "half")
    return w
end
section("a request that holds the mixer closes the outlet to a rival", function()
    local requests = {
        { "an inspection", function(w) return SoilBlendMixer.inspect(w.token, w.connection) end },
        { "a repair check", function(w) return SoilBlendMixer.verifyRepair(w.token, w.connection) end },
        { "a release", function(w) return reconcile(w) end },
    }
    for _, case in ipairs(requests) do
        local w = heldWorld()
        local rival = trailer()
        enter(w, rival)
        local seen = {}
        local nativeLevel = Vehicle.getFillUnitFillLevel
        w.mixer.getFillUnitFillLevel = function(self, index)
            if not seen.done then
                seen.done = true
                seen.state = outlet(w)
                seen.activatable = w.trigger:getIsActivatable(rival)
                seen.fill = w.trigger:fillVehicle(rival, 100, 1000)
                seen.served = rival.units[1].level
            end
            return nativeLevel(self, index)
        end
        case[2](w)
        w.mixer.getFillUnitFillLevel = nil
        T.ok(case[1] .. ": the hook ran during the request", seen.done == true)
        T.eq(case[1] .. ": the mixer is busy and has no fault", seen.state and (seen.state.busy and not seen.state.faulted), true)
        T.eq(case[1] .. ": a rival cannot activate the outlet", seen.activatable, false)
        T.eq(case[1] .. ": a rival draws nothing", seen.fill, 0)
        T.eq(case[1] .. ": a rival is credited nothing", seen.served, 0)
    end
end)

local function ledgerSignature(ledger)
    if ledger == nil then return "none" end
    local parts = {}
    for slot = 1, 3 do
        local e = ledger[slot]
        parts[slot] = string.format("%.9f/%d/%.9f/%s/%s", e.litres, e.fill, e.surplus,
            tostring(e.uncertain), tostring(e.unverified))
    end
    return table.concat(parts, ";")
end

section("the transaction refuses on its own, before any native transfer", function()
    local function refused(name, w, rec, want)
        local was = SoilBlendMixer.status(w.token)
        local credit, why, calls = probe(w, rec)
        local now = SoilBlendMixer.status(w.token)
        T.eq(name .. ": no credit", credit, 0)
        T.eq(name .. ": the refusal is named", why, want)
        T.eq(name .. ": the native transfer is never called", #calls, 0)
        T.eq(name .. ": the recipient is never written", #rec.history, 0)
        T.eq(name .. ": the fault is unchanged", now.fault, was.fault)
        T.eq(name .. ": the record is unchanged", ledgerSignature(now.ledger), ledgerSignature(was.ledger))
        T.eq(name .. ": the hold is unchanged", now.held, was.held)
        local _, _, busy = SoilBlendMixer.outletState(w.token)
        T.eq(name .. ": the busy latch is released", busy, false)
    end

    local w = heldWorld()
    local before = stock(w)
    local control = trailer()
    T.eq("control: a plain same-farm recipient is not refused for access",
        select(2, probe(w, control)) ~= "MIXER_RECIPIENT_ACCESS", true)
    refused("a recipient driven by another farm", w, trailer({ owner = 1, activeFarm = 2 }), "MIXER_RECIPIENT_ACCESS")
    local owned = trailer({ owner = 2, activeFarm = 1 })
    forcedAccess[owned] = true
    refused("a recipient owned by another farm that the access handler allows", w, owned, "MIXER_RECIPIENT_ACCESS")
    local denied = trailer()
    forcedAccess[denied] = false
    refused("a same-farm recipient the access handler denies", w, denied, "MIXER_RECIPIENT_ACCESS")
    refused("a recipient the vehicle registry does not know", w, trailer({ unregistered = true }),
        "MIXER_RECIPIENT_ACCESS")
    refused("a client replica of a recipient", w, trailer({ isServer = false }), "MIXER_RECIPIENT_ACCESS")
    local deleted = trailer()
    deleted.isDeleted = true
    refused("a deleted recipient", w, deleted, "MIXER_RECIPIENT_ACCESS")
    local blind = trailer()
    blind.getFillUnitFillLevel = function() error("unreadable recipient") end
    refused("a recipient whose stock cannot be read", w, blind, "MIXER_RECIPIENT_STOCK")
    local bare = trailer()
    bare.spec_fillUnit = nil
    refused("a recipient with no fill units", w, bare, "MIXER_RECIPIENT_STOCK")
    local mute = trailer()
    mute.getFillUnitCanBeFilled = false
    refused("a recipient that cannot say what it accepts", w, mute, "MIXER_RECIPIENT_STOCK")
    local after = stock(w)
    T.eq("the refusals moved no mixer stock", after[1] + after[2] + after[3], before[1] + before[2] + before[3])

    local spectator = heldWorld()
    spectator.mixer.owner = FarmManager.SPECTATOR_FARM_ID
    refused("a spectator-farm mixer with a spectator-farm recipient", spectator,
        trailer({ owner = FarmManager.SPECTATOR_FARM_ID }), "MIXER_RECIPIENT_ACCESS")

    local drained = heldWorld()
    drain(drained)
    drain(drained)
    refused("a drained mixer", drained, trailer(), "MIXER_EMPTY")

    local loading = heldWorld()
    loading.mixer.spec_fillUnit.fillTrigger.isFilling = true
    refused("a mixer that is already filling", loading, trailer(), "MIXER_FILL_ACTIVE")

    refused("a mixer that is not held", makeWorld(), trailer(), "MIXER_NO_HOLD")

    local faulted = faultedWorld("nodebit")
    T.eq("setup: the mixer carries a standing fault", SoilBlendMixer.status(faulted.token).fault,
        "MIXER_PARTIAL_TRANSFER")
    refused("a standing fault", faulted, trailer(), "MIXER_PARTIAL_TRANSFER")

    local plain = heldWorld()
    local credit, why = SoilBlendMixer.recover(plain.token, trailer(), "not a function")
    T.eq("a transfer that is not a function gives no credit", credit, 0)
    T.eq("a transfer that is not a function is unavailable", why, "MIXER_UNAVAILABLE")
    T.eq("a transfer that is not a function leaves no fault", SoilBlendMixer.status(plain.token).fault, nil)
end)

section("a recipient compartment that cannot take the product does not block the recovery", function()
    local w = heldWorld()
    local rec = trailer({ units = {
        { level = 100, type = bIndex, capacity = 5000, accepts = { [bIndex] = true } },
        { level = 0, type = 0, capacity = 5000, enter = true },
    } })
    enter(w, rec)
    T.ok("setup: the recipient is registered through its empty compartment",
        w.trigger.vehicleToFillUnitIndices[rec] ~= nil)
    pump(rec)
    T.near("the blend goes into the compartment that takes it", rec.units[2].level, 500, 1e-9)
    T.eq("the blend keeps its product", rec.units[2].type, blendIndex)
    T.near("the other compartment keeps its litres", rec.units[1].level, 100, 1e-12)
    T.eq("the other compartment keeps its product", rec.units[1].type, bIndex)
    T.eq("a clean recovery leaves no fault", SoilBlendMixer.status(w.token).fault, nil)
end)

section("the transfer judgement believes only a clean, consistent, measured transfer", function()
    local function scenario(name, want, build, recOpts)
        local w = heldWorld()
        local rec = trailer(recOpts)
        local before = stock(w)
        local credit, why, calls = probe(w, rec, build(w, rec))
        local status = SoilBlendMixer.status(w.token)
        local entry = status.ledger and status.ledger[3]
        T.eq(name .. ": the transfer ran once", #calls, 1)
        T.eq(name .. ": the transfer served the output", calls[1], 3)
        T.eq(name .. ": the verdict", why, want.reason)
        T.near(name .. ": the credit", credit, want.credit or 0, 1e-9)
        local standing = want.reason
        if standing == "MIXER_NO_TRANSFER" then standing = nil end
        T.eq(name .. ": the standing fault is the verdict", status.fault, standing)
        local _, _, busy = SoilBlendMixer.outletState(w.token)
        T.eq(name .. ": the outlet is not left busy", busy, false)
        if want.litres ~= nil then
            T.ok(name .. ": a record is made", entry ~= nil)
            entry = entry or {}
            T.near(name .. ": the recorded litres", entry.litres, want.litres, 1e-9)
            T.near(name .. ": the recorded surplus", entry.surplus, want.surplus, 1e-9)
            T.eq(name .. ": the recorded uncertainty", entry.uncertain, want.uncertain)
        else
            T.eq(name .. ": no record is made", status.ledger, nil)
        end
        return w, rec, before
    end

    local function take(w, rec, out, got, kind)
        w.units[3].level = 500 - out
        rec.units[1].type, rec.units[1].level = kind or blendIndex, got
    end

    scenario("a consistent transfer", { credit = 100, litres = 100, surplus = 0, uncertain = false },
        function(w, rec) return function() take(w, rec, 100, 100) return 100 end end)
    scenario("a reported amount that is not the measured credit",
        { reason = "MIXER_PARTIAL_TRANSFER", litres = 100, surplus = 0, uncertain = true },
        function(w, rec) return function() take(w, rec, 100, 100) return 90 end end)
    scenario("a mixer debit that is not the reported amount",
        { reason = "MIXER_PARTIAL_TRANSFER", litres = 80, surplus = 20, uncertain = true },
        function(w, rec) return function() take(w, rec, 80, 100) return 100 end end)
    scenario("a change to another mixer compartment",
        { reason = "MIXER_STOCK_CHANGED", litres = 100, surplus = 0, uncertain = true },
        function(w, rec) return function() take(w, rec, 100, 100) w.units[1].level = 199 return 100 end end)
    scenario("a served product that changes inside the mixer",
        { reason = "MIXER_STOCK_CHANGED", litres = 100, surplus = 0, uncertain = true },
        function(w, rec) return function() take(w, rec, 100, 100) w.units[3].type = bIndex return 100 end end)
    scenario("a credit split over two recipient compartments",
        { reason = "MIXER_STOCK_CHANGED", litres = 100, surplus = 0, uncertain = true },
        function(w, rec)
            return function()
                w.units[3].level = 400
                rec.units[1].type, rec.units[1].level = blendIndex, 50
                rec.units[2].type, rec.units[2].level = blendIndex, 50
                return 100
            end
        end,
        { units = { { capacity = 5000, enter = true }, { capacity = 5000 } } })
    scenario("a recipient compartment that swaps its product",
        { reason = "MIXER_STOCK_CHANGED", litres = 100, surplus = 0, uncertain = true },
        function(w, rec) return function() take(w, rec, 100, 100) return 100 end end,
        { units = { { level = 3, type = bIndex, capacity = 5000, accepts = { [bIndex] = true }, enter = true } } })
    scenario("a credit with no change anywhere",
        { reason = "MIXER_PARTIAL_TRANSFER", litres = 0, surplus = 0, uncertain = true },
        function() return function() return 50 end end)
    scenario("a negligible mixer loss with nothing credited",
        { reason = "MIXER_PARTIAL_TRANSFER", litres = 5e-10, surplus = -5e-10, uncertain = true },
        function(w) return function() w.units[3].level = 500 - 5e-10 return 0 end end)
    scenario("a recipient that gains with no mixer debit",
        { reason = "MIXER_PARTIAL_TRANSFER", litres = 0, surplus = 100, uncertain = true },
        function(w, rec) return function() take(w, rec, 0, 100) return 100 end end)
    scenario("a refusal that changes nothing", { reason = "MIXER_NO_TRANSFER" },
        function() return function() return 0 end end)
    scenario("a transfer that reports nothing and changes nothing", { reason = "MIXER_CALLBACK_FAILED" },
        function() return function() return nil end end)
    scenario("a transfer that raises before any change", { reason = "MIXER_CALLBACK_FAILED" },
        function() return function() error("native failure before any change") end end)
    scenario("a transfer that raises after the change",
        { reason = "MIXER_CALLBACK_FAILED", litres = 100, surplus = 0, uncertain = true },
        function(w, rec) return function() take(w, rec, 100, 100) error("native failure after the change") end end)

    local toppedWorld = scenario("a recipient that already holds the product", { credit = 100, litres = 100, surplus = 0,
        uncertain = false },
        function(w, rec) return function() take(w, rec, 100, 150) return 100 end end,
        { level = 50, type = blendIndex })
    T.near("the output loses exactly the credited litres", toppedWorld.units[3].level, 400, 1e-9)

    local snap = heldWorld()
    setStock(snap, 200, 0, 40.000005)
    local small = trailer({ capacity = 40 })
    enter(snap, small)
    T.near("a tiny native zero-snap still moves the litres", pump(small), 40, 1e-9)
    local status = SoilBlendMixer.status(snap.token)
    T.eq("a tiny native zero-snap is a clean transfer", status.fault, nil)
    T.near("the zero-snap empties the output", snap.units[3].level, 0, 1e-12)
    local entry = status.ledger and status.ledger[3] or {}
    T.near("the record keeps the measured debit", entry.litres, 40.000005, 1e-9)
    T.near("the record keeps the sub-threshold remainder as a difference", entry.surplus, -0.000005, 1e-9)
    T.eq("the zero-snap is not uncertain", entry.uncertain, false)

    local mixed = heldWorld()
    drain(mixed)
    setStock(mixed, 200, 0, 300, bIndex)
    drain(mixed)
    local record = SoilBlendMixer.status(mixed.token).ledger or { {}, {}, {} }
    T.near("both recoveries are counted", record[3].litres, 800, 1e-9)
    T.eq("the record keeps the first product", record[3].fill, blendIndex)
    T.eq("a record that mixes two products is flagged", record[3].uncertain, true)
    T.eq("a mixed record is not called unverified", record[3].unverified, false)
end)

section("a failure inside the judgement is unverified, never a success", function()
    local w = heldWorld()
    local rec = trailer()
    local realAbs = math.abs
    local credit, why, calls
    local ok, err = pcall(function()
        credit, why, calls = probe(w, rec, function()
            w.units[3].level = 400
            rec.units[1].type, rec.units[1].level = blendIndex, 100
            math.abs = nil
            return 100
        end)
    end)
    math.abs = realAbs
    T.ok("the recovery itself does not raise", ok, tostring(err))
    T.eq("the transfer ran once", calls and #calls, 1)
    T.eq("an internal failure is unverified", why, "MIXER_STOCK_UNVERIFIED")
    T.eq("an internal failure gives no credit", credit, 0)
    local status = SoilBlendMixer.status(w.token)
    T.eq("the pending fault stands", status.fault, "MIXER_STOCK_UNVERIFIED")
    local entry = status.ledger and status.ledger[3]
    T.ok("the pending transfer is recorded", entry ~= nil)
    entry = entry or {}
    T.eq("the record is unverified", entry.unverified, true)
    T.eq("the record is uncertain", entry.uncertain, true)
    T.eq("the record does not claim to know the debit", entry.debitUnknown, true)
    T.eq("the record does not claim to know the credit", entry.creditUnknown, true)
    T.near("the record invents no credit", entry.credited or -1, 0, 1e-12)
    T.eq("the held mixer is released from the busy latch", select(3, SoilBlendMixer.outletState(w.token)), false)
    local calls2 = 0
    local _, again = SoilBlendMixer.recover(w.token, trailer(), function() calls2 = calls2 + 1 return 0 end)
    T.eq("recovery stays stopped until the stock is read", again, "MIXER_STOCK_UNVERIFIED")
    T.eq("the stopped recovery calls nothing", calls2, 0)
end)

section("loaded records are normalised and never trusted", function()
    local function entry(over)
        local e = { litres = 10, fill = aIndex, surplus = 0, uncertain = false, unverified = false }
        for key, value in pairs(over or {}) do e[key] = value end
        return e
    end
    local function ledger(over, slot)
        local l = { entry(), entry(), entry() }
        l[slot or 2] = entry(over)
        return l
    end
    local good = ledger()
    local copy, fault = SoilBlendMixer.normalizeRecord(good, nil)
    T.ok("a well-formed record is kept", copy ~= nil)
    copy = copy or { {}, {}, {} }
    for slot = 1, 3 do
        T.near("a well-formed record keeps slot " .. slot, copy[slot].litres, 10, 1e-12)
        T.eq("a well-formed record is not unverified in slot " .. slot, copy[slot].unverified, false)
    end
    T.ok("a kept record is a copy", copy ~= good and copy[1] ~= good[1])
    T.eq("no fault stays no fault", fault, nil)

    local cases = {
        { "a negative quantity", { litres = -1 } },
        { "an infinite quantity", { litres = math.huge } },
        { "an undefined quantity", { litres = 0 / 0 } },
        { "a text quantity", { litres = "10" } },
        { "a negative product index", { fill = -1 } },
        { "a fractional product index", { fill = 1.5 } },
        { "a missing product index", { fill = false } },
        { "an infinite surplus", { surplus = math.huge } },
        { "a text uncertain flag", { uncertain = "no" } },
        { "a numeric unverified flag", { unverified = 1 } },
    }
    for _, case in ipairs(cases) do
        local bad = SoilBlendMixer.normalizeRecord(ledger(case[2], 3), nil)
        T.ok(case[1] .. " still gives a record", bad ~= nil)
        bad = bad or { {}, {}, {} }
        for slot = 1, 3 do
            T.eq(case[1] .. " marks slot " .. slot .. " unverified", bad[slot].unverified, true)
            T.eq(case[1] .. " marks slot " .. slot .. " uncertain", bad[slot].uncertain, true)
            T.eq(case[1] .. " invents no litres in slot " .. slot, bad[slot].litres, 0)
        end
    end
    local shapes = {
        { "a ledger that is not a table", "junk" },
        { "a ledger entry that is not a table", { entry(), "text", entry() } },
        { "a ledger with a missing entry", { entry(), entry() } },
    }
    for _, shape in ipairs(shapes) do
        local bad = SoilBlendMixer.normalizeRecord(shape[2], nil)
        T.ok(shape[1] .. " gives a record", bad ~= nil)
        T.eq(shape[1] .. " is unverified", bad and bad[1].unverified, true)
        T.eq(shape[1] .. " invents no litres", bad and bad[2].litres, 0)
    end
    T.eq("no record stays no record", (SoilBlendMixer.normalizeRecord(nil, nil)), nil)

    local _, named = SoilBlendMixer.normalizeRecord(nil, "MIXER_PARTIAL_TRANSFER")
    T.eq("a named fault is kept", named, "MIXER_PARTIAL_TRANSFER")
    for _, junk in ipairs({ "not a reason", "mixer_lower", 42, true, "MIXER_" .. string.rep("x", 3) }) do
        local _, kept = SoilBlendMixer.normalizeRecord(nil, junk)
        T.eq("a malformed fault " .. tostring(junk) .. " is kept as unverified", kept, "MIXER_STOCK_UNVERIFIED")
    end
end)

section("release judges the whole mixer and a changing native fill", function()
    for _, case in ipairs({ { "input B", 0, 50, 0 }, { "the output", 0, 0, 50 } }) do
        local w = heldWorld()
        drain(w)
        drain(w)
        setStock(w, case[2], case[3], case[4])
        local report, why = reconcile(w)
        T.eq("stock left in " .. case[1] .. " blocks the release", report, nil)
        T.eq("stock left in " .. case[1] .. " is named", why, "MIXER_STOCK_CHANGED")
        T.eq("stock left in " .. case[1] .. " keeps the hold", SoilBlendMixer.status(w.token).held, true)
        setStock(w, 0, 0, 0)
        T.ok("control: once " .. case[1] .. " is empty the release works", reconcile(w) ~= nil)
    end

    local active = heldWorld()
    drain(active)
    drain(active)
    active.mixer.spec_fillUnit.fillTrigger.isFilling = true
    local reads = 0
    active.mixer.getFillUnitFillLevel = function(self, index)
        reads = reads + 1
        self.spec_fillUnit.fillTrigger.isFilling = false
        return Vehicle.getFillUnitFillLevel(self, index)
    end
    local report, why = reconcile(active)
    T.eq("a native fill running at the start refuses the release", report, nil)
    T.eq("a native fill running at the start is named", why, "MIXER_FILL_ACTIVE")
    T.eq("the refusal comes before any stock is read", reads, 0)
    T.eq("the refused release keeps the hold", SoilBlendMixer.status(active.token).held, true)

    local late = heldWorld()
    drain(late)
    drain(late)
    late.mixer.getFillUnitFillLevel = function(self, index)
        self.spec_fillUnit.fillTrigger.isFilling = true
        return Vehicle.getFillUnitFillLevel(self, index)
    end
    local lateReport, lateWhy = reconcile(late)
    T.eq("a native fill that starts during the release refuses it", lateReport, nil)
    T.eq("a native fill that starts during the release is named", lateWhy, "MIXER_FILL_ACTIVE")
    T.eq("the refused release keeps the hold", SoilBlendMixer.status(late.token).held, true)
    late.mixer.getFillUnitFillLevel = nil
    late.mixer.spec_fillUnit.fillTrigger.isFilling = false
    T.ok("control: once the fill stops the release works", reconcile(late) ~= nil)

    local swapped = heldWorld()
    drain(swapped)
    drain(swapped)
    swapped.mixer.getFillUnitFillLevel = function(self, index)
        self.spec_fillUnit.fillTrigger = { isFilling = false }
        return Vehicle.getFillUnitFillLevel(self, index)
    end
    local swappedReport, swappedWhy = reconcile(swapped)
    T.eq("a trigger replaced during the release refuses it", swappedReport, nil)
    T.eq("a trigger replaced during the release is named", swappedWhy, "MIXER_FILL_ACTIVE")
end)

section("the release report calls a difference a volume only above the tolerance", function()
    local before = { { level = 700, fill = aIndex }, { level = 500, fill = bIndex }, { level = 100, fill = blendIndex } }
    local function e(litres, fill)
        return { litres = litres, fill = fill, surplus = 0, uncertain = false, unverified = false }
    end
    local w = makeWorld()
    setStock(w, 0, 0, 0)
    T.eq("setup: a hold with a record is restored",
        SoilBlendMixer.restoreHold(w.token, "MIXER_PARTIAL_TRANSFER", before, before,
            { e(700 - 0.00005, aIndex), e(500 - 0.0002, bIndex), e(100, blendIndex) }), true)
    local report = reconcile(w)
    T.ok("the restored hold releases", report ~= nil)
    report = report or { slots = { {}, {}, {} } }
    T.eq("a difference of 5e-5 is within the tolerance", report.slots[1].volume, false)
    T.eq("a difference of 2e-4 is a volume difference", report.slots[2].volume, true)
    T.eq("an exact recovery is not a volume difference", report.slots[3].volume, false)
    T.near("the small difference is still reported", report.slots[1].difference, 0.00005, 1e-9)
    T.near("the larger difference is reported", report.slots[2].difference, 0.0002, 1e-9)
end)

section("a drained held mixer's outlet answers without raising", function()
    local w = heldWorld()
    drain(w)
    drain(w)
    local rec = trailer()
    enter(w, rec)
    local ok, active = pcall(w.trigger.getIsActivatable, w.trigger, rec)
    T.eq("a drained outlet answers the activatable question", ok, true)
    T.eq("a drained outlet is not activatable", active, false)
    local typeOk, fillType = pcall(w.trigger.getCurrentFillType, w.trigger)
    T.eq("a drained outlet answers the fill type question", typeOk, true)
    T.eq("a drained outlet offers no product", fillType, FillType.UNKNOWN)
    T.eq("the drained outlet is back on its home compartment", w.trigger.fillUnitIndex, 3)
    T.eq("a drained outlet gives nothing", (pump(rec)), 0)
end)

local server = { getIsServer = function() return true end }
local peer = { getIsServer = function() return false end }
local target
NetworkUtil = {
    writeNodeObject = function(stream, object) streamWriteUInt8(stream, object == target and 42 or 0) end,
    readNodeObject = function(stream) if streamReadUInt8(stream) == 42 then return target end end,
}
local function has(text, needle) return type(text) == "string" and text:find(needle, 1, true) ~= nil end
local function runRequest(w, inspect)
    target = w.mixer
    local stream = _sfMockStream()
    RFBlendMixerRequestEvent.new(w.mixer, inspect):writeStream(stream)
    RFBlendMixerRequestEvent.emptyNew():readStream(stream, w.connection)
    T.eq("the request wire is complete", _sfStreamFaults(stream), 0)
    return w.replies[#w.replies]
end
local function readReply(reply)
    local warning
    g_currentMission.showBlinkingWarning = function(_, text) warning = text end
    local stream = _sfMockStream()
    local recordsFloat = streamWriteFloat32
    streamWriteFloat32 = function(s, value)
        recordsFloat(s, string.unpack("f", string.pack("f", value)))
    end
    reply:writeStream(stream)
    streamWriteFloat32 = recordsFloat
    local saved = g_server
    g_server, g_client = nil, { getServerConnection = function() return server end }
    RFBlendMixerReplyEvent.emptyNew():readStream(stream, server)
    g_server, g_client = saved, nil
    T.eq("the reply wire is complete", _sfStreamFaults(stream), 0)
    return warning
end

section("inspection and release wording", function()
    local w = makeWorld()
    mixHold(w, "half")
    drain(w)
    local reply = runRequest(w, true)
    T.eq("a held mixer with stock inspects as kind 2", reply and reply.result.kind, 2)
    T.ok("the inspection carries the recovery record", reply and reply.result.ledger ~= nil)
    local text = reply and readReply(reply)
    T.ok("the inspection lists what was recovered",
        has(text, "Recovered through the outlet: 0.00 / 0.00 / 500.00 L."), tostring(text))
    T.ok("the inspection keeps the stock to restore", has(text, "Stock to restore now"), tostring(text))
    T.ok("the inspection offers the outlet as a way to recover",
        has(text, "draw the remaining stock out through the output outlet"), tostring(text))
    T.eq("a clean record has no uncertainty wording", has(text, "uncertain"), false)
    T.eq("a clean record has no fault wording", has(text, "outlet fault") or has(text, "outlet is stopped"), false)

    drain(w)
    w.mixer.dirtyMask = nil
    reply = runRequest(w, true)
    T.eq("a drained held mixer replies with the release", reply and reply.result.kind, 4)
    text = reply and readReply(reply)
    T.ok("the release lists before, recovered and difference",
        has(text, "Mixer released. Before (A / B / Output): 700.00 / 500.00 / 0.00 L. Recovered: 200.00 / 0.00 / 500.00 L. Difference: +500.00 / +500.00 / -500.00 L."),
        tostring(text))
    T.ok("the release says nothing is recreated", has(text, "Any difference is reported, never recreated."), tostring(text))
    T.eq("the release never claims verification", has(text, "verified"), false)
    T.eq("a clean release has no uncertainty wording", has(text, "uncertain"), false)
    T.eq("the release replicates", w.spec.held, false)
    T.eq("the release marks the dirty flag", w.mixer.dirtyMask, 4)

    local fractional = makeWorld({ a = 700.123456, b = 500.654321 })
    mixHold(fractional, "half")
    drain(fractional)
    drain(fractional)
    text = readReply(runRequest(fractional, true))
    T.ok("a fractional release is shown to two decimals",
        has(text, "Before (A / B / Output): 700.12 / 500.65 / 0.00 L. Recovered: 199.47 / 0.00 / 500.65 L. Difference: +500.65 / +500.65 / -500.65 L."),
        tostring(text))

    local swapped = makeWorld()
    mixHold(swapped, "blocked")
    swapped.units[1].level, swapped.units[1].type = 0, 0
    swapped.units[1].type, swapped.units[1].level = bIndex, 40
    drain(swapped)
    text = readReply(runRequest(swapped, true))
    T.ok("a product difference is called out by compartment", has(text, "Product differs in: A."), tostring(text))
    T.ok("a product difference still says it released", has(text, "Mixer released."), tostring(text))

    local u = faultedWorld("nodebit")
    u.mixer.getFillUnitFillLevel = function() return nil end
    reply = runRequest(u, true)
    T.eq("a blind inspection is still an inspection", reply and reply.result.kind, 2)
    text = reply and readReply(reply)
    T.ok("a blind inspection says the stock could not be read",
        has(text, "Current stock could not be read. The mixer stays held."), tostring(text))
    T.ok("a blind inspection says the outlet is stopped",
        has(text, "The outlet is stopped until the stock can be read."), tostring(text))
    T.eq("a blind inspection acknowledges nothing", has(text, "acknowledged"), false)
    T.eq("the fault still stands", SoilBlendMixer.status(u.token).fault, "MIXER_PARTIAL_TRANSFER")
    u.mixer.getFillUnitFillLevel = nil
    reply = runRequest(u, true)
    text = reply and readReply(reply)
    T.ok("a readable inspection acknowledges the fault",
        has(text, "The outlet fault was acknowledged and recovery can continue."), tostring(text))
    T.ok("an uncertain record is called uncertain", has(text, "Some recovered quantities are uncertain."), tostring(text))
    T.eq("a readable record is not called unreadable", has(text, "could not be read back"), false)
    T.eq("the fault is gone after the acknowledgement", SoilBlendMixer.status(u.token).fault, nil)
    setStock(u, 0, 0, 0)
    reply = runRequest(u, true)
    T.eq("the uncertain mixer then releases", reply and reply.result.kind, 4)
    text = reply and readReply(reply)
    T.ok("the release repeats that the totals are not confirmed",
        has(text, "Some quantities are uncertain, so the totals are not confirmed."), tostring(text))
    T.eq("an uncertain release never claims verification", has(text, "verified"), false)

    local v = faultedWorld("unreadable")
    text = readReply(runRequest(v, true))
    T.ok("an unreadable transfer is called unreadable",
        has(text, "Some recovered quantities could not be read back."), tostring(text))

    local held = makeWorld()
    mixHold(held, "half")
    local writes = nativeWrites(held)
    reply = runRequest(held, false)
    T.eq("a mix request while held is a plain refusal", reply and reply.result.kind, 3)
    T.eq("a mix request while held names the hold", reply and reply.result.code, 11)
    T.eq("a mix request while held writes nothing", nativeWrites(held), writes)
    T.eq("the hold refusal keeps its wording", readReply(reply),
        "Transfer held. Inspect the stock at the mixer before continuing.")
end)

section("the faulted state is replicated", function()
    local w = makeWorld()
    mixHold(w, "half")
    local rec = trailer()
    enter(w, rec)
    w.mixer.dirtyMask = nil
    inject(w, rec, "nodebit")
    pump(rec)
    heal(w, rec)
    T.eq("a fault is replicated state", w.spec.faulted, true)
    T.eq("a new fault marks the dirty flag", w.mixer.dirtyMask, 4)
    local faultUpdate = _sfMockStream()
    local watcher = { [specName] = {} }
    SFBlendMixer.onWriteUpdateStream(w.mixer, faultUpdate, peer, w.mixer.dirtyMask)
    SFBlendMixer.onReadUpdateStream(watcher, faultUpdate, 0, server)
    T.eq("an existing peer learns the new fault from the update stream", watcher[specName].faulted, true)
    T.eq("an existing peer learns the hold from the update stream", watcher[specName].held, true)
    T.eq("the fault update stream has no field underflow", _sfStreamFaults(faultUpdate), 0)
    local stream = _sfMockStream()
    SFBlendMixer.onWriteStream(w.mixer, stream, peer)
    local late = { [specName] = {} }
    SFBlendMixer.onReadStream(late, stream, server)
    T.eq("a late joiner learns the hold", late[specName].held, true)
    T.eq("a late joiner learns the fault", late[specName].faulted, true)
    T.eq("a late joiner learns the carrier is available", late[specName].unavailable, false)
    T.eq("the full state stream has no field underflow", _sfStreamFaults(stream), 0)

    w.mixer.dirtyMask = nil
    SFBlendMixer.respond(w.mixer, w.connection, true)
    T.eq("an acknowledgement clears the replicated fault", w.spec.faulted, false)
    T.eq("an acknowledgement marks the dirty flag", w.mixer.dirtyMask, 4)
    local update = _sfMockStream()
    SFBlendMixer.onWriteUpdateStream(w.mixer, update, peer, w.mixer.dirtyMask)
    SFBlendMixer.onReadUpdateStream(late, update, 0, server)
    T.eq("an existing peer sees the fault clear", late[specName].faulted, false)
    T.eq("an existing peer still sees the hold", late[specName].held, true)
    T.eq("the update stream has no field underflow", _sfStreamFaults(update), 0)

    local quiet = _sfMockStream()
    SFBlendMixer.onWriteUpdateStream(w.mixer, quiet, peer, 0)
    late[specName].faulted = true
    SFBlendMixer.onReadUpdateStream(late, quiet, 0, server)
    T.eq("an unchanged mixer sends no state", late[specName].faulted, true)
    T.eq("the quiet update stream has no field underflow", _sfStreamFaults(quiet), 0)

    local healthy = makeWorld()
    local clean = _sfMockStream()
    SFBlendMixer.onWriteStream(healthy.mixer, clean, peer)
    local fresh = { [specName] = {} }
    SFBlendMixer.onReadStream(fresh, clean, server)
    T.eq("a healthy mixer is not held on the wire", fresh[specName].held, false)
    T.eq("a healthy mixer is not faulted on the wire", fresh[specName].faulted, false)
    T.eq("the healthy stream has no field underflow", _sfStreamFaults(clean), 0)
end)

section("a client replica agrees with the server", function()
    local scenarios = {
        { name = "a healthy mixer", held = false, activatable = true, fill = blendIndex, served = 3,
            build = function() local w = makeWorld(); setStock(w, 700, 500, 300, blendIndex); return w end },
        { name = "a held mixer with output", held = true, activatable = true, fill = blendIndex, served = 3,
            build = function() local w = makeWorld(); mixHold(w, "half"); return w end },
        { name = "a held mixer without output", held = true, activatable = true, fill = aIndex, served = 1,
            build = function() local w = makeWorld(); mixHold(w, "blocked"); return w end },
        { name = "a faulted mixer", held = true, activatable = false,
            build = function() return (faultedWorld("nodebit")) end },
        { name = "a contracting recipient on a held mixer", held = true, activatable = false, rec = { owner = 2 },
            contractor = true,
            build = function()
                local w = makeWorld()
                mixHold(w, "half")
                contractors[2] = { [1] = true }
                return w
            end },
        { name = "a saved incident without a carrier", held = true, unavailable = true, activatable = false,
            fill = FillType.UNKNOWN, served = 3,
            build = function()
                local f = faultedWorld("nodebit")
                local _, xml = save(f)
                local r = reload(xml, { extraUnit = true })
                setStock(r, 200, 0, 500)
                return r
            end },
    }
    for _, sc in ipairs(scenarios) do
        local w = sc.build()
        local rec = trailer(sc.rec)
        enter(w, rec)
        local seen = {
            registered = w.trigger.vehicleToFillUnitIndices[rec] ~= nil,
            activatable = w.trigger:getIsActivatable(rec),
            fill = w.trigger:getCurrentFillType(),
            served = served(w),
            index = w.trigger.fillUnitIndex,
        }
        local levels = {}
        for index = 1, 3 do levels[index] = { level = w.units[index].level, type = w.units[index].type } end
        local stream = _sfMockStream()
        SFBlendMixer.onWriteStream(w.mixer, stream, peer)
        T.eq(sc.name .. ": the server serves the home compartment index", seen.index, 3)
        T.eq(sc.name .. ": the server decision", seen.activatable, sc.activatable)
        if sc.fill ~= nil then T.eq(sc.name .. ": the server offers the expected product", seen.fill, sc.fill) end
        if sc.served ~= nil then T.eq(sc.name .. ": the server serves the expected compartment", seen.served, sc.served) end

        local c = makeWorld({ client = true })
        if sc.contractor then contractors[2] = { [1] = true } end
        for index = 1, 3 do c.units[index].level, c.units[index].type = levels[index].level, levels[index].type end
        SFBlendMixer.onReadStream(c.mixer, stream, server)
        T.eq(sc.name .. ": the replica learns the held state", c.spec.held, sc.held)
        T.eq(sc.name .. ": the replica has no live transaction", c.spec.token, nil)
        local crec = trailer(sc.rec)
        enter(c, crec)
        T.eq(sc.name .. ": the replica registers the recipient alike",
            c.trigger.vehicleToFillUnitIndices[crec] ~= nil, seen.registered)
        T.eq(sc.name .. ": the replica activates alike", c.trigger:getIsActivatable(crec), seen.activatable)
        T.eq(sc.name .. ": the replica offers the same product", c.trigger:getCurrentFillType(), seen.fill)
        T.eq(sc.name .. ": the replica serves the same compartment", served(c), seen.served)
        T.eq(sc.name .. ": the replica leaves the home compartment index", c.trigger.fillUnitIndex, 3)
        if sc.held and not sc.unavailable then
            T.eq(sc.name .. ": a held replica never moves stock", c.trigger:fillVehicle(crec, 100, 1000), 0)
            T.eq(sc.name .. ": a held replica writes no mixer stock", #c.mixer.history, 0)
            T.eq(sc.name .. ": a held replica writes no recipient stock", #crec.history, 0)
        end
    end
end)

section("the interaction names the outlet fault", function()
    local preview = makeWorld({ interaction = true })
    T.eq("preview registration has an action before addActivatable", preview.registeredActivateText, "Mix fungicide")
    local w = makeWorld({ interaction = true })
    T.eq("spawned trailer registration has an action before addActivatable", w.registeredActivateText, "Mix fungicide")
    T.ok("the interaction is registered on the client", w.interaction ~= nil)
    local item = w.interaction or { getIsActivatable = function() return false end }
    T.eq("a healthy mixer is activatable", item:getIsActivatable(), true)
    T.eq("a healthy mixer offers a mix", item.activateText, "Mix fungicide")
    mixHold(w, "half")
    T.eq("a held mixer is activatable", item:getIsActivatable(), true)
    T.eq("a held mixer offers the inspection", item.activateText, "Inspect mixer / verify repair")
    local rec = trailer()
    enter(w, rec)
    inject(w, rec, "nodebit")
    pump(rec)
    heal(w, rec)
    T.eq("a faulted mixer is activatable", item:getIsActivatable(), true)
    T.eq("a faulted mixer names the outlet fault", item.activateText, "Inspect mixer / outlet fault")
    local warned
    g_currentMission.showBlinkingWarning = function(_, text) warned = text end
    item:run()
    T.ok("running the fault interaction acknowledges it",
        has(warned, "The outlet fault was acknowledged and recovery can continue."), tostring(warned))
    T.eq("the fault is cleared on the server", SoilBlendMixer.status(w.token).fault, nil)
    T.eq("the held mixer offers the inspection again", item:getIsActivatable() and item.activateText,
        "Inspect mixer / verify repair")
    local foreign = makeWorld({ interaction = true })
    mixHold(foreign, "half")
    foreign.player.farmId = 2
    T.eq("a foreign farm is not offered the mixer", foreign.interaction:getIsActivatable(), false)
end)

section("the outlet is an instance override of the native trigger", function()
    local nativeFill, nativeActivatable = FillTrigger_mt.fillVehicle, FillTrigger_mt.getIsActivatable
    local nativeType = FillTrigger_mt.getCurrentFillType
    local w = makeWorld()
    T.eq("the mixer's own trigger is overridden",
        rawget(w.trigger, "fillVehicle") ~= nil and rawget(w.trigger, "getIsActivatable") ~= nil
            and rawget(w.trigger, "getCurrentFillType") ~= nil, true)
    T.eq("the shared trigger class is untouched",
        FillTrigger_mt.fillVehicle == nativeFill and FillTrigger_mt.getIsActivatable == nativeActivatable
            and FillTrigger_mt.getCurrentFillType == nativeType, true)
    local other = newTrigger(w.mixer, 3, 150)
    T.eq("another trigger is not overridden",
        rawget(other, "fillVehicle") == nil and rawget(other, "getIsActivatable") == nil
            and rawget(other, "getCurrentFillType") == nil, true)
    T.eq("the outlet keeps the native rate", w.trigger.fillLitersPerSecond, 150)
    T.eq("the outlet keeps the native home compartment", w.trigger.fillUnitIndex, 3)
    T.eq("the outlet keeps the native enabled flag", w.trigger.isEnabled, true)
    T.eq("the outlet keeps its source", w.trigger.sourceObject, w.mixer)
end)

section("a reloaded held carrier without authority never fills natively", function()
    for _, kind in ipairs({ "nodebit", "unreadable" }) do
        local f = faultedWorld(kind)
        local _, xml = save(f)
        local r = reload(xml, { extraUnit = true })
        setStock(r, 200, 0, 500)
        local rec = trailer()
        enter(r, rec)
        T.eq(kind .. ": the reloaded carrier has no token", r.spec.token, nil)
        T.eq(kind .. ": activation is refused", r.trigger:getIsActivatable(rec), false)
        T.eq(kind .. ": a direct fill moves nothing", r.trigger:fillVehicle(rec, 100, 1000), 0)
        T.near(kind .. ": automatic ticks move nothing", (pump(rec)), 0, 1e-9)
        T.eq(kind .. ": the output stock is untouched", r.units[3].level, 500)
    end
    local h = makeWorld()
    h.spec.unavailable = true
    setStock(h, 0, 0, 500)
    local rec = trailer()
    enter(h, rec)
    T.ok("a healthy carrier without authority still delegates to the native outlet", pump(rec) > 0)
end)

section("a one-sided read failure keeps the side that was measured", function()
    for _, case in ipairs({ { "mixer unreadable", "unreadable", true, false },
                            { "recipient unreadable", "unreadablerec", false, true } }) do
        local name = case[1]
        local f = faultedWorld(case[2])
        local live = SoilBlendMixer.status(f.spec.token)
        local entry = live and live.ledger and live.ledger[3]
        T.ok(name .. ": the live record exists", entry ~= nil)
        entry = entry or {}
        T.eq(name .. ": the debit-unknown flag", entry.debitUnknown, case[3])
        T.eq(name .. ": the credit-unknown flag", entry.creditUnknown, case[4])
        T.eq(name .. ": the record is unverified", entry.unverified, true)
        if case[3] then
            T.near(name .. ": the measured recipient credit is kept", entry.credited or -1, 150, 1e-9)
            T.near(name .. ": no debit is invented", entry.litres or -1, 0, 1e-9)
        else
            T.ok(name .. ": the measured mixer debit is kept", (entry.litres or 0) > 0)
            T.near(name .. ": no credit is invented", entry.credited or -1, 0, 1e-9)
        end
        T.near(name .. ": no surplus is invented", entry.surplus or -1, 0, 1e-9)
        local seen
        f.connection.sendEvent = function(_, event) seen = event end
        SFBlendMixer.respond(f.mixer, f.connection, true)
        local reply = seen and seen.result and seen.result.ledger and seen.result.ledger[3] or {}
        T.eq(name .. ": the reply carries the debit-unknown flag", reply.debitUnknown, case[3])
        T.eq(name .. ": the reply carries the credit-unknown flag", reply.creditUnknown, case[4])
        local _, xml = save(f)
        local r = reload(xml, { extraUnit = true })
        local kept = r.spec.savedHold and r.spec.savedHold.ledger and r.spec.savedHold.ledger[3] or {}
        T.eq(name .. ": the saved record keeps the debit-unknown flag", kept.debitUnknown, case[3])
        T.eq(name .. ": the saved record keeps the credit-unknown flag", kept.creditUnknown, case[4])
        T.near(name .. ": the saved record keeps the credit", kept.credited or -1, entry.credited or 0, 1e-6)
    end
end)

-- The mixer debit and the recipient credit are separate measurements. Each is shown on
-- its own, a side that could not be measured is "?" (never 0), and a figure that depends
-- on an unmeasured side is "?" too. Every case below reads the text a remote player sees:
-- the real Reply is written to a stream, read back and displayed.
local function marks(text)
    return select(2, (text or ""):gsub("%?", ""))
end
local function sentences(label, text, list)
    for _, sentence in ipairs(list) do
        T.ok(label .. ": says " .. sentence, has(text, sentence), tostring(text))
    end
end
local function bothUnreadable()
    local w = makeWorld()
    mixHold(w, "half")
    local rec = trailer()
    enter(w, rec)
    inject(w, rec, "unreadable")
    inject(w, rec, "unreadablerec")
    pump(rec)
    heal(w, rec)
    return w, rec
end
local UNMEASURED = "A quantity shown as ? could not be measured."

section("inspection shows the debit and the credit as separate measurements", function()
    local cases = {
        { name = "mixer unreadable", world = function() return faultedWorld("unreadable") end,
          recovered = "0.00 / 0.00 / ?", received = "0.00 / 0.00 / 150.00", unknown = 1 },
        { name = "recipient unreadable", world = function() return faultedWorld("unreadablerec") end,
          recovered = "0.00 / 0.00 / 150.00", received = "0.00 / 0.00 / ?", unknown = 1 },
        { name = "both unreadable", world = bothUnreadable,
          recovered = "0.00 / 0.00 / ?", received = "0.00 / 0.00 / ?", unknown = 2 },
    }
    for _, case in ipairs(cases) do
        local name = case.name
        local want = { "Recovered through the outlet: " .. case.recovered .. " L.",
            "Received by the recipients: " .. case.received .. " L.", UNMEASURED,
            "Some recovered quantities could not be read back." }
        local function check(label, text)
            T.ok(name .. ": " .. label .. " displays", type(text) == "string")
            sentences(name .. ": " .. label, text, want)
            T.eq(name .. ": " .. label .. " prints a question mark only for what was not measured",
                marks(text), case.unknown + 1)
            T.eq(name .. ": " .. label .. " never prints a zero for the unmeasured output",
                has(text, "Recovered through the outlet: 0.00 / 0.00 / 0.00 L.")
                    or has(text, "Received by the recipients: 0.00 / 0.00 / 0.00 L."), false)
        end
        local w = case.world()
        local left = stock(w)
        local _, xml = save(w)
        check("the live inspection", readReply(runRequest(w, true)))

        local fresh = reload(xml)
        setStock(fresh, left[1], left[2], left[3])
        check("the reloaded inspection", readReply(runRequest(fresh, true)))

        local orphan = reload(xml, { extraUnit = true })
        check("the inspection of a saved incident", readReply(runRequest(orphan, true)))
        T.eq(name .. ": the carrier-less record was not rebuilt as exact zeros",
            orphan.spec.savedHold and orphan.spec.savedHold.ledger and orphan.spec.savedHold.ledger[3].unverified, true)
    end
end)

section("release shows the debit and the credit as separate measurements", function()
    local cases = {
        { name = "mixer unreadable", world = function() return faultedWorld("unreadable") end,
          recovered = "200.00 / 0.00 / ?", difference = "+500.00 / +500.00 / ?",
          received = "200.00 / 0.00 / 500.00", unknown = 3 },
        { name = "recipient unreadable", world = function() return faultedWorld("unreadablerec") end,
          recovered = "200.00 / 0.00 / 500.00", difference = "+500.00 / +500.00 / -500.00",
          received = "200.00 / 0.00 / ?", unknown = 2 },
        { name = "both unreadable", world = bothUnreadable,
          recovered = "200.00 / 0.00 / ?", difference = "+500.00 / +500.00 / ?",
          received = "200.00 / 0.00 / ?", unknown = 4 },
    }
    for _, case in ipairs(cases) do
        local name = case.name
        local function release(label, w)
            runRequest(w, true)
            drain(w)
            drain(w)
            T.eq(name .. ": " .. label .. " the mixer is drained", stock(w)[1] + stock(w)[2] + stock(w)[3], 0)
            w.mixer.dirtyMask = nil
            local reply = runRequest(w, true)
            T.eq(name .. ": " .. label .. " replies with the release", reply and reply.result.kind, 4)
            local text = reply and readReply(reply)
            T.ok(name .. ": " .. label .. " displays", type(text) == "string")
            sentences(name .. ": " .. label, text, {
                "Mixer released. Before (A / B / Output): 700.00 / 500.00 / 0.00 L.",
                "Recovered: " .. case.recovered .. " L.", "Difference: " .. case.difference .. " L.",
                "Received by the recipients: " .. case.received .. " L.", UNMEASURED })
            T.eq(name .. ": " .. label .. " prints a question mark only for what was not measured",
                marks(text), case.unknown)
            T.eq(name .. ": " .. label .. " never calls the totals verified", has(text, "verified"), false)
            T.eq(name .. ": " .. label .. " keeps the uncertainty wording",
                has(text, "Some quantities are uncertain, so the totals are not confirmed."), true)
            T.eq(name .. ": " .. label .. " clears the hold", SoilBlendMixer.status(w.token).held, false)
            return reply
        end
        local w = case.world()
        local left = stock(w)
        local _, xml = save(w)
        release("the live release", w)
        local fresh = reload(xml)
        setStock(fresh, left[1], left[2], left[3])
        release("the reloaded release", fresh)
    end
    local clean = makeWorld()
    mixHold(clean, "half")
    drain(clean)
    drain(clean)
    local text = readReply(runRequest(clean, true))
    T.ok("a fully measured release shows the credit beside the debit",
        has(text, "Received by the recipients: 200.00 / 0.00 / 500.00 L."), tostring(text))
    T.eq("a fully measured release has no question mark", marks(text), 0)
    T.eq("a fully measured release has no unmeasured wording", has(text, UNMEASURED), false)
end)

section("an internal failure leaves both sides of the stock unknown", function()
    local w = heldWorld()
    local rec = trailer()
    local realAbs = math.abs
    local ok, err = pcall(function()
        probe(w, rec, function()
            w.units[3].level = 400
            rec.units[1].type, rec.units[1].level = blendIndex, 100
            math.abs = nil
            return 100
        end)
    end)
    math.abs = realAbs
    T.ok("the recovery itself does not raise", ok, tostring(err))
    local text = readReply(runRequest(w, true))
    T.ok("the inspection displays", type(text) == "string")
    sentences("an internal failure", text, { "Recovered through the outlet: 0.00 / 0.00 / ? L.",
        "Received by the recipients: 0.00 / 0.00 / ? L.", UNMEASURED })
    T.eq("an internal failure prints a question mark only for the stock it could not read", marks(text), 3)
end)

section("a release prints a difference below the display precision as an unsigned zero", function()
    local before = { { level = 700, fill = aIndex }, { level = 500, fill = bIndex }, { level = 100, fill = blendIndex } }
    local function e(litres, fill)
        return { litres = litres, fill = fill, surplus = 0, uncertain = false, unverified = false }
    end
    local w = makeWorld()
    setStock(w, 0, 0, 0)
    T.eq("setup: a hold with sub-display differences is restored",
        SoilBlendMixer.restoreHold(w.token, "MIXER_PARTIAL_TRANSFER", before, before,
            { e(700.003, aIndex), e(500 - 0.003, bIndex), e(100, blendIndex) }), true)
    local reply = runRequest(w, true)
    T.eq("the restored hold replies with the release", reply and reply.result.kind, 4)
    local text = reply and readReply(reply)
    T.ok("the release displays", type(text) == "string")
    sentences("a sub-display release", text, { "Difference: +0.00 / +0.00 / +0.00 L." })
    T.eq("a sub-display release never prints a negative zero", has(text, "-0.00"), false)
end)

section("each new sentence asks the translation gate for its own key", function()
    local realI18n = g_i18n
    g_i18n = { hasText = function() return true end,
        getText = function(_, key) return "<" .. key .. ":%s>" end }
    local ok, err = pcall(function()
        local function asks(label, text, keys)
            T.ok(label .. " displays", type(text) == "string")
            for _, key in ipairs(keys) do
                T.ok(label .. " asks for " .. key, has(text, "<" .. key .. ":"), tostring(text))
            end
        end
        asks("a faulted inspection", readReply(runRequest(faultedWorld("unreadable"), true)),
            { "sf_blend_mixer_recovered", "sf_blend_mixer_received", "sf_blend_mixer_unmeasured" })
        local held = makeWorld()
        mixHold(held, "half")
        drain(held)
        asks("a held inspection", readReply(runRequest(held, true)),
            { "sf_blend_mixer_recovered", "sf_blend_mixer_received", "sf_blend_mixer_outlet_reenter" })
        local released = faultedWorld("unreadable")
        runRequest(released, true)
        drain(released)
        drain(released)
        released.mixer.dirtyMask = nil
        asks("a release", readReply(runRequest(released, true)),
            { "sf_blend_mixer_received", "sf_blend_mixer_unmeasured" })
    end)
    g_i18n = realI18n
    T.ok("the key checks run to completion", ok, tostring(err))
end)

section("a held mixer whose trigger cannot be lent is closed", function()
    local free = makeWorld({ noTrigger = "unit" })
    local freeRec = trailer()
    enter(free, freeRec)
    T.ok("control: the same trigger fills natively when nothing is held", pump(freeRec) > 0)

    local w = makeWorld({ noTrigger = "unit" })
    local rec = trailer()
    enter(w, rec)
    mixHold(w, "half")
    setStock(w, 200, 300, 500)
    T.eq("the hold is real", SoilBlendMixer.status(w.token).held, true)
    T.eq("the carrier has its token", w.spec.token ~= nil and w.spec.unavailable == false, true)
    T.eq("the trigger is recorded as not lendable", w.spec.outletLends, false)
    T.eq("a held server with a trigger it cannot lend refuses activation", w.trigger:getIsActivatable(rec), false)
    T.eq("a held server with a trigger it cannot lend names no product", w.trigger:getCurrentFillType(), FillType.UNKNOWN)
    T.eq("a held server with a trigger it cannot lend fills nothing", w.trigger:fillVehicle(rec, 100, 1000), 0)
    T.near("automatic ticks move nothing through it", (pump(rec)), 0, 1e-9)
    T.eq("no stock moved", stock(w)[1] + stock(w)[2] + stock(w)[3], 1000)

    local client = makeWorld({ client = true, noTrigger = "unit" })
    local crec = trailer()
    T.eq("control: a replica's native trigger activates when nothing is held",
        client.trigger:getIsActivatable(crec), true)
    client.spec.held, client.spec.faulted = true, false
    T.eq("a held replica with a trigger it cannot lend refuses activation", client.trigger:getIsActivatable(crec), false)
    T.eq("a held replica with a trigger it cannot lend names no product", client.trigger:getCurrentFillType(), FillType.UNKNOWN)
    T.eq("a held replica never fills", client.trigger:fillVehicle(crec, 100, 1000), 0)
end)

section("an older record is decoded without inventing a measurement", function()
    local function entry(over)
        local e = { litres = 10, fill = aIndex, surplus = 2, uncertain = false, unverified = false }
        for key, value in pairs(over or {}) do e[key] = value end
        return e
    end
    local function record(over, slot)
        local l = { entry(), entry(), entry() }
        l[slot or 2] = entry(over)
        return l
    end
    local function decode(over, slot) return SoilBlendMixer.normalizeRecord(record(over, slot), nil) end

    local verified = decode({})
    T.ok("an older verified record is kept", verified ~= nil)
    verified = verified or { {}, {}, {} }
    for slot = 1, 3 do
        T.near("an older verified record rebuilds the credit in slot " .. slot, verified[slot].credited or -1, 12, 1e-12)
        T.eq("an older verified record has a known debit in slot " .. slot, verified[slot].debitUnknown, false)
        T.eq("an older verified record has a known credit in slot " .. slot, verified[slot].creditUnknown, false)
        T.eq("an older verified record stays verified in slot " .. slot, verified[slot].unverified, false)
    end
    local short = decode({ litres = 3, surplus = -9 })
    T.near("an older verified record never rebuilds a negative credit", short and short[2].credited or -1, 0, 1e-12)
    T.eq("a negative rebuild leaves the credit unknown", short and short[2].creditUnknown, true)
    T.eq("a negative rebuild keeps the debit known", short and short[2].debitUnknown, false)
    T.near("a negative rebuild keeps the debit", short and short[2].litres or -1, 3, 1e-12)
    local exact = decode({ litres = 3, surplus = -3 })
    T.eq("a legitimate exact-zero rebuild is a known zero", exact and exact[2].creditUnknown, false)

    local unverified = decode({ unverified = true, uncertain = true, litres = 4 })
    T.ok("an older unverified record is kept", unverified ~= nil)
    unverified = unverified or { {}, {}, {} }
    T.eq("an older unverified entry has an unknown debit", unverified[2].debitUnknown, true)
    T.eq("an older unverified entry has an unknown credit", unverified[2].creditUnknown, true)
    T.near("an older unverified entry invents no credit", unverified[2].credited, 0, 1e-12)
    T.eq("an older unverified entry stays unverified", unverified[2].unverified, true)
    T.eq("the older verified neighbour keeps its known pair", unverified[1].debitUnknown or unverified[1].creditUnknown, false)

    local sided = decode({ credited = 7, debitUnknown = true, creditUnknown = false, unverified = true, uncertain = true })
    T.ok("a one-sided new tuple is kept", sided ~= nil)
    sided = sided or { {}, {}, {} }
    T.near("a one-sided new tuple keeps its measured credit", sided[2].credited, 7, 1e-12)
    T.eq("a one-sided new tuple keeps the unknown debit", sided[2].debitUnknown, true)
    T.eq("a one-sided new tuple keeps the known credit", sided[2].creditUnknown, false)
    T.eq("a one-sided new tuple keeps its unverified flag", sided[2].unverified, true)
    local other = decode({ credited = 0, debitUnknown = false, creditUnknown = true, litres = 5,
        unverified = true, uncertain = true })
    T.eq("the other one-sided tuple keeps the known debit", other and other[2].debitUnknown, false)
    T.eq("the other one-sided tuple keeps the unknown credit", other and other[2].creditUnknown, true)
    T.near("the other one-sided tuple keeps the measured debit", other and other[2].litres or -1, 5, 1e-12)

    local contradiction = decode({ credited = 9, debitUnknown = false, creditUnknown = false,
        unverified = true, uncertain = true })
    T.eq("an unverified entry claiming both sides measured has an unknown debit",
        contradiction and contradiction[2].debitUnknown, true)
    T.eq("an unverified entry claiming both sides measured has an unknown credit",
        contradiction and contradiction[2].creditUnknown, true)
    T.near("an unverified entry claiming both sides measured keeps no credit",
        contradiction and contradiction[2].credited or -1, 0, 1e-12)

    local tuples = {
        { "a credit alone", { credited = 5 } },
        { "a debit flag alone", { debitUnknown = false } },
        { "a credit flag alone", { creditUnknown = true } },
        { "a credit and a debit flag", { credited = 5, debitUnknown = false } },
        { "a credit and a credit flag", { credited = 5, creditUnknown = false } },
        { "both flags without a credit", { debitUnknown = true, creditUnknown = true } },
    }
    for _, case in ipairs(tuples) do
        local copy = decode(case[2], 3)
        T.ok(case[1] .. " still gives a record", copy ~= nil)
        copy = copy or { {}, {}, {} }
        for slot = 1, 3 do
            T.eq(case[1] .. " is an incomplete tuple: slot " .. slot .. " is unverified", copy[slot].unverified, true)
            T.eq(case[1] .. ": slot " .. slot .. " has an unknown debit", copy[slot].debitUnknown, true)
            T.eq(case[1] .. ": slot " .. slot .. " has an unknown credit", copy[slot].creditUnknown, true)
            T.eq(case[1] .. ": slot " .. slot .. " invents no litres", copy[slot].litres, 0)
            T.eq(case[1] .. ": slot " .. slot .. " invents no credit", copy[slot].credited, 0)
        end
    end

    local malformed = {
        { "a negative credit", { credited = -1, debitUnknown = false, creditUnknown = false } },
        { "a text credit", { credited = "7", debitUnknown = false, creditUnknown = false } },
        { "an infinite credit", { credited = math.huge, debitUnknown = false, creditUnknown = false } },
        { "an undefined credit", { credited = 0 / 0, debitUnknown = false, creditUnknown = false } },
        { "a text debit flag", { credited = 5, debitUnknown = "no", creditUnknown = false } },
        { "a numeric credit flag", { credited = 5, debitUnknown = false, creditUnknown = 0 } },
    }
    for _, case in ipairs(malformed) do
        local copy = decode(case[2], 1)
        T.ok(case[1] .. " still gives a record", copy ~= nil)
        copy = copy or { {}, {}, {} }
        for slot = 1, 3 do
            T.eq(case[1] .. ": slot " .. slot .. " is unverified", copy[slot].unverified, true)
            T.eq(case[1] .. ": slot " .. slot .. " has an unknown debit", copy[slot].debitUnknown, true)
            T.eq(case[1] .. ": slot " .. slot .. " has an unknown credit", copy[slot].creditUnknown, true)
            T.eq(case[1] .. ": slot " .. slot .. " invents no litres", copy[slot].litres, 0)
        end
    end

    local seen = SoilBlendMixer.normalizeRecord("junk", nil)
    T.eq("an untrusted record has an unknown debit", seen and seen[1].debitUnknown, true)
    T.eq("an untrusted record has an unknown credit", seen and seen[1].creditUnknown, true)
end)

section("an older or damaged saved record is shown with the right sides unknown", function()
    local clean = makeWorld()
    mixHold(clean, "half")
    drain(clean)
    local nodebit = faultedWorld("nodebit")
    local flagged = faultedWorld("unreadable")
    local sideKeys = { "credited", "debitUnknown", "creditUnknown" }
    local function strip(store)
        for slot = 1, 3 do
            for _, field in ipairs(sideKeys) do store[ledgerKey(slot, field)] = nil end
        end
    end
    local function shown(world, edit, label)
        local store, xml = save(world)
        edit(store)
        local f = reload(xml)
        local left = stock(world)
        setStock(f, left[1], left[2], left[3])
        local status = SoilBlendMixer.status(f.token)
        T.eq(label .. ": the hold still reloads", status.held, true)
        T.ok(label .. ": a record is kept", status.ledger ~= nil)
        local text = readReply(runRequest(f, true))
        T.ok(label .. ": it displays", type(text) == "string")
        return text, status.ledger or { {}, {}, {} }, status
    end

    local text, ledger = shown(clean, strip, "an older verified record")
    sentences("an older verified record", text, { "Recovered through the outlet: 0.00 / 0.00 / 500.00 L.",
        "Received by the recipients: 0.00 / 0.00 / 500.00 L." })
    T.eq("an older verified record prints no question mark", marks(text), 0)
    T.eq("an older verified record has no unmeasured wording", has(text, UNMEASURED), false)
    T.near("an older verified record keeps its paired credit", ledger[3].credited, 500, 1e-6)

    text, ledger = shown(nodebit, strip, "an older partial-transfer record")
    sentences("an older partial-transfer record", text, { "Recovered through the outlet: 0.00 / 0.00 / 0.00 L.",
        "Received by the recipients: 0.00 / 0.00 / 150.00 L." })
    T.eq("an older partial-transfer record prints no question mark", marks(text), 0)
    T.near("an older partial-transfer record rebuilds the credit from the surplus", ledger[3].credited, 150, 1e-6)

    text, ledger = shown(flagged, strip, "an older unverified record")
    sentences("an older unverified record", text, { "Recovered through the outlet: 0.00 / 0.00 / ? L.",
        "Received by the recipients: 0.00 / 0.00 / ? L.", UNMEASURED,
        "Some recovered quantities could not be read back." })
    T.eq("an older unverified record flags the output debit", ledger[3].debitUnknown, true)
    T.eq("an older unverified record flags the output credit", ledger[3].creditUnknown, true)
    T.eq("an older unverified record leaves a measured neighbour alone", ledger[1].debitUnknown, false)

    local partial = {
        { "a credit alone", { "debitUnknown", "creditUnknown" } },
        { "a debit flag alone", { "credited", "creditUnknown" } },
        { "a credit flag alone", { "credited", "debitUnknown" } },
        { "a credit and a debit flag", { "creditUnknown" } },
        { "a credit and a credit flag", { "debitUnknown" } },
        { "both flags", { "credited" } },
    }
    for _, case in ipairs(partial) do
        text, ledger = shown(flagged, function(store)
            for _, field in ipairs(case[2]) do store[ledgerKey(3, field)] = nil end
        end, case[1])
        sentences(case[1], text, { "Recovered through the outlet: ? / ? / ? L.",
            "Received by the recipients: ? / ? / ? L.", UNMEASURED })
        for slot = 1, 3 do
            T.eq(case[1] .. ": slot " .. slot .. " is unverified", ledger[slot].unverified, true)
            T.eq(case[1] .. ": slot " .. slot .. " invents no litres", ledger[slot].litres, 0)
        end
    end

    local damaged = {
        { "a negative credit", function(s) s[ledgerKey(3, "credited")] = -4 end },
        { "a text credit", function(s) s[ledgerKey(3, "credited")] = "lots" end },
        { "an undefined credit", function(s) s[ledgerKey(3, "credited")] = 0 / 0 end },
        { "a text debit flag", function(s) s[ledgerKey(3, "debitUnknown")] = "yes" end },
        { "a numeric credit flag", function(s) s[ledgerKey(3, "creditUnknown")] = 1 end },
    }
    for _, case in ipairs(damaged) do
        local status
        text, ledger, status = shown(flagged, case[2], case[1])
        sentences(case[1], text, { "Recovered through the outlet: ? / ? / ? L.",
            "Received by the recipients: ? / ? / ? L." })
        T.eq(case[1] .. ": the saved fault is neither invented nor cleared by the damage", status.fault,
            "MIXER_STOCK_UNVERIFIED")
        T.eq(case[1] .. ": slot 3 invents no litres", ledger[3].litres, 0)
    end

    text, ledger = shown(flagged, function(s)
        s[ledgerKey(3, "debitUnknown")], s[ledgerKey(3, "creditUnknown")] = false, false
    end, "a record claiming both sides were measured while unverified")
    sentences("an unverified record claiming both sides measured", text, {
        "Recovered through the outlet: 0.00 / 0.00 / ? L.", "Received by the recipients: 0.00 / 0.00 / ? L." })
    T.near("an unverified record claiming both sides measured keeps no credit", ledger[3].credited, 0, 1e-12)
end)

local function nonFinite(text)
    text = (text or ""):lower()
    return text:find("infinity", 1, true) ~= nil or text:find("[%s/]%-?inf[%s/%.]") ~= nil
        or text:find("[%s/]%-?nan[%s/%.]") ~= nil
end
-- A verified record from before the sides were kept apart has no stored credit, so the
-- credit is rebuilt as litres + surplus. A rebuilt credit that cannot be true (below zero
-- beyond float noise, or past what a float carries) is unknown, never a known zero or a
-- known infinity; the debit is read on its own and the unsupported difference is dropped.
section("a rebuilt credit that cannot be true is unknown and the debit is kept", function()
    local FLOAT32_MAX = 3.4028234663852886e38
    local function f32(x) return (string.unpack("f", string.pack("f", x))) end
    local function entry(over)
        local e = { litres = 10, fill = aIndex, surplus = 2, uncertain = false, unverified = false }
        for key, value in pairs(over or {}) do e[key] = value end
        return e
    end
    local function decode(over, slot)
        local l = { entry(), entry(), entry() }
        l[slot or 2] = entry(over)
        return SoilBlendMixer.normalizeRecord(l, nil)
    end
    local function finiteNumber(value) return type(value) == "number" and value == value and math.abs(value) < math.huge end

    local invalid = {
        { "a difference that overshoots the debit", { litres = 3, surplus = -9 }, 3 },
        { "a difference that barely overshoots a small debit", { litres = 3, surplus = -3.001 }, 3 },
        { "a difference that overshoots a large debit", { litres = 100000, surplus = -100001 }, 100000 },
        { "a debit and a difference that overflow when added", { litres = 1e308, surplus = 1e308 }, 1e308 },
        { "a difference past what a float carries", { litres = 3, surplus = 1e308 }, 3 },
        { "a debit past what a float carries that cancels", { litres = 1e308, surplus = -1e308 }, 1e308 },
        { "a debit past what a float carries alone", { litres = 1e308, surplus = 0 }, 1e308 },
        { "a credit twice the largest float", { litres = FLOAT32_MAX, surplus = FLOAT32_MAX }, FLOAT32_MAX },
        { "a debit just past the largest float", { litres = FLOAT32_MAX * (1 + 1e-9), surplus = -FLOAT32_MAX },
            FLOAT32_MAX * (1 + 1e-9) },
        { "a difference just past the largest float", { litres = FLOAT32_MAX, surplus = -FLOAT32_MAX * (1 + 1e-9) },
            FLOAT32_MAX },
        { "a difference several float steps past a large debit", { litres = 1000000, surplus = -1000000.4 }, 1000000 },
    }
    for _, case in ipairs(invalid) do
        local name = case[1]
        local copy = decode(case[2])
        T.ok(name .. ": a record is kept", copy ~= nil)
        copy = copy or { {}, {}, {} }
        local slot = copy[2]
        T.eq(name .. ": the credit is unknown", slot.creditUnknown, true)
        T.eq(name .. ": the debit stays known", slot.debitUnknown, false)
        T.eq(name .. ": the debit is kept", slot.litres, case[3])
        T.ok(name .. ": no infinite or undefined credit is kept", finiteNumber(slot.credited))
        T.eq(name .. ": no credit is invented", slot.credited, 0)
        T.eq(name .. ": the unsupported difference is dropped", slot.surplus, 0)
        T.eq(name .. ": the entry is uncertain", slot.uncertain, true)
        T.eq(name .. ": the entry could not be read back", slot.unverified, true)
        T.eq(name .. ": the product is kept", slot.fill, aIndex)
        for _, other in ipairs({ 1, 3 }) do
            T.near(name .. ": slot " .. other .. " keeps its rebuilt credit", copy[other].credited or -1, 12, 1e-12)
            T.eq(name .. ": slot " .. other .. " keeps both sides known",
                copy[other].debitUnknown or copy[other].creditUnknown, false)
            T.eq(name .. ": slot " .. other .. " keeps its difference", copy[other].surplus, 2)
            T.eq(name .. ": slot " .. other .. " stays verified", copy[other].unverified, false)
        end
        local again = SoilBlendMixer.normalizeRecord(copy, nil)
        T.eq(name .. ": a second pass keeps the credit unknown", again and again[2].creditUnknown, true)
        T.eq(name .. ": a second pass keeps the debit", again and again[2].litres, case[3])
        T.eq(name .. ": a second pass keeps the debit known", again and again[2].debitUnknown, false)
        T.eq(name .. ": a second pass invents no difference", again and again[2].surplus, 0)
    end

    local atBound = 1e-4 / (1 - 2 ^ -23)
    T.eq("control: the boundary case sits exactly on the float noise bound",
        -atBound == -(1e-4 + 2 ^ -23 * (0 + math.abs(-atBound))), true)
    local valid = {
        { "a legitimate exact zero", { litres = 3, surplus = -3 }, 0 },
        { "a legitimate positive credit", { litres = 10, surplus = 2 }, 12 },
        { "a credit equal to the debit", { litres = 7.5, surplus = 0 }, 7.5 },
        { "float noise on a small pair", { litres = 3, surplus = -3.00005 }, 0 },
        { "float noise on a rounded pair", { litres = f32(333.3), surplus = -333.3 }, 0 },
        { "float noise on a large pair", { litres = 100000, surplus = -100000.004 }, 0 },
        { "the largest credit a float carries", { litres = 0, surplus = FLOAT32_MAX }, FLOAT32_MAX },
        { "the largest float cancelled exactly", { litres = FLOAT32_MAX, surplus = -FLOAT32_MAX }, 0 },
        { "float noise twice the float spacing on a large pair", { litres = 1000000, surplus = -1000000.2 }, 0 },
        { "a difference exactly at the float noise bound", { litres = 0, surplus = -atBound }, 0 },
    }
    for _, case in ipairs(valid) do
        local name = case[1]
        local copy = decode(case[2])
        T.ok(name .. ": a record is kept", copy ~= nil)
        copy = copy or { {}, {}, {} }
        local slot = copy[2]
        T.eq(name .. ": the credit is known", slot.creditUnknown, false)
        T.eq(name .. ": the debit is known", slot.debitUnknown, false)
        T.near(name .. ": the credit is rebuilt", slot.credited or -1, case[3], math.max(1e-12, case[3] * 1e-12))
        T.eq(name .. ": the debit is kept", slot.litres, case[2].litres)
        T.eq(name .. ": the difference is kept", slot.surplus, case[2].surplus)
        T.eq(name .. ": the entry is not uncertain", slot.uncertain, false)
        T.eq(name .. ": the entry stays verified", slot.unverified, false)
    end

    local measured = decode({ litres = 3, surplus = -9, credited = 0, debitUnknown = false, creditUnknown = false })
    T.eq("control: a measured credit is never second-guessed by the rebuild", measured and measured[2].creditUnknown, false)
    T.eq("control: a measured zero credit keeps its stored difference", measured and measured[2].surplus, -9)
    T.eq("control: a measured zero credit stays verified", measured and measured[2].unverified, false)
    local oldUnverified = decode({ litres = 3, surplus = -9, unverified = true, uncertain = true })
    T.eq("control: an older unverified overshoot has no debit", oldUnverified and oldUnverified[2].debitUnknown, true)
    T.eq("control: an older unverified overshoot has no credit", oldUnverified and oldUnverified[2].creditUnknown, true)
end)

-- The same record as a player sees it: edited into a saved file, reloaded, re-saved and
-- reloaded again, then inspected and released through the real Reply (a float32 stream).
section("a saved record whose rebuilt credit cannot be true is shown with that credit unknown", function()
    local clean = makeWorld()
    mixHold(clean, "half")
    drain(clean)
    local function reread(world, edit, label, again)
        local store, xml = save(world)
        for slot = 1, 3 do
            for _, field in ipairs({ "credited", "debitUnknown", "creditUnknown" }) do
                store[ledgerKey(slot, field)] = nil
            end
        end
        edit(store)
        local f = reload(xml)
        local left = stock(world)
        setStock(f, left[1], left[2], left[3])
        if again then
            local _, xml2 = save(f)
            f = reload(xml2)
            setStock(f, left[1], left[2], left[3])
        end
        local status = SoilBlendMixer.status(f.token)
        T.eq(label .. ": the hold still reloads", status.held, true)
        T.ok(label .. ": a record is kept", status.ledger ~= nil)
        local reply = runRequest(f, true)
        T.eq(label .. ": the inspection replies with the hold", reply and reply.result.kind, 2)
        local text = readReply(reply)
        T.ok(label .. ": it displays", type(text) == "string")
        return text, status.ledger or { {}, {}, {} }, f, left, reply
    end
    local function setOutput(litres, surplus)
        return function(store)
            store[ledgerKey(3, "litres")], store[ledgerKey(3, "surplus")] = litres, surplus
        end
    end

    for _, again in ipairs({ false, true }) do
        local suffix = again and " after a second save and reload" or ""
        local label = "a debit of 3 L with a difference of -9 L" .. suffix
        local text, ledger = reread(clean, setOutput(3, -9), label, again)
        sentences(label, text, { "Recovered through the outlet: 0.00 / 0.00 / 3.00 L.",
            "Received by the recipients: 0.00 / 0.00 / ? L.", UNMEASURED,
            "Some recovered quantities are uncertain.", "Some recovered quantities could not be read back." })
        T.eq(label .. ": prints a question mark only for the unknown credit", marks(text), 2)
        T.eq(label .. ": never presents the credit as an exact zero",
            has(text, "Received by the recipients: 0.00 / 0.00 / 0.00 L."), false)
        T.eq(label .. ": prints no infinite or undefined quantity", nonFinite(text), false)
        T.eq(label .. ": keeps the credit unknown", ledger[3].creditUnknown, true)
        T.eq(label .. ": keeps the debit known", ledger[3].debitUnknown, false)
        T.near(label .. ": keeps the debit", ledger[3].litres, 3, 1e-9)
        T.near(label .. ": invents no credit", ledger[3].credited, 0, 1e-12)
        T.near(label .. ": drops the unsupported difference", ledger[3].surplus, 0, 1e-12)
        T.eq(label .. ": the neighbouring slots are untouched", ledger[1].creditUnknown or ledger[2].creditUnknown, false)

        label = "an overflowing debit and difference" .. suffix
        text, ledger = reread(clean, setOutput(1e308, 1e308), label, again)
        sentences(label, text, { "Recovered through the outlet: 0.00 / 0.00 / ? L.",
            "Received by the recipients: 0.00 / 0.00 / ? L.", UNMEASURED })
        T.eq(label .. ": prints a question mark for each quantity a float cannot carry", marks(text), 3)
        T.eq(label .. ": prints no infinite or undefined quantity", nonFinite(text), false)
        T.eq(label .. ": keeps the credit unknown", ledger[3].creditUnknown, true)
        T.eq(label .. ": keeps the debit that was read until it is saved as a float", ledger[3].litres, again and 0 or 1e308)
        T.eq(label .. ": saves a debit a float cannot carry as an unknown debit", ledger[3].debitUnknown, again)
        T.eq(label .. ": invents no credit", ledger[3].credited, 0)
        T.eq(label .. ": drops the unsupported difference", ledger[3].surplus, 0)

        label = "a legitimate exact zero credit" .. suffix
        text, ledger = reread(clean, setOutput(3, -3), label, again)
        sentences(label, text, { "Recovered through the outlet: 0.00 / 0.00 / 3.00 L.",
            "Received by the recipients: 0.00 / 0.00 / 0.00 L." })
        T.eq(label .. ": prints no question mark", marks(text), 0)
        T.eq(label .. ": has no unmeasured wording", has(text, UNMEASURED), false)
        T.eq(label .. ": has no uncertainty wording", has(text, "uncertain"), false)
        T.eq(label .. ": has no read-back wording", has(text, "could not be read back"), false)
        T.eq(label .. ": keeps the credit known", ledger[3].creditUnknown, false)
        T.eq(label .. ": keeps the debit known", ledger[3].debitUnknown, false)
        T.near(label .. ": keeps the zero credit", ledger[3].credited, 0, 1e-12)
        T.near(label .. ": keeps the difference", ledger[3].surplus, -3, 1e-9)

        label = "a legitimate positive credit" .. suffix
        text, ledger = reread(clean, setOutput(3, 2), label, again)
        sentences(label, text, { "Recovered through the outlet: 0.00 / 0.00 / 3.00 L.",
            "Received by the recipients: 0.00 / 0.00 / 5.00 L." })
        T.eq(label .. ": prints no question mark", marks(text), 0)
        T.near(label .. ": keeps the rebuilt credit", ledger[3].credited, 5, 1e-9)

        label = "float noise on a legitimate pair" .. suffix
        text, ledger = reread(clean, setOutput(100000, -100000.004), label, again)
        sentences(label, text, { "Recovered through the outlet: 0.00 / 0.00 / 100000.00 L.",
            "Received by the recipients: 0.00 / 0.00 / 0.00 L." })
        T.eq(label .. ": prints no question mark", marks(text), 0)
        T.eq(label .. ": keeps the credit known", ledger[3].creditUnknown, false)
    end

    local function released(edit, label)
        local text, _, f, left = reread(clean, edit, label, false)
        drain(f)
        drain(f)
        T.eq(label .. ": the mixer is drained", stock(f)[1] + stock(f)[2] + stock(f)[3], 0)
        f.mixer.dirtyMask = nil
        local reply = runRequest(f, true)
        T.eq(label .. ": replies with the release", reply and reply.result.kind, 4)
        local shown = reply and readReply(reply)
        T.ok(label .. ": displays", type(shown) == "string")
        return shown, reply and reply.result.slots or { {}, {}, {} }
    end
    local text, slots = released(setOutput(3, -9), "a debit of 3 L with a difference of -9 L")
    sentences("a released overshoot", text, { "Recovered: 200.00 / 0.00 / 3.00 L.",
        "Difference: +500.00 / +500.00 / -3.00 L.", "Received by the recipients: 200.00 / 0.00 / ? L.", UNMEASURED })
    T.eq("a released overshoot prints a question mark only for the unknown credit", marks(text), 2)
    T.eq("a released overshoot never presents the credit as an exact zero",
        has(text, "Received by the recipients: 200.00 / 0.00 / 0.00 L."), false)
    T.eq("a released overshoot prints no infinite or undefined quantity", nonFinite(text), false)
    T.eq("a released overshoot keeps the credit unknown", slots[3].creditUnknown, true)
    T.eq("a released overshoot keeps the debit known", slots[3].debitUnknown, false)
    T.near("a released overshoot keeps the debit", slots[3].recovered, 3, 1e-9)
    T.near("a released overshoot sends no unsupported difference", slots[3].surplus, 0, 1e-12)
    T.eq("a released overshoot keeps the uncertainty wording",
        has(text, "Some quantities are uncertain, so the totals are not confirmed."), true)

    text, slots = released(setOutput(1e308, 1e308), "an overflowing debit and difference")
    sentences("a released overflow", text, { "Received by the recipients: 200.00 / 0.00 / ? L.", UNMEASURED })
    T.eq("a released overflow prints no infinite or undefined quantity", nonFinite(text), false)
    T.eq("a released overflow keeps the credit unknown", slots[3].creditUnknown, true)
    T.near("a released overflow sends no unsupported difference", slots[3].surplus, 0, 1e-12)

    text, slots = released(setOutput(3, -3), "a legitimate exact zero credit")
    sentences("a released exact zero", text, { "Recovered: 200.00 / 0.00 / 3.00 L.",
        "Received by the recipients: 200.00 / 0.00 / 0.00 L." })
    T.eq("a released exact zero prints no question mark", marks(text), 0)
    T.eq("a released exact zero has no unmeasured wording", has(text, UNMEASURED), false)
    T.eq("a released exact zero keeps the credit known", slots[3].creditUnknown, false)
    T.near("a released exact zero keeps its difference", slots[3].surplus, -3, 1e-9)
    T.eq("a released exact zero has no uncertainty wording", has(text, "uncertain"), false)
end)

-- Whatever a server writes, a client prints "?" for a quantity the float stream could not
-- carry, never "inf" or "nan".
section("the remote display never prints a quantity that is not a number", function()
    local function ledgerEntry(litres, credited)
        return { litres = litres, fill = aIndex, surplus = 0, uncertain = false, unverified = false,
            credited = credited, debitUnknown = false, creditUnknown = false }
    end
    local huge = math.huge
    local nan = 0 / 0
    local inspected = readReply(RFBlendMixerReplyEvent.new({ kind = 2,
        ledger = { ledgerEntry(huge, 4), ledgerEntry(5, huge), ledgerEntry(nan, nan) } }))
    sentences("an inspection of non-numbers", inspected, { "Recovered through the outlet: ? / 5.00 / ? L.",
        "Received by the recipients: 4.00 / ? / ? L.", UNMEASURED })
    T.eq("an inspection of non-numbers prints no infinite or undefined quantity", nonFinite(inspected), false)
    T.eq("an inspection of non-numbers prints one question mark per unknown quantity", marks(inspected), 5)

    local function slot(recovered, difference, credited)
        return { before = 10, recovered = recovered, difference = difference, surplus = 0, volume = true,
            product = false, uncertain = false, unverified = false, credited = credited,
            debitUnknown = false, creditUnknown = false }
    end
    local released = readReply(RFBlendMixerReplyEvent.new({ kind = 4, uncertain = false,
        slots = { slot(huge, 1, 1), slot(2, -huge, 2), slot(3, 3, nan) } }))
    sentences("a release of non-numbers", released, { "Recovered: ? / ? / 3.00 L.",
        "Difference: ? / ? / +3.00 L.", "Received by the recipients: 1.00 / 2.00 / ? L.", UNMEASURED })
    T.eq("a release of non-numbers prints no infinite or undefined quantity", nonFinite(released), false)

    local fine = readReply(RFBlendMixerReplyEvent.new({ kind = 2,
        ledger = { ledgerEntry(1, 1), ledgerEntry(2, 2), ledgerEntry(3, 3) } }))
    sentences("control: finite quantities", fine, { "Recovered through the outlet: 1.00 / 2.00 / 3.00 L.",
        "Received by the recipients: 1.00 / 2.00 / 3.00 L." })
    T.eq("control: finite quantities print no question mark", marks(fine), 0)
    T.eq("control: finite quantities have no unmeasured wording", has(fine, UNMEASURED), false)
end)

section("the outlet guidance and the translations", function()
    local w = makeWorld()
    mixHold(w, "half")
    drain(w)
    local text = readReply(runRequest(w, true))
    local guidance = "Move the receiving vehicle out of the outlet and back in between products, and use a compatible empty compartment."
    T.ok("a held inspection tells the player how to re-enter the outlet", has(text, guidance), tostring(text))
    local outletAt = text and text:find("draw the remaining stock out through the output outlet", 1, true)
    local reenterAt = text and text:find(guidance, 1, true)
    T.ok("the re-entry guidance follows the outlet instruction",
        outletAt ~= nil and reenterAt ~= nil and outletAt < reenterAt, tostring(text))
    drain(w)
    w.mixer.dirtyMask = nil
    T.eq("a release does not repeat the re-entry guidance",
        has(readReply(runRequest(w, true)), guidance), false)

    local l10n = SOURCE_TEXT["translations/translation_en.xml"] or ""
    local entries = {
        { "sf_blend_mixer_received", "Received by the recipients: %s.", "be57956d" },
        { "sf_blend_mixer_unmeasured", UNMEASURED, "efe02c43" },
        { "sf_blend_mixer_outlet_reenter", guidance, "8c950318" },
    }
    for _, entry in ipairs(entries) do
        T.ok("translation_en carries " .. entry[1] .. " with its text and hash",
            has(l10n, 'k="' .. entry[1] .. '" v="' .. entry[2] .. '" eh="' .. entry[3] .. '"'))
    end
    T.eq("the unmeasured sentence has one key, not a release-only copy",
        has(l10n, "sf_blend_mixer_released_unmeasured"), false)
    local source = SOURCE_TEXT["src/specializations/SFBlendMixer.lua"] or ""
    T.eq("the display never reads the old release-only key", has(source, "sf_blend_mixer_released_unmeasured"), false)
end)

section("outlet installation tolerates a missing or odd trigger", function()
    local warnings = {}
    local realWarning = SoilLogger.warning
    SoilLogger.warning = function(msg) warnings[#warnings + 1] = msg end
    local ok, err = pcall(function()
        for _, case in ipairs({ { "spec", 0 }, { "trigger", 1 }, { "methods", 1 }, { "unit", 1 } }) do
            warnings = {}
            local w = makeWorld({ noTrigger = case[1] })
            T.eq(case[1] .. ": the server warns only about an unusable trigger", #warnings, case[2])
            local result = SFBlendMixer.sfRunBlendMix(w.mixer, w.connection)
            T.near(case[1] .. ": the mixer still mixes", result and result.litres, 1000, 1e-9)
            if w.trigger ~= nil then
                T.ok(case[1] .. ": an odd trigger is never lent", w.spec.outletLends ~= true)
                w.spec.held = true
                local rival = trailer()
                if type(w.trigger.getIsActivatable) == "function" then
                    T.eq(case[1] .. ": a held mixer closes an odd trigger to activation",
                        w.trigger:getIsActivatable(rival), false)
                end
                if type(w.trigger.fillVehicle) == "function" then
                    T.eq(case[1] .. ": a held mixer closes an odd trigger to filling",
                        w.trigger:fillVehicle(rival, 100, 1000), 0)
                end
            end
        end
        warnings = {}
        makeWorld({ client = true, noTrigger = "methods" })
        T.eq("a client replica stays quiet about an odd trigger", #warnings, 0)
    end)
    SoilLogger.warning = realWarning
    T.ok("installation checks run to completion", ok, tostring(err))
end)

section("source: the outlet stays on the existing native output trigger", function()
    local xml = SOURCE_TEXT["objects/blendMixer/blendMixer.xml"] or ""
    T.ok("the vehicle XML still declares the native output trigger",
        has(xml, '<fillTriggerVehicle triggerNode="outputTrigger" fillUnitIndex="3" litersPerSecond="150"'))
    local _, count = xml:gsub("<fillTriggerVehicle", "")
    T.eq("the vehicle XML declares exactly one output trigger", count, 1)
    local l10n = SOURCE_TEXT["translations/translation_en.xml"] or ""
    local entries = {
        { "sf_blend_mixer_check_outlet", "Inspect mixer / outlet fault" },
        { "sf_blend_mixer_recovered", "Recovered through the outlet: %s." },
        { "sf_blend_mixer_recovered_uncertain", "Some recovered quantities are uncertain." },
        { "sf_blend_mixer_recovered_unverified", "Some recovered quantities could not be read back." },
        { "sf_blend_mixer_fault_acknowledged", "The outlet fault was acknowledged and recovery can continue." },
        { "sf_blend_mixer_fault_standing", "The outlet is stopped until the stock can be read." },
        { "sf_blend_mixer_outlet_instruction",
            "Or draw the remaining stock out through the output outlet, then check again." },
        { "sf_blend_mixer_released", "Mixer released. Before (A / B / Output): %s. Recovered: %s. Difference: %s." },
        { "sf_blend_mixer_released_uncertain", "Some quantities are uncertain, so the totals are not confirmed." },
        { "sf_blend_mixer_released_note", "Any difference is reported, never recreated." },
    }
    for _, entry in ipairs(entries) do
        T.ok("translation_en carries " .. entry[1] .. " with the fallback text",
            has(l10n, 'k="' .. entry[1] .. '" v="' .. entry[2] .. '"'))
    end
end)

-- The ledger is saved through a savegame schema whose litres, surplus and credited paths are
-- FLOAT (float32). A finite quantity past what a float carries is narrowed to infinity by the
-- engine, and the reader rejects an entry whose quantity is not finite, which used to drop the
-- whole ledger and every independently valid sibling in it. A quantity a float cannot carry is
-- now written as the placeholder 0 and flagged unknown, quantity by quantity.
-- MODELED, NOT NATIVE: the fixture below takes the registered paths from the real
-- initSpecialization, narrows every FLOAT write with string.pack("f"), keeps BOOL and STRING
-- typed and refuses a write to an unregistered path. setXMLFloat and getXMLFloat are native
-- and not visible to Lua, so this is not a native XML round trip and does not claim one.
local FLOAT32_LIMIT = 3.4028234663852886e38
local function f32(value) return (string.unpack("f", string.pack("f", value))) end

local schemaPaths, schemaKinds = {}, { BOOL = "boolean", STRING = "string", FLOAT = "number" }
do
    local function recorder(into)
        return { register = function(_, kind, path) into[(path:gsub("%(%d*%)", "(?)"))] = kind end }
    end
    local plain = {}
    local priorVehicle, priorType = _G.Vehicle, _G.XMLValueType
    _G.Vehicle = { xmlSchema = recorder(plain), xmlSchemaSavegame = recorder(schemaPaths) }
    _G.XMLValueType = { BOOL = "BOOL", STRING = "STRING", FLOAT = "FLOAT" }
    local registered, why = pcall(SFBlendMixer.initSpecialization)
    _G.Vehicle, _G.XMLValueType = priorVehicle, priorType
    T.ok("the mixer registers its savegame schema", registered, tostring(why))
end
local function schemaXml()
    local store, rejected = {}, {}
    local function kindOf(key) return schemaPaths[(key:gsub("%(%d*%)", "(?)"))] end
    local xml = {
        setValue = function(_, key, value)
            local kind = kindOf(key)
            if kind == nil or type(value) ~= schemaKinds[kind] then
                rejected[#rejected + 1] = key
                return
            end
            if kind == "FLOAT" then value = f32(value) end
            store[key] = value
        end,
        getValue = function(_, key, default)
            if kindOf(key) == nil then return nil end
            if store[key] ~= nil then return store[key] end
            return default
        end,
    }
    return store, xml, rejected
end
local function saveSchema(w)
    local store, xml, rejected = schemaXml()
    SFBlendMixer.saveToXMLFile(w.mixer, xml, saveKey)
    return store, xml, rejected
end

section("fixture controls: the schema-shaped XML narrows floats and refuses what the schema does not carry", function()
    local store, xml, rejected = schemaXml()
    local litres, flag, product = ledgerKey(1, "litres"), ledgerKey(1, "uncertain"), ledgerKey(1, "fillType")
    xml:setValue(litres, 1e308)
    T.eq("a float path narrows a finite quantity past a float to infinity", store[litres], math.huge)
    xml:setValue(litres, 0.1)
    T.eq("a float path narrows an ordinary quantity to float precision", store[litres], f32(0.1))
    T.ok("a float path really loses precision", store[litres] ~= 0.1)
    xml:setValue(litres, FLOAT32_LIMIT)
    T.eq("the largest float is carried exactly", store[litres], FLOAT32_LIMIT)
    xml:setValue(flag, true)
    T.eq("a boolean path keeps a boolean", store[flag], true)
    xml:setValue(product, "FUNGICIDE")
    T.eq("a string path keeps a string", store[product], "FUNGICIDE")
    T.eq("nothing was refused so far", #rejected, 0)
    xml:setValue(flag, 1)
    T.eq("a boolean path refuses a number", #rejected, 1)
    xml:setValue(saveKey .. ".ledger.unit(0)#notRegistered", 1)
    T.eq("an unregistered path is refused", #rejected, 2)
    T.eq("an unregistered path is never stored", store[saveKey .. ".ledger.unit(0)#notRegistered"], nil)
    T.eq("an unregistered path reads as nothing", xml:getValue(saveKey .. ".ledger.unit(0)#notRegistered", 5), nil)
    T.eq("a registered path that was never written reads its default", xml:getValue(ledgerKey(3, "credited"), 7), 7)
    local clean = makeWorld()
    mixHold(clean, "half")
    drain(clean)
    local saved, _, refused = saveSchema(clean)
    T.eq("a held mixer writes only paths its schema registers", #refused, 0)
    T.eq("the schema-shaped save keeps the latch", saved[saveKey .. "#held"], true)
    T.near("the schema-shaped save keeps the recovered litres", saved[ledgerKey(3, "litres")] or -1, 500, 1e-9)
    for _, field in ipairs({ "fillType", "litres", "surplus", "uncertain", "unverified", "credited",
        "debitUnknown", "creditUnknown" }) do
        T.ok("the schema-shaped save writes the ledger " .. field, saved[ledgerKey(3, field)] ~= nil)
    end
end)

section("the ledger encoder writes a quantity a float cannot carry as an unknown placeholder", function()
    local encode = SoilBlendMixer.encodeLedgerEntry
    T.eq("the encoder exists", type(encode), "function")
    encode = encode or function() return {} end
    local function entry(litres, surplus, credited, extra)
        local e = { litres = litres, surplus = surplus, credited = credited, uncertain = false, unverified = false,
            debitUnknown = false, creditUnknown = false }
        for key, value in pairs(extra or {}) do e[key] = value end
        return e
    end
    local function expect(label, row, want)
        T.eq(label .. ": debit", row.litres, want[1])
        T.eq(label .. ": difference", row.surplus, want[2])
        T.eq(label .. ": credit", row.credited, want[3])
        T.eq(label .. ": uncertain", row.uncertain, want[4])
        T.eq(label .. ": unverified", row.unverified, want[5])
        T.eq(label .. ": debit unknown", row.debitUnknown, want[6])
        T.eq(label .. ": credit unknown", row.creditUnknown, want[7])
    end
    local past = FLOAT32_LIMIT * (1 + 1e-9)
    local cases = {
        { "an ordinary measured entry", entry(3, -1, 2), { 3, -1, 2, false, false, false, false } },
        { "a measured zero credit", entry(3, -3, 0), { 3, -3, 0, false, false, false, false } },
        { "an entry with no credit stored", entry(3, 1, nil), { 3, 1, 0, false, false, false, false } },
        { "an entry with no unknown flags", (function()
            local e = entry(3, 1, 4)
            e.debitUnknown, e.creditUnknown = nil, nil
            return e
        end)(), { 3, 1, 4, false, false, false, false } },
        { "the largest float in every quantity", entry(FLOAT32_LIMIT, FLOAT32_LIMIT, FLOAT32_LIMIT),
            { FLOAT32_LIMIT, FLOAT32_LIMIT, FLOAT32_LIMIT, false, false, false, false } },
        { "the lowest difference a float carries", entry(3, -FLOAT32_LIMIT, 3),
            { 3, -FLOAT32_LIMIT, 3, false, false, false, false } },
        { "a debit past a float", entry(1e308, 0, 3), { 0, 0, 3, true, false, true, false } },
        { "a debit just past the largest float", entry(past, 0, 3), { 0, 0, 3, true, false, true, false } },
        { "a credit past a float", entry(3, 0, 1e308), { 3, 0, 0, true, false, false, true } },
        { "a credit just past the largest float", entry(3, 0, past), { 3, 0, 0, true, false, false, true } },
        { "a difference past a float", entry(3, 1e308, 3), { 3, 0, 3, true, false, false, false } },
        { "a difference below the lowest float", entry(3, -1e308, 3), { 3, 0, 3, true, false, false, false } },
        { "a difference just past the largest float", entry(3, past, 3), { 3, 0, 3, true, false, false, false } },
        { "a difference just below the lowest float", entry(3, -past, 3), { 3, 0, 3, true, false, false, false } },
        { "every quantity past a float", entry(1e308, 1e308, 1e308), { 0, 0, 0, true, false, true, true } },
        { "an infinite debit", entry(math.huge, 0, 3), { 0, 0, 3, true, false, true, false } },
        { "an infinite credit", entry(3, 0, -math.huge), { 3, 0, 0, true, false, false, true } },
        { "an undefined difference", entry(3, 0 / 0, 3), { 3, 0, 3, true, false, false, false } },
        { "a missing debit", entry(nil, 0, 3), { 0, 0, 3, true, false, true, false } },
        { "a debit that is not a number", entry("3", 0, 3), { 0, 0, 3, true, false, true, false } },
        { "a debit already unknown with a figure a float carries", entry(3, 0, 3, { debitUnknown = true }),
            { 3, 0, 3, false, false, true, false } },
        { "a credit already unknown with a figure a float carries", entry(3, 0, 0, { creditUnknown = true }),
            { 3, 0, 0, false, false, false, true } },
        { "an entry already uncertain keeps it", entry(3, 0, 3, { uncertain = true }), { 3, 0, 3, true, false, false, false } },
        { "an entry already unverified keeps it", entry(3, 0, 0, { uncertain = true, unverified = true,
            debitUnknown = true, creditUnknown = true }), { 3, 0, 0, true, true, true, true } },
        { "a placeholder keeps an entry already unverified", entry(1e308, 0, 0, { uncertain = true, unverified = true,
            debitUnknown = true, creditUnknown = true }), { 0, 0, 0, true, true, true, true } },
    }
    for _, case in ipairs(cases) do
        local input = case[2]
        local before = {}
        for key, value in pairs(input) do before[key] = value end
        local row = encode(input)
        T.ok(case[1] .. ": a row is returned", type(row) == "table")
        row = row or {}
        expect(case[1], row, case[3])
        T.ok(case[1] .. ": the row is a new table", row ~= input)
        for key, value in pairs(before) do
            T.ok(case[1] .. ": the entry's " .. key .. " is not changed", input[key] == value or (value ~= value and input[key] ~= input[key]))
        end
        for key in pairs(input) do
            T.ok(case[1] .. ": the entry gains no " .. key, before[key] ~= nil or input[key] == nil)
        end
        T.ok(case[1] .. ": every written quantity is a number a float carries",
            type(row.litres) == "number" and math.abs(row.litres) <= FLOAT32_LIMIT
            and type(row.surplus) == "number" and math.abs(row.surplus) <= FLOAT32_LIMIT
            and type(row.credited) == "number" and math.abs(row.credited) <= FLOAT32_LIMIT)
    end
end)

section("a quantity a float cannot carry survives a float32 save and reload as unknown, with its siblings", function()
    local clean = makeWorld()
    mixHold(clean, "half")
    drain(clean)
    local left = stock(clean)
    local FIELDS = { "fillType", "litres", "surplus", "uncertain", "unverified", "credited",
        "debitUnknown", "creditUnknown" }
    local PAST = FLOAT32_LIMIT * (1 + 1e-9)
    local UNCERTAIN = "Some recovered quantities are uncertain."
    local UNREAD = "Some recovered quantities could not be read back."
    local RELEASE_UNCERTAIN = "Some quantities are uncertain, so the totals are not confirmed."

    local function legacy(product, litres, surplus)
        return { fillType = product, litres = litres, surplus = surplus, uncertain = false, unverified = false }
    end
    local function explicit(product, litres, surplus, credited)
        return { fillType = product, litres = litres, surplus = surplus, uncertain = false, unverified = false,
            credited = credited, debitUnknown = false, creditUnknown = false }
    end
    local function known(fill, litres, surplus, credited)
        return { fill = fill, litres = litres, surplus = surplus, credited = credited, uncertain = false,
            unverified = false, debitUnknown = false, creditUnknown = false }
    end
    local function placeholder(fill, litres, surplus, credited, flags)
        local row = known(fill, litres, surplus, credited)
        for key, value in pairs(flags) do row[key] = value end
        return row
    end
    local first, second = explicit(a, 7, 0, 7), legacy(b, 4.5, 1.25)
    local wantFirst, wantSecond = known(aIndex, 7, 0, 7), known(bIndex, 4.5, 1.25, 5.75)

    local function seed(entries)
        local store, xml, rejected = saveSchema(clean)
        T.eq("the starting file writes only registered paths", #rejected, 0)
        for slot = 1, 3 do
            for _, field in ipairs(FIELDS) do store[ledgerKey(slot, field)] = nil end
            for field, value in pairs(entries[slot]) do store[ledgerKey(slot, field)] = value end
        end
        return store, xml
    end
    local function inRange(label, store)
        local bad = 0
        for _, value in pairs(store) do
            if type(value) == "number" and not (value == value and math.abs(value) <= FLOAT32_LIMIT) then bad = bad + 1 end
        end
        T.eq(label .. ": the saved file holds no quantity a float cannot carry", bad, 0)
    end
    local function expectEntry(label, got, want)
        got = got or {}
        T.eq(label .. ": product", got.fill, want.fill)
        T.eq(label .. ": debit", got.litres, want.litres)
        T.eq(label .. ": difference", got.surplus, want.surplus)
        T.eq(label .. ": credit", got.credited, want.credited)
        T.eq(label .. ": uncertain", got.uncertain, want.uncertain)
        T.eq(label .. ": unverified", got.unverified, want.unverified)
        T.eq(label .. ": debit unknown", got.debitUnknown, want.debitUnknown)
        T.eq(label .. ": credit unknown", got.creditUnknown, want.creditUnknown)
    end
    local function expectFile(label, store, slot, want)
        for _, field in ipairs({ "litres", "surplus", "credited", "uncertain", "unverified", "debitUnknown",
            "creditUnknown" }) do
            T.eq(label .. ": the file's " .. field, store[ledgerKey(slot, field)], want[field])
        end
    end
    local function sameEntry(label, got, want)
        for _, field in ipairs({ "fill", "litres", "surplus", "credited", "uncertain", "unverified",
            "debitUnknown", "creditUnknown" }) do
            T.eq(label .. ": " .. field .. " is stable", (got or {})[field], want[field])
        end
    end
    local function wording(label, text, case)
        sentences(label, text, case.sentences)
        T.eq(label .. ": prints no infinite or undefined quantity", nonFinite(text), false)
        T.eq(label .. ": the unmeasured wording", has(text, UNMEASURED), case.unmeasured)
        T.eq(label .. ": the uncertainty wording", has(text, UNCERTAIN), case.uncertain)
        T.eq(label .. ": the read-back wording", has(text, UNREAD), case.unread)
        if case.marks ~= nil then T.eq(label .. ": question marks", marks(text), case.marks) end
    end

    local cases = {
        { name = "a debit and difference past a float in a legacy record",
            entries = { first, second, legacy(blendName, 1e308, 1e308) },
            start = { [3] = { litres = 1e308 } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 0, 0, 0,
                { uncertain = true, unverified = true, debitUnknown = true, creditUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / ? L.", "Received by the recipients: 7.00 / 5.75 / ? L." },
            unmeasured = true, uncertain = true, unread = true, marks = 3,
            release = { "Recovered: 207.00 / 4.50 / ? L.", "Received by the recipients: 207.00 / 5.75 / ? L." } },
        { name = "a debit past a float with a difference of zero in a legacy record",
            entries = { first, second, legacy(blendName, 1e308, 0) },
            start = { [3] = { litres = 1e308 } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 0, 0, 0,
                { uncertain = true, unverified = true, debitUnknown = true, creditUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / ? L.", "Received by the recipients: 7.00 / 5.75 / ? L." },
            unmeasured = true, uncertain = true, unread = true, marks = 3,
            release = { "Recovered: 207.00 / 4.50 / ? L.", "Received by the recipients: 207.00 / 5.75 / ? L." } },
        { name = "a debit just past the largest float in a legacy record",
            entries = { first, second, legacy(blendName, PAST, -FLOAT32_LIMIT) },
            start = { [3] = { litres = PAST } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 0, 0, 0,
                { uncertain = true, unverified = true, debitUnknown = true, creditUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / ? L.", "Received by the recipients: 7.00 / 5.75 / ? L." },
            unmeasured = true, uncertain = true, unread = true, marks = 3,
            release = { "Recovered: 207.00 / 4.50 / ? L.", "Received by the recipients: 207.00 / 5.75 / ? L." } },
        { name = "a measured debit just past the largest float",
            entries = { first, second, explicit(blendName, PAST, 0, 3) },
            start = { [3] = { litres = PAST } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 0, 0, 3, { uncertain = true, debitUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / ? L.", "Received by the recipients: 7.00 / 5.75 / 3.00 L." },
            unmeasured = true, uncertain = true, unread = false, marks = 2,
            release = { "Recovered: 207.00 / 4.50 / ? L.", "Received by the recipients: 207.00 / 5.75 / 3.00 L." } },
        { name = "a measured credit past a float",
            entries = { first, second, explicit(blendName, 3, 0, 1e308) },
            start = { [3] = { credited = 1e308 } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 3, 0, 0, { uncertain = true, creditUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / 3.00 L.", "Received by the recipients: 7.00 / 5.75 / ? L." },
            unmeasured = true, uncertain = true, unread = false, marks = 2,
            release = { "Recovered: 207.00 / 4.50 / 3.00 L.", "Received by the recipients: 207.00 / 5.75 / ? L." } },
        { name = "a measured credit just past the largest float",
            entries = { first, second, explicit(blendName, 3, 0, PAST) },
            start = { [3] = { credited = PAST } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 3, 0, 0, { uncertain = true, creditUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / 3.00 L.", "Received by the recipients: 7.00 / 5.75 / ? L." },
            unmeasured = true, uncertain = true, unread = false, marks = 2,
            release = { "Recovered: 207.00 / 4.50 / 3.00 L.", "Received by the recipients: 207.00 / 5.75 / ? L." } },
        { name = "a measured difference past a float",
            entries = { first, second, explicit(blendName, 3, 1e308, 3) },
            start = { [3] = { surplus = 1e308 } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 3, 0, 3, { uncertain = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / 3.00 L.", "Received by the recipients: 7.00 / 5.75 / 3.00 L." },
            unmeasured = false, uncertain = true, unread = false, marks = 0,
            release = { "Recovered: 207.00 / 4.50 / 3.00 L.", "Received by the recipients: 207.00 / 5.75 / 3.00 L." } },
        { name = "a measured difference below the lowest float",
            entries = { first, second, explicit(blendName, 3, -1e308, 3) },
            start = { [3] = { surplus = -1e308 } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 3, 0, 3, { uncertain = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / 3.00 L.", "Received by the recipients: 7.00 / 5.75 / 3.00 L." },
            unmeasured = false, uncertain = true, unread = false, marks = 0,
            release = { "Recovered: 207.00 / 4.50 / 3.00 L.", "Received by the recipients: 207.00 / 5.75 / 3.00 L." } },
        { name = "a measured difference just below the lowest float",
            entries = { first, second, explicit(blendName, 3, -PAST, 3) },
            start = { [3] = { surplus = -PAST } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 3, 0, 3, { uncertain = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / 3.00 L.", "Received by the recipients: 7.00 / 5.75 / 3.00 L." },
            unmeasured = false, uncertain = true, unread = false, marks = 0,
            release = { "Recovered: 207.00 / 4.50 / 3.00 L.", "Received by the recipients: 207.00 / 5.75 / 3.00 L." } },
        { name = "every measured quantity past a float",
            entries = { first, second, explicit(blendName, 1e308, 1e308, 1e308) },
            start = { [3] = { litres = 1e308, credited = 1e308, surplus = 1e308 } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 0, 0, 0,
                { uncertain = true, debitUnknown = true, creditUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / ? L.", "Received by the recipients: 7.00 / 5.75 / ? L." },
            unmeasured = true, uncertain = true, unread = false, marks = 3,
            release = { "Recovered: 207.00 / 4.50 / ? L.", "Received by the recipients: 207.00 / 5.75 / ? L." } },
        { name = "two records past a float around a valid one",
            entries = { legacy(a, 1e308, 1e308), second, legacy(blendName, 1e308, 1e308) },
            start = { [1] = { litres = 1e308 }, [3] = { litres = 1e308 } },
            want = { placeholder(aIndex, 0, 0, 0, { uncertain = true, unverified = true, debitUnknown = true, creditUnknown = true }),
                wantSecond, placeholder(blendIndex, 0, 0, 0,
                { uncertain = true, unverified = true, debitUnknown = true, creditUnknown = true }) },
            sentences = { "Recovered through the outlet: ? / 4.50 / ? L.", "Received by the recipients: ? / 5.75 / ? L." },
            unmeasured = true, uncertain = true, unread = true, marks = 5,
            release = { "Recovered: ? / 4.50 / ? L.", "Received by the recipients: ? / 5.75 / ? L." } },
        { name = "control: ordinary measured quantities",
            entries = { first, second, explicit(blendName, 500, 0, 500) },
            want = { wantFirst, wantSecond, known(blendIndex, 500, 0, 500) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / 500.00 L.", "Received by the recipients: 7.00 / 5.75 / 500.00 L." },
            unmeasured = false, uncertain = false, unread = false, marks = 0,
            release = { "Recovered: 207.00 / 4.50 / 500.00 L.", "Received by the recipients: 207.00 / 5.75 / 500.00 L." } },
        { name = "control: the largest float in every measured quantity",
            entries = { first, second, explicit(blendName, FLOAT32_LIMIT, FLOAT32_LIMIT, FLOAT32_LIMIT) },
            start = { [3] = { litres = FLOAT32_LIMIT, credited = FLOAT32_LIMIT, surplus = FLOAT32_LIMIT } },
            want = { wantFirst, wantSecond, known(blendIndex, FLOAT32_LIMIT, FLOAT32_LIMIT, FLOAT32_LIMIT) },
            sentences = {}, unmeasured = false, uncertain = false, unread = false },
        { name = "control: the lowest difference a float carries",
            entries = { first, second, explicit(blendName, 3, -FLOAT32_LIMIT, 3) },
            start = { [3] = { surplus = -FLOAT32_LIMIT } },
            want = { wantFirst, wantSecond, known(blendIndex, 3, -FLOAT32_LIMIT, 3) },
            sentences = {}, unmeasured = false, uncertain = false, unread = false },
        { name = "control: a measured unknown debit stays unknown without a placeholder flag change",
            entries = { first, second, { fillType = blendName, litres = 0, surplus = 0, uncertain = true,
                unverified = false, credited = 3, debitUnknown = true, creditUnknown = false } },
            want = { wantFirst, wantSecond, placeholder(blendIndex, 0, 0, 3, { uncertain = true, debitUnknown = true }) },
            sentences = { "Recovered through the outlet: 7.00 / 4.50 / ? L.", "Received by the recipients: 7.00 / 5.75 / 3.00 L." },
            unmeasured = true, uncertain = true, unread = false, marks = 2,
            release = { "Recovered: 207.00 / 4.50 / ? L.", "Received by the recipients: 207.00 / 5.75 / 3.00 L." } },
    }

    local function chain(label, entries, orphan)
        local store0, xml0 = seed(entries)
        local function load(xml)
            local f = reload(xml, orphan and { extraUnit = true } or nil)
            setStock(f, left[1], left[2], left[3])
            return f
        end
        local function ledgerOf(f)
            if orphan then return f.spec.savedHold and f.spec.savedHold.ledger end
            return SoilBlendMixer.status(f.token).ledger
        end
        local f1 = load(xml0)
        local started = ledgerOf(f1)
        local store1, xml1, rejected1 = saveSchema(f1)
        T.eq(label .. ": the first save writes only registered paths", #rejected1, 0)
        local f2 = load(xml1)
        local ledger2 = ledgerOf(f2)
        local text2 = not orphan and readReply(runRequest(f2, true)) or nil
        local store2, xml2, rejected2 = saveSchema(f2)
        T.eq(label .. ": the second save writes only registered paths", #rejected2, 0)
        local f3 = load(xml2)
        local ledger3 = ledgerOf(f3)
        local text3 = not orphan and readReply(runRequest(f3, true)) or nil
        return { started = started, store1 = store1, ledger2 = ledger2, store2 = store2, ledger3 = ledger3,
            text2 = text2, text3 = text3, f3 = f3 }
    end

    for _, case in ipairs(cases) do
        for _, orphan in ipairs({ false, true }) do
            local label = case.name .. (orphan and " (a saved incident without a carrier)" or "")
            local run = chain(label, case.entries, orphan)
            T.ok(label .. ": the starting record is kept", run.started ~= nil)
            for slot, fields in pairs(case.start or {}) do
                for field, value in pairs(fields) do
                    T.eq(label .. ": the starting slot " .. slot .. " carries its " .. field,
                        (run.started or {})[slot] and run.started[slot][field], value)
                end
            end
            inRange(label .. ", first save", run.store1)
            inRange(label .. ", second save", run.store2)
            for slot = 1, 3 do
                expectFile(label .. ", first save, slot " .. slot, run.store1, slot, case.want[slot])
                expectEntry(label .. ", reloaded, slot " .. slot, (run.ledger2 or {})[slot], case.want[slot])
                expectFile(label .. ", second save, slot " .. slot, run.store2, slot, case.want[slot])
                sameEntry(label .. ", second reload, slot " .. slot, (run.ledger3 or {})[slot], case.want[slot])
            end
            if not orphan then
                wording(label .. ", inspected after the reload", run.text2, case)
                wording(label .. ", inspected after the second reload", run.text3, case)
                T.eq(label .. ": the two inspections agree", run.text2, run.text3)
                if case.release ~= nil then
                    local f = run.f3
                    drain(f)
                    drain(f)
                    T.eq(label .. ": the mixer is drained", stock(f)[1] + stock(f)[2] + stock(f)[3], 0)
                    f.mixer.dirtyMask = nil
                    local reply = runRequest(f, true)
                    T.eq(label .. ": replies with the release", reply and reply.result.kind, 4)
                    local text = reply and readReply(reply)
                    T.ok(label .. ": the release displays", type(text) == "string")
                    sentences(label .. ", released", text, case.release)
                    T.eq(label .. ", released: prints no infinite or undefined quantity", nonFinite(text), false)
                    T.eq(label .. ", released: the uncertainty wording", has(text, RELEASE_UNCERTAIN), case.uncertain)
                    local slots = reply and reply.result.slots or { {}, {}, {} }
                    local want = case.want[3]
                    T.eq(label .. ", released: the debit is " .. (want.debitUnknown and "unknown" or "known"),
                        slots[3].debitUnknown, want.debitUnknown)
                    T.eq(label .. ", released: the credit is " .. (want.creditUnknown and "unknown" or "known"),
                        slots[3].creditUnknown, want.creditUnknown)
                end
            end
        end
    end

    local sibling = chain("the siblings alone", { first, second, explicit(blendName, 3, 0, 3) }, false)
    T.near("the first sibling's file litres are exact", sibling.store2[ledgerKey(1, "litres")] or -1, 7, 0)
    T.near("the second sibling's file difference is exact", sibling.store2[ledgerKey(2, "surplus")] or -1, 1.25, 0)
    T.near("the second sibling's rebuilt credit is exact", sibling.store2[ledgerKey(2, "credited")] or -1, 5.75, 0)
end)
