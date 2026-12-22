--!load: src/utils/Logger.lua, src/integrations/SoilStateLedgerBridge.lua, src/TopographyCache.lua, src/integrations/SoilTopographyBridge.lua, src/SoilFertilityManager.lua
-- Read-only #1278 characterization. Modeled StateLedger and actual Soil bridge callbacks,
-- actual topography cache, with only XML/filesystem and the primary soil object modeled.
SLLogger={debug=function() end,info=function() end,warning=function() end,error=function() end}
SoilLogger={debug=function() end,info=function() end,warning=function() end,error=function() end}
local files={}
local function clone(t)
 if type(t)~='table' then return t end
 local c={} for k,v in pairs(t) do c[k]=clone(v) end return c
end
-- Model the external Ledger's registration, single delivery and durable snapshot.
-- Soil's actual bridge and serialization callbacks remain under test.
local ledgerFiles={}
local function newLedger()
 local owner={hooks={},order={},delivered={}}
 function owner:getSaveFilePath() return 'disposable/RealisticFarming_MasterState.xml' end
 function owner:deliver(name)
  if not self.parsed or self.delivered[name] then return end
  self.delivered[name]=true
  self.hooks[name].deserialize(clone(self.parsed[name]))
 end
 function owner:registerModule(name,hooks)
  if self.hooks[name] then return false end
  self.hooks[name]=hooks;self.order[#self.order+1]=name;self:deliver(name)
  return true
 end
 function owner:parseFile()
  self.parsed=clone(ledgerFiles[self:getSaveFilePath()] or {})
  for _,name in ipairs(self.order) do self:deliver(name) end
 end
 function owner:save()
  local data={}
  for _,name in ipairs(self.order) do data[name]=clone(self.hooks[name].serialize()) end
  ledgerFiles[self:getSaveFilePath()]=data
 end
 return owner
end
local function readLedger(path) return clone(ledgerFiles[path]) end
local function handle(path,map)
 return {setInt=function(_,k,v) map[k]=v end,setString=function(_,k,v) map[k]=v end,
 setBool=function(_,k,v) map[k]=v end,getInt=function(_,k,d) if map[k]==nil then return d end return map[k] end,
 getString=function(_,k,d) if map[k]==nil then return d end return map[k] end,
 getBool=function(_,k,d) if map[k]==nil then return d end return map[k] end,
 save=function() files[path]=clone(map);return true end,delete=function() end}
end
XMLFile={create=function(_,path) return handle(path,{}) end,loadIfExists=function(_,path)
 if not files[path] then return nil end return handle(path,clone(files[path])) end}
function fileExists(path) return files[path]~=nil end
local function mission()
 local owner=newLedger()
 g_currentMission={missionInfo={savegameDirectory='disposable'},stateLedger=owner,terrainSize=48,
  environmentAreaSystem={getWaterYAtWorldPosition=function() return 1 end},getIsServer=function() return true end}
 return owner
end
local function activationManager(soilSystem,topography)
 soilSystem.initialize=soilSystem.initialize or function(self) self.isInitialized=true end
 soilSystem.prePopulateAllZoneData=soilSystem.prePopulateAllZoneData or function() end
 local mgr={soilSystem=soilSystem,topography=topography,
  loadSoilData=function() end,seedGRLEFromFieldData=function() end,
  initGuiParts=function() end,_groundMissionStarted=function() end,
  registerGrowthFamilyDispatch=function() end}
 setmetatable(mgr,{__index=SoilFertilityManager})
 topography.installTerrainListener=function() return true end
 return mgr
end
local first=mission()
local topo=TopographyCache.new({})
topo:initialize()
topo.axisX,topo.axisZ,topo._waterDist=4,4,{[7]=42}
local primary={isInitialized=true,getSoilStateTable=function() return {fields={[7]={nitrogen=80}}} end}
SoilStateLedgerBridge.register({soilSystem=primary})
SoilTopographyBridge.register({topography=topo})
first:save()
local path=first:getSaveFilePath()
local original=readLedger(path)
T.eq('original primary',original.SoilFertilizer_Soil.soil.fields[7].nitrogen,80)
T.eq('original topography',original.SoilFertilizer_Topography.waterDist[7],42)
local second=mission()
second:parseFile()
local idle={isInitialized=false,getSoilStateTable=function() error('must not serialize idle primary') end}
local freshTopo=TopographyCache.new({})
SoilStateLedgerBridge.register({soilSystem=idle})
SoilTopographyBridge.register({topography=freshTopo})
T.eq('primary delivered while disabled',SoilStateLedgerBridge.pendingState.soil.fields[7].nitrogen,80)
T.eq('topography not initialized while disabled',freshTopo.isInitialized,false)
second:save()
local saved=readLedger(path)
T.eq('primary history retained across disabled save',saved.SoilFertilizer_Soil.soil.fields[7].nitrogen,80)
T.eq('topography retained after disabled save',saved.SoilFertilizer_Topography.waterDist[7],42)
second:save()
local repeated=readLedger(path)
T.eq('repeated disabled save retains topography',repeated.SoilFertilizer_Topography.waterDist[7],42)
local third=mission()
third:parseFile()
SoilStateLedgerBridge.register({soilSystem={isInitialized=false}})
local reopened=TopographyCache.new({})
SoilTopographyBridge.register({topography=reopened})
reopened:initialize()
reopened.axisX,reopened.axisZ=3,4
T.eq('mismatched geometry is not applied',SoilTopographyBridge.applyPending(reopened),false)
reopened.axisX,reopened.axisZ=4,4
T.eq('matching geometry accepts pending data',SoilTopographyBridge.applyPending(reopened),true)
T.eq('cold reopened topography restores the delivered value',reopened._waterDist[7],42)
T.eq('cold primary still retained',SoilStateLedgerBridge.pendingState.soil.fields[7].nitrogen,80)
reopened._waterDist[7]=57
third:save()
local normal=readLedger(path)
T.eq('initialized changes are written normally',normal.SoilFertilizer_Topography.waterDist[7],57)

-- An older disabled save can contain the zero-size table emitted before the topography
-- cache was built. It remains the only valid source while disabled, but must stop winning
-- serialization after the real manager activation has rebuilt a compatible cache.
local invalidOld={schema=1,cellSize=12,axisX=0,axisZ=0,waterDist={}}
ledgerFiles[path]={
 SoilFertilizer_Soil=clone(original.SoilFertilizer_Soil),
 SoilFertilizer_Topography=invalidOld,
}
local fourth=mission()
local disabledSoil={isInitialized=false,getSoilStateTable=function() return {fields={[7]={nitrogen=80}}} end}
local disabledTopo=TopographyCache.new({})
local disabledMgr=activationManager(disabledSoil,disabledTopo)
SoilStateLedgerBridge.register(disabledMgr)
SoilTopographyBridge.register(disabledMgr)
fourth:parseFile()
T.eq('old zero-size block is rejected before cache build',SoilTopographyBridge.applyPending(disabledTopo),false)
fourth:save()
T.eq('disabled save passes the old pending block through unchanged',readLedger(path).SoilFertilizer_Topography.axisX,0)

g_server={}
T.eq('real manager enable activates successfully',disabledMgr:activateSoilSystem(),true)
T.eq('manager built the current 4-cell axis',disabledTopo.axisX,4)
T.eq('manager built the current 4-cell depth',disabledTopo.axisZ,4)
T.eq('old dimensions remain rejected after build',SoilTopographyBridge.applyPending(disabledTopo),false)
fourth:save()
local rebuilt=readLedger(path)
T.eq('next owner save publishes built axis instead of stale zero-size pending data',rebuilt.SoilFertilizer_Topography.axisX,4)
T.eq('next owner save publishes built depth',rebuilt.SoilFertilizer_Topography.axisZ,4)
local builtWater=rebuilt.SoilFertilizer_Topography.waterDist
local waterCount=0
for _ in pairs(builtWater) do waterCount=waterCount+1 end
T.eq('next owner save publishes all 16 rebuilt water cells',waterCount,16)
T.eq('primary soil history remains in the same generation',rebuilt.SoilFertilizer_Soil.soil.fields[7].nitrogen,80)

local fifth=mission()
-- There is no water available to the cold rebuild. Its value must come from the save.
g_currentMission.environmentAreaSystem.getWaterYAtWorldPosition=function() return nil end
local coldSoil={isInitialized=false,getSoilStateTable=function() return {fields={[7]={nitrogen=80}}} end}
local coldTopo=TopographyCache.new({})
local coldMgr=activationManager(coldSoil,coldTopo)
SoilStateLedgerBridge.register(coldMgr)
SoilTopographyBridge.register(coldMgr)
fifth:parseFile()
T.eq('cold manager activation uses normal topography builder',coldMgr:activateSoilSystem(),true)
T.eq('cold current geometry agrees with saved generation',coldTopo.axisX,4)
T.eq('cold load applies rebuilt water grid',coldTopo._waterDist[1],0)
T.summary()
