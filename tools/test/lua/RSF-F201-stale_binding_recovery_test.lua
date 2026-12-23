--!load: tools/test/lua/f201_model_binding.lua, src/utils/SoilContextInput.lua, src/SoilFertilityManager.lua
--!text: src/settings/SoilSettingsUI.lua
-- Deleting a binding in Controls can update InputAction.bindings while
-- activeBindings still contains the old entry. Open the settings frame to
-- exercise SoilSettingsUI's single binding-change subscriber, then publish
-- the change and check recovery with either subscriber order.

SoilLogger = { info=function() end, warning=function() end, error=function() end, debug=function() end }
GS_PRIO_HIGH = 3
PlayerInputComponent = {registerActionEvents=function() end}

-- The UI side of the single subscriber, modelled only as far as the subscription.
-- onFrameOpen keeps going afterwards into settings rows this file does not model,
-- so it is pcall'ed: the subscribe happens early and is what matters here.
local uiLoaded = false
local function loadProductionUI()
    if uiLoaded then return end
    -- SoilSettingsUI reads SettingsSchema.byId while building rows, so the stub goes
    -- in before its chunk runs. It is carried as source text rather than on --!load
    -- for exactly that reason; the chunk itself is production, unmodified.
    SettingsSchema = SettingsSchema or { byId = {}, items = {} }
    -- its init() runs at chunk load and appends to the vanilla settings frame,
    -- so the two engine handles that needs are in place first.
    Utils = Utils or {}
    Utils.appendedFunction = Utils.appendedFunction or function(a, b)
        return function(...) if a ~= nil then a(...) end return b(...) end
    end
    InGameMenuSettingsFrame = InGameMenuSettingsFrame or { onFrameOpen = function() end }
    assert(load(SOURCE_TEXT["src/settings/SoilSettingsUI.lua"],
        "=src/settings/SoilSettingsUI.lua", "t", _ENV))()
    uiLoaded = true
end

local function installProductionSubscriber(frame)
    loadProductionUI()
    UIHelper = UIHelper or {}
    UIHelper.createSectionHeader = function(_, text)
        return { setText = function(_, t) frame.headerText = t end, text = text }
    end
    SoilUtils = SoilUtils or {}
    SoilUtils.isPlayerAdmin = function() return true end
    tr = tr or function(key) return key end
    SoilLiveHint = nil
    SoilSettingsUI.releaseHeaderSubscription = SoilSettingsUI.releaseHeaderSubscription
        or function() end
    pcall(SoilSettingsUI.onFrameOpen, SoilSettingsUI, frame)
end

local function makeCase(soilFirst, keepConflict)
    local binding = F201Model.installEngine({"SF_SCOUT", "SF_TREATMENT"})
    local messageType = "INPUT_BINDINGS_CHANGED"
    MessageType = { INPUT_BINDINGS_CHANGED=messageType }
    local listeners = {}
    g_messageCenter = {
        subscribe=function(_, _, callback, target) listeners[#listeners+1]={callback=callback,target=target} end,
        unsubscribe=function(_, _, target)
            for i=#listeners,1,-1 do if listeners[i].target==target then table.remove(listeners,i) end end
        end,
        publish=function()
            local snapshot={}; for i,row in ipairs(listeners) do snapshot[i]=row end
            for _,row in ipairs(snapshot) do row.callback(row.target) end
        end
    }
    g_messageCenter:subscribe(messageType, function()
        PlayerInputComponent.registerActionEvents({player={isOwner=true}})
    end, {})
    local competitorBinding={id="quote", deviceId=1, index=1}
    local competitor={bindings={competitorBinding},activeBindings={competitorBinding}}
    function competitor:getBindings() return self.bindings end
    function competitor:getActiveBindings() return self.activeBindings end
    function competitor:resetActiveBindings()
        self.activeBindings={}; for _,item in ipairs(self.bindings) do self.activeBindings[#self.activeBindings+1]=item end
    end
    binding.nameActions.ControlCenter=competitor
    local context=binding:context("PLAYER")
    local competingEvent={id="ControlCenter|PLAYER",actionName="ControlCenter",targetObject={},callback=function() end,
        triggerDown=true, isActive=true}
    context.actionEvents[competitor]={competingEvent}
    binding.events[competingEvent.id]=competingEvent
    local nativeRegister=binding.registerActionEvent
    binding.registerActionEvent=function(self, actionName, ...)
        if actionName=="SF_SCOUT" then
            for _,item in ipairs(competitor:getActiveBindings()) do
                if item.id=="quote" then self.attempts=self.attempts+1; self.refused=self.refused+1; return false,nil end
            end
        end
        return nativeRegister(self,actionName,...)
    end
    local mission={getIsClient=function() return true end,getIsServer=function() return true end}
    g_currentMission=mission
    g_localPlayer={isOwner=true}
    g_masterHUD=nil
    local scoutCalls=0
    local manager=setmetatable({mission=mission,soilHUD={},settingsPanel={},soilMapOverlay={}}, {__index=SoilFertilityManager})
    manager.onScoutInput=function() scoutCalls=scoutCalls+1 end
    manager.onTreatmentInput=function() end
    g_SoilFertilityManager=manager
    manager:installContextInput(mission)
    local record=SoilContextInput.record(SoilFertilityManager,"_f201Input")
    PlayerInputComponent.registerActionEvents({player={isOwner=true}})
    T.eq((soilFirst and "soil-first" or "native-first").." refuses Scout while the other active chord still conflicts",
        binding:count("PLAYER","SF_SCOUT"),0)

    -- THE ONE SUBSCRIBER, from production, installed the way the game installs it.
    local frame={gameSettingsLayout={}}
    installProductionSubscriber(frame)
    T.eq((soilFirst and "soil-first" or "native-first").." production installed exactly one more subscriber",
        #listeners,2)

    -- Exact Controls deletion behavior: committed list changes; active cache does not.
    if keepConflict then competitor.bindings={competitorBinding} else competitor.bindings={} end
    if soilFirst then listeners[1],listeners[2]=listeners[2],listeners[1] end
    local attemptsBefore=binding.attempts
    g_messageCenter:publish(messageType)
    if keepConflict then
        T.eq((soilFirst and "soil-first" or "native-first").." retained chord still blocks Scout",
            binding:count("PLAYER","SF_SCOUT"),0)
        T.eq("still-owned competitor binding is not reset",#competitor.activeBindings,1)
    else
        T.eq((soilFirst and "soil-first" or "native-first").." removed chord admits one Scout",
            binding:count("PLAYER","SF_SCOUT"),1)
        T.eq((soilFirst and "soil-first" or "native-first").." native callback remains present once",
            #context.actionEvents[competitor],1)
        T.eq((soilFirst and "soil-first" or "native-first").." one admitted Scout attempt after stale cache repair",
            binding.attempts-attemptsBefore,1)
        T.eq("Treatment remains single during binding recovery",binding:count("PLAYER","SF_TREATMENT"),1)
        T.eq("removed competing active cache is cleared",#competitor.activeBindings,0)
        local scout=binding:first("PLAYER","SF_SCOUT")
        if scout ~= nil then scout.callback(scout.targetObject,scout.actionName,1) end
        T.eq("recovered Scout callback reaches live manager",scoutCalls,1)

        -- REPLAY: a second publish with nothing left to repair must not add a
        -- second Scout event or a second admitted attempt.
        local attemptsAfter=binding.attempts
        g_messageCenter:publish(messageType)
        T.eq((soilFirst and "soil-first" or "native-first").." a replayed binding change leaves one Scout",
            binding:count("PLAYER","SF_SCOUT"),1)
        T.eq((soilFirst and "soil-first" or "native-first").." a replayed binding change admits no further attempt",
            binding.attempts-attemptsAfter,0)
    end

    -- UNLOAD: retire tears the record down; it does not promise to unregister what
    -- the engine already holds, so the claim here is that the handler goes INERT.
    -- A publish after unload must raise nothing and must not add another Scout.
    local scoutsAtUnload = binding:count("PLAYER","SF_SCOUT")
    SoilContextInput.retire(record)
    local okAfterRetire = pcall(function() g_messageCenter:publish(messageType) end)
    T.eq((soilFirst and "soil-first" or "native-first").." publishing after unload is harmless",okAfterRetire,true)
    T.eq((soilFirst and "soil-first" or "native-first").." unload leaves the Scout count where it was",
        binding:count("PLAYER","SF_SCOUT"),scoutsAtUnload)
end

makeCase(false,false)
makeCase(true,false)
makeCase(false,true)
makeCase(true,true)

-- NO-OP OWNER CASE: with no local owner the handler must decline rather than
-- re-register, and must report that it did nothing.
do
    local binding = F201Model.installEngine({"SF_SCOUT"})
    MessageType = { INPUT_BINDINGS_CHANGED="INPUT_BINDINGS_CHANGED" }
    g_currentMission={getIsClient=function() return true end,getIsServer=function() return true end}
    local manager=setmetatable({mission=g_currentMission,soilHUD={},settingsPanel={},soilMapOverlay={}}, {__index=SoilFertilityManager})
    manager.onScoutInput=function() end
    manager.onTreatmentInput=function() end
    g_SoilFertilityManager=manager
    g_localPlayer={isOwner=true}
    manager:installContextInput(g_currentMission)
    local record=SoilContextInput.record(SoilFertilityManager,"_f201Input")
    g_localPlayer=nil                      -- no local owner any more
    T.eq("the handler declines when there is no local owner",
        SoilContextInput.onBindingsChanged(record, binding),false)
    T.eq("the handler declines a missing record", SoilContextInput.onBindingsChanged(nil, binding),false)
    SoilContextInput.retire(record)
end

T.summary()
