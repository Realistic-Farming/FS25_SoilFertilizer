--!load: src/utils/Logger.lua, src/config/Constants.lua, src/SprayerRateManager.lua, src/network/NetworkEvents.lua
local vehicle = {id=7}
local serverRates = SprayerRateManager.new()
serverRates:setManualIndex(7,8)
serverRates:setAutoMode(7,true)
serverRates:setIndex(7,2)
local sent, broadcasts = {}, {}
local connection = {sendEvent=function(_,e) sent[#sent+1]=e end}
g_server = {bA=nil, broadcastEvent=function(_,e) broadcasts[#broadcasts+1]=e end}
g_currentMission = {vehicleSystem={vehicles={vehicle,{id=8}}}}
g_SoilFertilityManager = {settings={},soilSystem={fieldData={}},sprayerRateManager=serverRates}
NetworkUtil = {getObjectId=function(v) return v.id+35 end,
    getObject=function(id) if id==42 then return vehicle end end}
SoilRequestFullSyncEvent.new():run(connection)
local clientRates = SprayerRateManager.new()
local function deliver(e, class)
    local wire = _sfMockStream()
    e:writeStream(wire,nil)
    class.emptyNew():readStream(wire,nil)
    T.eq("event stream drains",wire.r,#wire.q+1)
end
g_server = nil
g_SoilFertilityManager.sprayerRateManager = clientRates
local count=0
for _,e in ipairs(sent) do
    if e.className=="SoilSprayerRateEvent" then deliver(e,SoilSprayerRateEvent); count=count+1
    elseif e.className=="SoilSprayerAutoModeEvent" then deliver(e,SoilSprayerAutoModeEvent); count=count+1 end
end
T.eq("join sends only the active vehicle's three rate messages",count,3)
T.eq("joining peer sees active AUTO",clientRates:getAutoMode(7),true)
T.eq("joining peer sees calculated rate",clientRates:getMultiplier(7),0.2)
g_server = {broadcastEvent=function(_,e) broadcasts[#broadcasts+1]=e end}
g_SoilFertilityManager.sprayerRateManager = serverRates
SoilSprayerAutoModeEvent.new(42,false):run(nil)
T.eq("server restores manual rate",serverRates:getMultiplier(7),0.8)
g_server = nil
g_SoilFertilityManager.sprayerRateManager = clientRates
deliver(broadcasts[1],SoilSprayerAutoModeEvent)
T.eq("joining peer restores same manual rate",clientRates:getMultiplier(7),0.8)
T.eq("joining peer leaves AUTO",clientRates:getAutoMode(7),false)
