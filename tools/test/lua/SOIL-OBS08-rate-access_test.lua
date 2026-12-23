--!load: src/utils/Logger.lua, src/config/Constants.lua, src/SprayerRateManager.lua, src/network/NetworkEvents.lua
-- Real rate event and manager. The server owns the farm lookup and access decision.
local v = {id=72,ownerFarmId=3}
local rm = SprayerRateManager.new()
g_SoilFertilityManager = {sprayerRateManager=rm}
NetworkUtil = {getObject=function(i) if i==903 then return v end end}
local rebroadcast, rates = 0, {}
g_server={broadcastEvent=function(self,event,ignored,sender)
    rebroadcast=rebroadcast+1
    rates[rebroadcast]={event.manual,event.rateIndex,sender}
end}
local handler={canFarmAccess=function(self,farm,vehicle)
    if farm==90 then error("access handler unavailable") end
    return vehicle==v and (farm==vehicle.ownerFarmId or farm==5)
end}
g_currentMission={getFarmId=function(self,c) return c.actor end,accessHandler=handler}
local function send(conn,manual,index)
    local stream=_sfMockStream()
    SoilSprayerRateEvent.new(903,index,manual):writeStream(stream,nil)
    SoilSprayerRateEvent.emptyNew():readStream(stream,conn)
    T.eq("rate payload consumed",stream.r,#stream.q+1)
    T.eq("rate payload types",stream.typeErrors,0)
end
local function denied(c,flag)
    local before=rm:getIndex(72)
    local saved=rm.vehicleManualRates[72]
    local n=rebroadcast
    send(c,flag,3)
    T.eq("unauthorized rate leaves index unchanged",rm:getIndex(72),before)
    T.eq("denial preserves the saved manual preset",rm.vehicleManualRates[72],saved)
    T.eq("unauthorized rate does not broadcast",rebroadcast,n)
end
rm:setManualIndex(72,8)
rm:setAutoMode(72,true)
rm:setIndex(72,2)
for _,manual in ipairs({true,false}) do
    for _,actor in ipairs({4,0,90}) do denied({actor=actor},manual) end
    denied({},manual)
    g_currentMission.accessHandler=nil
    denied({actor=3},manual)
    g_currentMission.accessHandler=handler
end
local function allowed(c,flag,index)
    local n=rebroadcast
    send(c,flag,index)
    T.eq("permitted rate applied",rm:getIndex(72),index)
    T.eq("one rebroadcast",rebroadcast,n+1)
    T.eq("echo manual bit",rates[n+1] and rates[n+1][1],flag)
    T.eq("echo index",rates[n+1] and rates[n+1][2],index)
    T.eq("exclude sender",rates[n+1] and rates[n+1][3],c)
end
-- Owner edits the remembered preset, permitted contractor changes only the live rate.
allowed({actor=3},true,6)
allowed({actor=5},false,5)
rm:setAutoMode(72,false)
T.eq("automatic update leaves the owner's preset intact",rm:getIndex(72),6)
allowed({getIsLocal=function() return true end},true,7)
