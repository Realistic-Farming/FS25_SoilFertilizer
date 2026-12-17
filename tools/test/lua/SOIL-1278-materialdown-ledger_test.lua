--!load: src/utils/Logger.lua, src/MaterialDown.lua, src/YardLadder.lua, src/integrations/MaterialDownCodec.lua, src/integrations/SoilMaterialDownBridge.lua, src/SoilFertilityManager.lua
-- Real Soil bridge callbacks with modeled external Ledger and game XML/filesystem.
SLLogger={debug=function() end,info=function() end,warning=function() end,error=function() end}
SoilLogger={debug=function() end,info=function() end,warning=function() end,error=function() end}
Utils={getUniqueId=function() return 'fixture-epoch' end}
g_server={}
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
function loadXMLFile(_,path) return files[path] end
function getXMLString(x,k) return x[k] end
function hasXMLProperty(x,k)
 for key in pairs(x) do if key:sub(1,#k)==k then return true end end return false
end
function setXMLString(x,k,v) x[k]=v end
function delete() end
function getUserProfileAppPath() return 'profile/' end
Files={new=function(path)
 T.eq('manager carry-forward reads the committed career directory',path,'profile/savegame2')
 return {files={{filename='soilData.xml',isDirectory=false}}}
end}
function copyFile(src,dst)
 files[dst]=clone(files[src])
 return files[dst]~=nil
end
local function mission()
 local owner=newLedger()
 local marker={}
 g_currentMission={missionInfo={savegameDirectory='disposable',savegameIndex=2,isValid=true,xmlFile=marker},stateLedger=owner,
  getIsServer=function() return true end}
 return owner,marker
end
local function arm(md)
 SoilValueMaps={RAW_MAX=255}
 local noop=function() end
 return md:arm({available=true,applyRawDeltaToLayer=noop,setPolygonWhere=noop,hasAnyInBand=noop,
  readRawAtWorld=noop,getLayerEntry=function() return {} end})
end
local function save(owner,md,marker)
 md:openSaveInvocation({})
 SoilMaterialDownBridge.saveStore(md,g_currentMission.missionInfo)
 owner:save()
 files['disposable/careerSavegame.xml']=clone(marker)
end
local function saveDisabledThroughManager(owner,md,marker)
 local manager={soilSystem={isInitialized=false,materialDown=md}}
 setmetatable(manager,{__index=SoilFertilityManager})
 manager:saveSoilData(g_currentMission.missionInfo)
 owner:save()
 -- FS25 recreates careerSavegame.xml for the staged save, so the marker must be re-emitted
 -- into this new document in the same save callback.
 files['disposable/careerSavegame.xml']=clone(marker)
end
local first,marker=mission()
local live=MaterialDown.new()
SoilMaterialDownBridge.beginLoad(live)
SoilMaterialDownBridge.registerLedger(live)
live:beginLoad(nil,true)
live:finishLoad()
arm(live)
live.rowValidator=YardLadder.validateRows
live.baleConditionMeta.nextTokenSerial=4
live.objects.yl_1={schema=YardLadder.ROW_SCHEMA,token='yl_1',nativeBaleUniqueId='bale-1',
 nativeFillType='GRASS_WINDROW',observedLitres=100,carrierState='WORLD',rowRevision=0,
 nextCarrierEventSequence=1,portions={{historyId='yh_2',sourceStreamId='ys_3',
 nextEventSequence=2,portionRevision=1,litres=100,profileId=YardLadder.PROFILE_ID,
 profileVersion=1,historyKnowledge='UNKNOWN',condition=0.37,birthWetnessKnown=false,
 observedFromDay=7,lastSettledDay=7,conditionGeneration=1}}}
live.activeFields[13]=true
live.ageAppliedThroughDay=7
save(first,live,marker)
local path=first:getSaveFilePath()
local original=readLedger(path).SoilFertilizer_MaterialDown
T.eq('initial complete',original.saveStatus,MaterialDown.SAVE_STATUS.COMPLETE)
local second,marker2=mission()
local pending=MaterialDown.new()
SoilMaterialDownBridge.beginLoad(pending)
SoilMaterialDownBridge.registerLedger(pending)
second:parseFile()
T.eq('delivered while pending',pending.loadState,MaterialDown.LOAD.PENDING)
T.eq('payload not yet live',pending.objects['yl_1'],nil)
-- Ordinary save with the family unarmed, before YardLadder:_ensureLoaded.
files['profile/savegame2/soilData.xml']={legacy='retained'}
saveDisabledThroughManager(second,pending,marker2)
local saved=readLedger(path).SoilFertilizer_MaterialDown
T.eq('pending retains complete status',saved.saveStatus,MaterialDown.SAVE_STATUS.COMPLETE)
T.eq('pending retains row',saved.objects and saved.objects['yl_1'] and saved.objects['yl_1'].portions[1].condition,0.37)
T.eq('pending retains metadata',saved.baleConditionMeta and saved.baleConditionMeta.nextTokenSerial,4)
T.eq('pending retains active fields',saved.activeFields and saved.activeFields[1],13)
T.eq('pending retains watermark',saved.ageAppliedThroughDay,7)
T.eq('pending retains stream',saved.objects and saved.objects.yl_1 and saved.objects.yl_1.portions[1].sourceStreamId,'ys_3')
saveDisabledThroughManager(second,pending,marker2)
local repeated=readLedger(path).SoilFertilizer_MaterialDown
T.eq('repeated pending save retains row',repeated.objects and repeated.objects.yl_1 and repeated.objects.yl_1.portions[1].condition,0.37)
T.eq('pending retains generation',saved.saveGeneration,original.saveGeneration)
T.eq('pending marker expected',marker2[SoilMaterialDownBridge.MARKER_KEY..'#state'],'EXPECTED')
T.eq('pending marker selects StateLedger',marker2[SoilMaterialDownBridge.MARKER_KEY..'#backend'],MaterialDown.BACKEND.STATELEDGER)
T.eq('pending marker matches exact saved generation',tonumber(marker2[SoilMaterialDownBridge.MARKER_KEY..'#generation']),original.saveGeneration)
T.eq('disabled manager save keeps marker on replacement career XML',
 readLedger(path).SoilFertilizer_MaterialDown.saveGeneration,original.saveGeneration)
T.eq('disabled manager save carries the legacy Soil document',files['disposable/soilData.xml'] and files['disposable/soilData.xml'].legacy,'retained')
T.eq('pending does not adopt rows',pending.objects['yl_1'],nil)
local third,marker3=mission()
local cold=MaterialDown.new()
cold.rowValidator=YardLadder.validateRows
SoilMaterialDownBridge.beginLoad(cold)
SoilMaterialDownBridge.registerLedger(cold)
third:parseFile()
T.eq('cold finish modern',cold:finishLoad(),MaterialDown.LOAD.MODERN)
T.eq('cold row restored',cold.objects['yl_1'] and cold.objects['yl_1'].portions[1].condition,0.37)
T.eq('cold watermark restored',cold.ageAppliedThroughDay,7)
T.eq('cold field restored',cold.activeFields[13],true)
arm(cold)
if cold.objects['yl_1'] then cold.objects['yl_1'].portions[1].condition=0.25 end
save(third,cold,marker3)
local updated=readLedger(path).SoilFertilizer_MaterialDown
T.eq('initialized write updated',updated.objects and updated.objects['yl_1'] and updated.objects['yl_1'].portions[1].condition,0.25)
T.eq('initialized generation advances',updated.saveGeneration,original.saveGeneration+1)
-- A mismatched generation must never be promoted from the pending door.
local denied=MaterialDown.new()
denied:beginLoad({state='EXPECTED',schema=MaterialDown.ENVELOPE_SCHEMA,backend=MaterialDown.BACKEND.STATELEDGER,
 generation=original.saveGeneration+99},false)
denied:deserialize(original,MaterialDown.BACKEND.STATELEDGER)
local refused=denied:serialize()
T.eq('mismatched pending stays unavailable',refused.saveStatus,MaterialDown.SAVE_STATUS.UNAVAILABLE)
T.eq('mismatched load refuses',denied:finishLoad(),MaterialDown.LOAD.UNAVAILABLE)
local corrupt=MaterialDown.deepCopy(original)
corrupt.objects.yl_1.nativeBaleUniqueId=nil
local invalid=MaterialDown.new()
invalid:beginLoad({state='EXPECTED',schema=MaterialDown.ENVELOPE_SCHEMA,backend=MaterialDown.BACKEND.STATELEDGER,
 generation=original.saveGeneration},false)
invalid:deserialize(corrupt,MaterialDown.BACKEND.STATELEDGER)
T.eq('invalid row never promoted',invalid:serialize().saveStatus,MaterialDown.SAVE_STATUS.UNAVAILABLE)
invalid.rowValidator=YardLadder.validateRows
T.eq('invalid row cold decision',invalid:finishLoad(),MaterialDown.LOAD.UNAVAILABLE)
local wrongDoor=MaterialDown.new()
wrongDoor:beginLoad({state='EXPECTED',schema=MaterialDown.ENVELOPE_SCHEMA,backend=MaterialDown.BACKEND.OWN_FILE,
 generation=original.saveGeneration},false)
wrongDoor:deserialize(original,MaterialDown.BACKEND.STATELEDGER)
T.eq('wrong backend never promoted',wrongDoor:serialize().saveStatus,MaterialDown.SAVE_STATUS.UNAVAILABLE)
T.eq('wrong backend cold decision',wrongDoor:finishLoad(),MaterialDown.LOAD.UNAVAILABLE)
local selectedMarker={state='EXPECTED',schema=MaterialDown.ENVELOPE_SCHEMA,
 backend=MaterialDown.BACKEND.STATELEDGER,generation=original.saveGeneration}
local missingGeneration=MaterialDown.deepCopy(original)
missingGeneration.saveGeneration=nil
local missingGenerationLoad=MaterialDown.new()
missingGenerationLoad:beginLoad(selectedMarker,false)
missingGenerationLoad:deserialize(missingGeneration,MaterialDown.BACKEND.STATELEDGER)
T.eq('pending save refuses a payload with no generation',missingGenerationLoad:pendingSaveEnvelope(),nil)
local missingMeta=MaterialDown.deepCopy(original)
missingMeta.baleConditionMeta=nil
local missingMetaLoad=MaterialDown.new()
missingMetaLoad:beginLoad(selectedMarker,false)
missingMetaLoad:deserialize(missingMeta,MaterialDown.BACKEND.STATELEDGER)
T.eq('pending save refuses missing bale-condition metadata',missingMetaLoad:pendingSaveEnvelope(),nil)
local previousServer=g_server
local nonServerMarker={}
g_server=nil
local nonServerManager={soilSystem={isInitialized=false,materialDown=pending}}
setmetatable(nonServerManager,{__index=SoilFertilityManager})
g_currentMission.missionInfo.xmlFile=nonServerMarker
nonServerManager:saveSoilData(g_currentMission.missionInfo)
g_server=previousServer
T.eq('non-server manager save cannot publish a pending marker',
 nonServerMarker[SoilMaterialDownBridge.MARKER_KEY..'#state'],nil)
T.summary()
