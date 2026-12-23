-- RSF-F201 test fixture: a MODELED binding editor for key changes made while a
-- mission runs. Not a reconstruction of the native classes. f201_model_binding.lua
-- models one registration slot; this one models what a key change goes through:
-- the committed and active binding lists, the clash test, commit and publish, and
-- which input component is listening on foot and in a vehicle.
--
-- Facts bound to by symbol, FS25 decompiled scripts:
--   InputAction.lua:57-83       addBinding rebuilds the active list; removeBinding
--                               returns before it does
--   InputBinding.lua:526        a clash needs a shared category, no lock, and an
--                               active event of the other action in the context
--   InputBinding.lua:990        commit publishes synchronously, resets no active list
--   InputBinding.lua:1989,2018  updateBinding replaces; deleteBinding edits the
--                               committed list in place
--   PlayerInputComponent.lua:51 on a key change: unregister its own events, then
--                               self:registerActionEvents()
--   Player.lua:1248,1309        show subscribes, hide unsubscribes
--   PlayerStateDriving.lua      entry: fresh VEHICLE context, then player:hide()
--   PlayerOnFootStateMachine    exit: player:show(), then only setContext(PLAYER)
--   Enterable.lua:736,811       the entered vehicle listens until it is left
--   Vehicle.lua:2039            waits while a GUI is up; registers VEHICLE only
-- Loaded through --!load: before the production files, which wrap these classes.

local KB = "KB_MOUSE_DEFAULT"

MessageType = MessageType or {}
MessageType.INPUT_BINDINGS_CHANGED = "INPUT_BINDINGS_CHANGED"
GS_PRIO_HIGH, GS_PRIO_LOW = 1, 5

-- What the production files call at load.
SoilLogger = SoilLogger or { info = function() end, warning = function() end, error = function() end,
    debug = function() end, flushDebugLog = function() end }
Utils = Utils or {}
function Utils.appendedFunction(old, new)
    return function(...) if old ~= nil then old(...) end return new(...) end
end
function Utils.prependedFunction(old, new)
    return function(...) new(...) if old ~= nil then return old(...) end end
end
InGameMenuSettingsFrame = { onFrameOpen = function() end, updateGameSettings = function() end }
FSBaseMission = { delete = function() end }

-- == MessageCenter: insertion order, no dedupe, walks the live list ==
MessageCenter = {}
local MessageCenter_mt = { __index = MessageCenter }
function MessageCenter.new() return setmetatable({ subscribers = {} }, MessageCenter_mt) end
function MessageCenter:subscribe(messageType, callback, callbackTarget)
    self.subscribers[messageType] = self.subscribers[messageType] or {}
    table.insert(self.subscribers[messageType], { callback = callback, callbackTarget = callbackTarget })
end
function MessageCenter:unsubscribe(messageType, callbackTarget)
    local rows = self.subscribers[messageType] or {}
    for i = #rows, 1, -1 do
        if rows[i].callbackTarget == callbackTarget then table.remove(rows, i) end
    end
end
function MessageCenter:publish(messageType, ...)
    local rows, i = self.subscribers[messageType] or {}, 1
    while rows[i] ~= nil do
        rows[i].callback(rows[i].callbackTarget, ...)
        i = i + 1
    end
end

-- One for the whole file: it outlives a mission, and the prelude's stub never publishes.
g_messageCenter = MessageCenter.new()

-- == Binding ==
Binding = {}
local Binding_mt = { __index = Binding }
function Binding.new(deviceId, axisNames, axisComponent, inputComponent, neutralInput, index)
    return setmetatable({ deviceId = deviceId, axisNames = axisNames, axisComponent = axisComponent,
        inputComponent = inputComponent, neutralInput = neutralInput, index = index,
        inputString = table.concat(axisNames, " "), isActive = true }, Binding_mt)
end
function Binding:makeId()
    if self.id == nil then
        self.id = string.format("%s|%s|%s|%s|%s", self.deviceId, table.concat(self.axisNames, ";"),
            self.axisComponent, self.neutralInput, self.index)
    end
end
function Binding:hasEventCollision(other)
    if self == other then return true end
    if self.deviceId ~= other.deviceId or self.inputComponent ~= other.inputComponent
        or #self.axisNames ~= #other.axisNames then return false end
    local held = {}
    for _, name in ipairs(self.axisNames) do held[name] = true end
    for _, name in ipairs(other.axisNames) do if not held[name] then return false end end
    return true
end

-- == InputAction: the class table also carries the action names, as in the engine ==
InputAction = {}
local InputAction_mt = { __index = InputAction }
function InputAction.new(name, categories)
    local set = {}
    for _, category in ipairs(categories) do set[category] = category end
    InputAction[name] = name
    return setmetatable({ name = name, categories = set, isLocked = false,
        bindings = {}, activeBindings = {}, bindingsKnown = true }, InputAction_mt)
end
function InputAction:getIgnoreComboMask() return false end
function InputAction:getBindings() return self.bindings end
function InputAction:getActiveBindings() return self.activeBindings end
function InputAction:resetActiveBindings()
    for k in pairs(self.activeBindings) do self.activeBindings[k] = nil end
    for _, binding in ipairs(self.bindings) do table.insert(self.activeBindings, binding) end
end
function InputAction:addBinding(binding)
    for _, existing in pairs(self.bindings) do if existing.id == binding.id then return end end
    table.insert(self.bindings, binding)
    self:resetActiveBindings()
end
function InputAction:removeBinding(binding)
    for i, existing in ipairs(self.bindings) do
        if existing.id == binding.id then
            table.remove(self.bindings, i)
            return
        end
    end
    self:resetActiveBindings()
end

-- == InputEvent ==
InputEvent = {}
local InputEvent_mt = { __index = InputEvent }
function InputEvent.new(actionName, targetObject, callback, up, down, always, isActive)
    local event = setmetatable({ actionName = actionName, targetObject = targetObject, callback = callback,
        triggerUp = up == true, triggerDown = down == true, triggerAlways = always == true,
        isActive = isActive == true }, InputEvent_mt)
    event.id = string.format("%s|%s|%d", actionName, tostring(targetObject), event:getTriggerCode())
    return event
end
function InputEvent:getTriggerCode()
    return (self.triggerDown and 1 or 0) + (self.triggerUp and 2 or 0) + (self.triggerAlways and 4 or 0)
end

-- == InputBinding: instances dispatch through the class, so a class wrap is seen ==
InputBinding = { NO_REGISTRATION_CONTEXT = { name = "" }, ROOT_CONTEXT_NAME = "ROOT" }
local InputBinding_mt = { __index = InputBinding }
function InputBinding.new(messageCenter)
    local self = setmetatable({ messageCenter = messageCenter, contexts = {}, events = {}, nameActions = {},
        defaults = {}, attempts = {}, registrationContext = InputBinding.NO_REGISTRATION_CONTEXT }, InputBinding_mt)
    self:setContext(InputBinding.ROOT_CONTEXT_NAME, true)
    return self
end
function InputBinding:createContext(name)
    self:deleteContext(name)
    self.contexts[name] = { name = name, actionEvents = {}, eventOrderCounter = 1 }
    return self.contexts[name]
end
function InputBinding:deleteContext(name)
    if self.contexts[name] ~= nil then
        for _, list in pairs(self.contexts[name].actionEvents) do
            for _, event in ipairs(list) do self.events[event.id] = nil end
        end
    end
    self.contexts[name] = nil
end
function InputBinding:setContext(name, createNew, deletePrevious)
    local context = self.contexts[name]
    if context == nil or createNew then context = self:createContext(name) end
    if deletePrevious and self.currentContextName ~= InputBinding.ROOT_CONTEXT_NAME then
        self:deleteContext(self.currentContextName)
    end
    self.currentContextName = name
    self.actionEvents = context.actionEvents
end
function InputBinding:beginActionEventsModification(name)
    self.registrationContext = self.contexts[name] or self:createContext(name)
end
function InputBinding:endActionEventsModification()
    self.registrationContext = InputBinding.NO_REGISTRATION_CONTEXT
end
function InputBinding:listForRegistration()
    if self.registrationContext ~= InputBinding.NO_REGISTRATION_CONTEXT then
        return self.registrationContext.actionEvents
    end
    return self.actionEvents
end
function InputBinding:checkEventCollision(actionName)
    local test = self.nameActions[actionName]
    for other, events in pairs(self:listForRegistration()) do
        local shared, live = false, false
        for category in pairs(test.categories) do shared = shared or other.categories[category] ~= nil end
        for _, event in pairs(events) do live = live or event.isActive end
        if other ~= test and shared and live and not (test.isLocked or other.isLocked) then
            for _, mine in pairs(test:getBindings()) do
                for _, theirs in pairs(other:getActiveBindings()) do
                    if mine:hasEventCollision(theirs) then return true, other end
                end
            end
        end
    end
    return false, nil
end
function InputBinding:registerActionEvent(actionName, target, callback, up, down, always, startActive)
    if startActive and self:checkEventCollision(actionName) then return false, "" end
    local event = InputEvent.new(actionName, target, callback, up, down, always, startActive)
    local lists, action = self:listForRegistration(), self.nameActions[actionName]
    lists[action] = lists[action] or {}
    for _, resident in ipairs(lists[action]) do
        if resident:getTriggerCode() == event:getTriggerCode() then return false, "" end
    end
    table.insert(lists[action], event)
    self.events[event.id] = event
    return true, event.id
end
function InputBinding:removeActionEventsByTarget(target)
    for _, list in pairs(self:listForRegistration()) do
        for i = #list, 1, -1 do
            if list[i].targetObject == target then
                self.events[list[i].id] = nil
                table.remove(list, i)
            end
        end
    end
end
function InputBinding:removeActionEvent(id)
    for _, list in pairs(self:listForRegistration()) do
        for i = #list, 1, -1 do
            if list[i].id == id then
                self.events[id] = nil
                table.remove(list, i)
                return
            end
        end
    end
end
function InputBinding:setActionEventActive(id, active) if self.events[id] then self.events[id].isActive = active end end
function InputBinding:setActionEventTextVisibility() end
function InputBinding:setActionEventText() end
function InputBinding:setActionEventTextPriority() end
function InputBinding:getActionByName(name) return self.nameActions[name] end
function InputBinding:getActionBindings() return {} end
function InputBinding:assignComboMasks() end
function InputBinding:assignActionPrimaryBindings() end
function InputBinding:refreshEventCollections() end
function InputBinding:saveToXMLFile() end
function InputBinding:resetActiveActionBindings()
    for _, action in pairs(self.nameActions) do action:resetActiveBindings() end
end
function InputBinding:addBinding(action, binding)
    for _, existing in pairs(action:getBindings()) do
        if existing.deviceId == binding.deviceId and existing.index == binding.index
            and existing.axisComponent == binding.axisComponent then return false, nil end
    end
    binding:makeId()
    action:addBinding(binding)
    return true, nil
end
function InputBinding:updateBinding(findDevice, actionName, index, axis, device, axisNames, inputComponent, neutral)
    local action, found, blockAdd = self.nameActions[actionName], nil, false
    for _, binding in pairs(action:getBindings()) do
        if binding.deviceId == findDevice and binding.axisComponent == axis then
            if binding.inputString == table.concat(axisNames, " ") then
                blockAdd = true
            elseif binding.index == index then
                found = binding
            end
        end
    end
    if found == nil or blockAdd then return false, nil, blockAdd end
    action:removeBinding(found)
    local updated, clash = self:addBinding(action, Binding.new(device, axisNames, axis, inputComponent, neutral, index))
    return updated, clash, blockAdd
end
function InputBinding:deleteBinding(findDevice, actionName, index, axis)
    local bindings = self.nameActions[actionName]:getBindings()
    for i, binding in pairs(bindings) do
        if binding.deviceId == findDevice and binding.index == index and binding.axisComponent == axis then
            table.remove(bindings, i)
            return
        end
    end
end
function InputBinding:notifyBindingChanges()
    self.messageCenter:publish(MessageType.INPUT_BINDINGS_CHANGED, self:getActionBindings())
end
function InputBinding:commitBindingChanges()
    self:assignComboMasks()
    self:assignActionPrimaryBindings()
    self:notifyBindingChanges()
    self:refreshEventCollections()
end
--- Refills only the actions marked unknown, from their modDesc defaults.
function InputBinding:loadModBindingDefaults()
    for name, chords in pairs(self.defaults) do
        local action = self.nameActions[name]
        if not action.bindingsKnown then
            for i, chord in ipairs(chords) do
                self:addBinding(action, Binding.new(KB, F201Controls.keys(chord), "+", "+", 0, i))
            end
        end
    end
end

-- == On foot ==
PlayerInputComponent = { INPUT_CONTEXT_NAME = "PLAYER" }
local PlayerInputComponent_mt = { __index = PlayerInputComponent }
function PlayerInputComponent:listenForBindingChanges()
    g_messageCenter:subscribe(MessageType.INPUT_BINDINGS_CHANGED, self.onInputBindingsChanged, self)
end
function PlayerInputComponent:stopListeningForBindingChanges()
    g_messageCenter:unsubscribe(MessageType.INPUT_BINDINGS_CHANGED, self)
end
function PlayerInputComponent:onInputBindingsChanged()
    self:unregisterActionEvents()
    self:registerActionEvents()
end
function PlayerInputComponent:unregisterActionEvents()
    if not self.player.isOwner then return end
    g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
    g_inputBinding:removeActionEventsByTarget(self)
    g_inputBinding:endActionEventsModification()
end
function PlayerInputComponent:registerActionEvents()
    if not self.player.isOwner then return end
    g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
    g_inputBinding:registerActionEvent(InputAction.ENTER, self, function() end, false, true, false, true)
    g_inputBinding:endActionEventsModification()
end

Vehicle = { INPUT_CONTEXT_NAME = "VEHICLE" }
local Vehicle_mt = { __index = Vehicle }
function Vehicle:requestActionEventUpdate() self.actionEventUpdateRequested = true end
function Vehicle:registerActionEvents()
    if g_gui:getIsGuiVisible() then return end
    self.actionEventUpdateRequested = false
    g_inputBinding:resetActiveActionBindings()
    g_inputBinding:beginActionEventsModification(Vehicle.INPUT_CONTEXT_NAME)
    g_inputBinding:endActionEventsModification()
end

F201Controls = { KB = KB }

function F201Controls.keys(chord)
    local names = {}
    for name in chord:gmatch("%S+") do names[#names + 1] = name end
    return names
end

--- Installs a fresh binding editor on the one message centre.
--- `actions`: name -> { categories, saved chords, default chords }.
function F201Controls.install(actions)
    g_inputBinding = InputBinding.new(g_messageCenter)
    g_gui = { visible = false }
    function g_gui:getIsGuiVisible() return self.visible end
    for name, row in pairs(actions) do
        local action = InputAction.new(name, row[1])
        g_inputBinding.nameActions[name] = action
        g_inputBinding.defaults[name] = row[3] or row[2]
        for i, chord in ipairs(row[2]) do
            g_inputBinding:addBinding(action, Binding.new(KB, F201Controls.keys(chord), "+", "+", 0, i))
        end
    end
    -- Counts every native attempt per action, whatever it returns.
    local native = InputBinding.registerActionEvent
    g_inputBinding.registerActionEvent = function(self, actionName, ...)
        self.attempts[actionName] = (self.attempts[actionName] or 0) + 1
        return native(self, actionName, ...)
    end
    return g_inputBinding
end

--- The local player: load registers, show and hide only switch the listener.
function F201Controls.newPlayer()
    local player = { isOwner = true, targeter = { removeTargetType = function() end } }
    player.inputComponent = setmetatable({ player = player }, PlayerInputComponent_mt)
    function player:load()
        g_inputBinding:setContext(PlayerInputComponent.INPUT_CONTEXT_NAME)
        self.inputComponent:registerActionEvents()
    end
    function player:show() self.inputComponent:listenForBindingChanges() end
    function player:hide() self.inputComponent:stopListeningForBindingChanges() end
    function player:enter(vehicle)
        g_inputBinding:setContext(Vehicle.INPUT_CONTEXT_NAME, true, false)
        self:hide()
        g_messageCenter:subscribe(MessageType.INPUT_BINDINGS_CHANGED, vehicle.requestActionEventUpdate, vehicle)
        vehicle:requestActionEventUpdate()
        self.vehicle = vehicle
    end
    function player:leave()
        g_messageCenter:unsubscribe(MessageType.INPUT_BINDINGS_CHANGED, self.vehicle)
        self.vehicle = nil
        self:show()
        g_inputBinding:setContext(PlayerInputComponent.INPUT_CONTEXT_NAME)
    end
    return player
end

function F201Controls.newVehicle() return setmetatable({}, Vehicle_mt) end

--- The base game's Controls page clearing one key (ControlsController.lua:361).
function F201Controls.controlsClear(actionName, index)
    g_inputBinding:deleteBinding(KB, actionName, index, "+")
    g_inputBinding:commitBindingChanges()
end

--- SettingsHub 1.2.0.0, RfKeybindActionDialog:_assignRebind: replaces the action's
--- first keyboard key, commits, saves. It cannot reach a second key.
function F201Controls.hubRebind(actionName, chord)
    local ib = g_inputBinding
    local index = 1
    for _, b in pairs(ib:getActionByName(actionName):getBindings()) do
        if b.deviceId == KB and b.axisComponent == "+" then index = b.index break end
    end
    ib:updateBinding(KB, actionName, index, "+", KB, F201Controls.keys(chord), "+", 0)
    ib:commitBindingChanges()
    ib:saveToXMLFile()
end

--- SettingsHub 1.2.0.0, RfKeybindActionDialog:_resetSuiteBindings: deletes every key
--- of the listed actions, refills the modDesc defaults, commits, saves.
function F201Controls.hubReset(actionNames)
    local ib = g_inputBinding
    for _, name in ipairs(actionNames) do
        local action, snapshot = ib:getActionByName(name), {}
        for _, b in pairs(action:getBindings()) do snapshot[#snapshot + 1] = b end
        for _, b in ipairs(snapshot) do ib:deleteBinding(b.deviceId, name, b.index, b.axisComponent) end
        action.bindingsKnown = false
    end
    ib:loadModBindingDefaults()
    for _, name in ipairs(actionNames) do ib:getActionByName(name).bindingsKnown = true end
    ib:commitBindingChanges()
    ib:saveToXMLFile()
end

function F201Controls.events(contextName, actionName)
    local context = g_inputBinding.contexts[contextName]
    return context ~= nil and context.actionEvents[g_inputBinding.nameActions[actionName]] or {}
end

--- Runs `fn` as an open dialog does: a GUI is visible and MENU holds the input.
function F201Controls.inDialog(fn)
    local ib, back = g_inputBinding, g_inputBinding.currentContextName
    g_gui.visible = true
    ib:setContext("MENU")
    fn()
    ib:setContext(back)
    g_gui.visible = false
end

--- Dispatches a chord to the events the CURRENT context holds. A simulated chord:
--- it says which events would answer, never that a keyboard press arrives.
function F201Controls.chord(chord)
    local pressed = Binding.new(KB, F201Controls.keys(chord), "+", "+", 0, 1)
    for action, events in pairs(g_inputBinding.actionEvents) do
        for _, binding in pairs(action:getActiveBindings()) do
            if binding:hasEventCollision(pressed) then
                for _, event in ipairs(events) do
                    if event.isActive then event.callback(event.targetObject, event.actionName, 1) end
                end
            end
        end
    end
end

--- Position of a target in the listener list (nil when absent), and its row count.
function F201Controls.listener(target)
    local first, rows = nil, 0
    for i, row in ipairs(g_messageCenter.subscribers[MessageType.INPUT_BINDINGS_CHANGED] or {}) do
        if row.callbackTarget == target then first, rows = first or i, rows + 1 end
    end
    return first, rows
end
