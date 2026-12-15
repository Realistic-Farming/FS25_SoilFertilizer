--!load: src/utils/Logger.lua, src/MaterialDown.lua, src/YardLadder.lua, src/integrations/MaterialDownCodec.lua, src/integrations/SoilMaterialDownBridge.lua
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
local function mission()
 local owner=newLedger()
 local marker={}
 g_currentMission={missionInfo={savegameDirectory='disposable',isValid=true,xmlFile=marker},stateLedger=owner,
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
save(second,pending,marker2)
local saved=readLedger(path).SoilFertilizer_MaterialDown
T.eq('pending retains complete status',saved.saveStatus,MaterialDown.SAVE_STATUS.COMPLETE)
T.eq('pending retains row',saved.objects and saved.objects['yl_1'] and saved.objects['yl_1'].portions[1].condition,0.37)
T.eq('pending retains metadata',saved.baleConditionMeta and saved.baleConditionMeta.nextTokenSerial,4)
T.eq('pending retains active fields',saved.activeFields and saved.activeFields[1],13)
T.eq('pending retains watermark',saved.ageAppliedThroughDay,7)
T.eq('pending retains stream',saved.objects and saved.objects.yl_1 and saved.objects.yl_1.portions[1].sourceStreamId,'ys_3')
save(second,pending,marker2)
local repeated=readLedger(path).SoilFertilizer_MaterialDown
T.eq('repeated pending save retains row',repeated.objects and repeated.objects.yl_1 and repeated.objects.yl_1.portions[1].condition,0.37)
T.eq('pending retains generation',saved.saveGeneration,original.saveGeneration)
T.eq('pending marker expected',marker2[SoilMaterialDownBridge.MARKER_KEY..'#state'],'EXPECTED')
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
T.summary()
