--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/SprayerRateManager.lua, src/network/NetworkEvents.lua, src/network/SoilSensorEvents.lua, src/SoilFertilityManager.lua
-- The selected tool shares the tractor's rate. Exercise the actual input, sender,
-- wire, authoritative server receiver and a second client's broadcast receiver.
local root = {id=87, getActiveFarm=function() return 3 end}
local tool = {id=91, rootVehicle=root, spec_sprayer={}}
g_localPlayer = {getIsInVehicle=function() return true end, getCurrentVehicle=function() return tool end}
NetworkUtil = {
    getObjectId=function(v) if v == root then return 142 end end,
    getObject=function(n) if n == 142 then return root end end
}
local client, server, peer = SprayerRateManager.new(), SprayerRateManager.new(), SprayerRateManager.new()
for _, manager in ipairs({client, server, peer}) do manager:setIndex(root.id, 6) end
local sent, echoes = {}, {}
local remote = {farm=3, getIsServer=function() return false end}
local link = {
    getIsServer=function() return true end,
    sendEvent=function(_,event) sent[#sent+1]=event end
}
local host = {
    broadcastEvent=function(_,event,ignore,except)
        T.eq("broadcast excludes sender", except, remote)
        echoes[#echoes+1]=event
    end
}
g_client = {getServerConnection=function() return link end}
g_currentMission = {
    getIsClient=function() return true end,
    userManager={getUserByConnection=function(_,c) if c==remote then return {id=1} end end},
    getFarmId=function(_,c) return c.farm end,
    accessHandler={canFarmAccess=function(_,farm,v) return farm==3 and v==root end}
}
local fm = setmetatable({
    sprayerRateManager=client, settings={autoRateControl=true}, _autoRateTimer=0,
    soilHUD={cachedFieldId=9, getSprayerFillType=function() return {name="UREA"} end},
    soilSystem={getFieldInfo=function() return {nitrogen={value=100}} end}
}, {__index=SoilFertilityManager})
g_SoilFertilityManager, g_server = fm, nil
local function deliver(event, class, connection)
    local s = _sfMockStream()
    event:writeStream(s, connection)
    class.emptyNew():readStream(s, connection)
    T.eq("matching event types", s.typeErrors, 0)
    T.eq("all event fields consumed", s.r, #s.q+1)
end
local function transfer(i, class, index, manual)
    T.eq("one message per change", #sent, i)
    local event = sent[i]
    if not event then return end
    T.eq("uses root network ID", event.vehicleNetId, 142)
    if index then
        T.eq("rate on wire", event.rateIndex, index)
        if client.setManualIndex then T.eq("manual flag", event.manual, manual) end
    end
    g_server, fm.sprayerRateManager = host, server
    local before = server:getIndex(root.id)
    deliver(event, class, {farm=4})
    T.eq("foreign farm cannot set rate", server:getIndex(root.id), before)
    T.eq("foreign farm cannot set mode", server:getAutoMode(root.id), peer:getAutoMode(root.id))
    T.eq("denied message is not relayed", #echoes, i-1)
    deliver(event, class, remote)
    T.eq("one allowed broadcast", #echoes, i)
    g_server, fm.sprayerRateManager = nil, peer
    if echoes[i] then deliver(echoes[i], class, link) end
    for _, manager in ipairs({server, peer}) do
        T.eq("root rate converges", manager:getIndex(root.id), client:getIndex(root.id))
        T.eq("root mode converges", manager:getAutoMode(root.id), client:getAutoMode(root.id))
        T.eq("tool has no independent rate", manager.vehicleRates[tool.id], nil)
    end
    fm.sprayerRateManager = client
end
T.eq("sender remains registered alongside sensor events", type(SoilNetworkEvents_SendSprayerRate), "function")
fm:onSprayerRateUpInput()
T.eq("local up", client:getIndex(root.id), 7)
transfer(1, SoilSprayerRateEvent, 7, true)
fm:onSprayerRateDownInput()
T.eq("local down", client:getIndex(root.id), 6)
transfer(2, SoilSprayerRateEvent, 6, true)
fm:onToggleAutoInput()
transfer(3, SoilSprayerAutoModeEvent)
fm:updateAutoRates(5000)
T.ok("automatic calculation changed the live rate", client:getIndex(root.id) ~= 6)
transfer(4, SoilSprayerRateEvent, client:getIndex(root.id), false)
fm:onToggleAutoInput()
transfer(5, SoilSprayerAutoModeEvent)
if client.setManualIndex then T.eq("manual preset restored after Auto", peer:getIndex(root.id), 6) end
g_localPlayer = nil
fm:onSprayerRateUpInput()
T.eq("no event after leaving the cab", #sent, 5)
