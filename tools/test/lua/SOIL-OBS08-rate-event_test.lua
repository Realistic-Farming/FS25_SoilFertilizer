--!load: src/utils/Logger.lua, src/config/Constants.lua, src/SprayerRateManager.lua, src/network/NetworkEvents.lua
local vehicle = {id=7}
local rates = SprayerRateManager.new()
g_SoilFertilityManager = {sprayerRateManager=rates}
g_server = nil
NetworkUtil = {getObject=function(id) if id == 42 then return vehicle end end}
local function deliver(event, class)
    local stream = _sfMockStream()
    event:writeStream(stream, nil)
    class.emptyNew():readStream(stream, nil)
    T.eq("wire types agree", stream.typeErrors, 0)
    T.eq("wire fully consumed", stream.r, #stream.q + 1)
end
deliver(SoilSprayerRateEvent.new(42,8,true), SoilSprayerRateEvent)
deliver(SoilSprayerAutoModeEvent.new(42,true), SoilSprayerAutoModeEvent)
deliver(SoilSprayerRateEvent.new(42,2,false), SoilSprayerRateEvent)
T.eq("remote automatic rate", rates:getMultiplier(7), 0.2)
deliver(SoilSprayerAutoModeEvent.new(42,false), SoilSprayerAutoModeEvent)
T.eq("remote manual rate restored", rates:getMultiplier(7), 0.8)
deliver(SoilSprayerAutoModeEvent.new(42,true), SoilSprayerAutoModeEvent)
deliver(SoilSprayerRateEvent.new(42,6,true), SoilSprayerRateEvent)
deliver(SoilSprayerRateEvent.new(42,2,false), SoilSprayerRateEvent)
deliver(SoilSprayerAutoModeEvent.new(42,false), SoilSprayerAutoModeEvent)
T.eq("remote explicit selection during AUTO survives", rates:getMultiplier(7), 0.6)
