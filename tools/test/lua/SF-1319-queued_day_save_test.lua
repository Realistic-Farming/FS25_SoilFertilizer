-- A career save must capture the same layers and scalar state as completing
-- the same days before saving. Model the engine, clock and XML handles only.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/DiseaseSystem.lua, src/target/TargetNutrientCore.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/PlannedCrop.lua, src/SoilFertilityManager.lua, src/network/SoilSaveFeedback.lua, src/grid/SoilFineGridSave.lua, src/integrations/SoilStateLedgerBridge.lua, src/maps/SoilValueMaps.lua, tools/test/lua/SF-A3-host_world.lua, tools/test/lua/SF-995-engine_model.lua

local saved, layerCursor, layerDay, writer, receipt
local write = saveBitVectorMapToFile
function saveBitVectorMapToFile(id, path)
    if layerCursor == nil then layerCursor, layerDay = writer._dailyBatchCursor, writer._dailyBatchDay end
    return write(id, path)
end
local dir = "archive"
function fileExists(path) return path:find("%.grle$") ~= nil end
function createXMLFile(_, path) assert(path == dir .. "/soilData.xml") return {} end
function saveXMLFile(t) saved = t return true end
function delete() end
function hasXMLProperty(t,k) return k == "soilData" or t[k] ~= nil or t[k.."#id"] ~= nil end
function getXMLNumOfElements(t,k)
    local n = 0
    while t[k.."("..n..")#id"] do n = n + 1 end
    return n
end
local env = g_currentMission.environment
g_currentMission.missionInfo = { savegameDirectory = dir, savegameIndex = 1 }
SoilNativeSave = { current = { mission = g_currentMission, mode = "OWN" } }
local function polygon(id)
    local x = -30 + (id - 1) * 15
    return {{x=x,z=-6},{x=x+12,z=-6},{x=x+12,z=6},{x=x,z=6}}
end
local function model(cold)
    HW.reset()
    local fields = {}
    for id=1,4 do fields[id]=HW.newField({lastHarvest=0,_polyVerts=polygon(id)}) end
    local s = HW.system(fields,{diseasePressure=false,pestPressure=false,cropRotation=false})
    s.lastUpdateDay, s.lastUpdateMonotonicDay, s.isInitialized = 10, 10, true
    env.currentSeason, env.daysPerPeriod = 2, 1
    s.valueMaps = SoilValueMaps.new()
    s.valueMaps:initialize(dir)
    assert(s:vmAvailable())
    if not cold then
        for id,f in pairs(fields) do
            for _,k in ipairs({"nitrogen","phosphorus","potassium","organicMatter"}) do
                s.valueMaps:paintPolygon(k, f._polyVerts, f[k])
            end
        end
        assert(PlannedCrop.setOne(s,4,"canola",1))
    end
    s.calls = {0,0,0,0}
    local step = s._processOneDailyField
    function s:_processOneDailyField(id, field)
        self.calls[id] = self.calls[id] + 1
        return step(self, id, field)
    end
    return s
end
local function day(s,d)
    env.currentDay, env.currentMonotonicDay = d,d
    s:onEnvironmentUpdate(env,16)
end
local function finish(s)
    for i=1,1000 do
        if not (s._dailyDeferred or s._pendingDailyUpdate) then return end
        s:update(16)
    end
    error("daily processing did not finish")
end
local function values(s)
    local a,b={},{}
    for id=1,4 do
        local f=s.fieldData[id]
        for _,k in ipairs({"nitrogen","phosphorus","potassium","organicMatter"}) do
            a[#a+1]=string.format("%.5f", f[k])
            b[#b+1]=ENGINE.pixel(s.valueMaps.layers[k].bvm,8+(id-1)*15,32)
        end
    end
    return table.concat(a,","),table.concat(b,",")
end
local function save(early, queued)
    ENGINE.disk, saved, layerCursor, receipt = {}, nil, nil, nil
    local s = model(false)
    writer = s
    local manager = setmetatable({soilSystem=s,soilLoadState="VALID"},{__index=SoilFertilityManager})
    function manager:saveSoilData(info)
        receipt = SoilFertilityManager.saveSoilData(self, info)
        return receipt
    end
    g_SoilFertilityManager = manager
    local publish = assert(SoilFineGridSave.beginLegacyLoad(g_currentMission, s))
    assert(publish("NEW"))
    local clock = 0
    getTimeSec = function() clock=clock+1 return clock end
    -- Two legal ten-day catch-ups make even the small fallow shifts visible on disk.
    day(s, 20)
    for _=1,100 do
        s:update(16)
        if s._dailyBatchCursor > 0 then break end
    end
    assert(s._dailyBatchCursor == 1 and s._pendingDailyUpdate)
    if queued then
        day(s, 30)
        assert(#s._dailyDeferred == 1 and s._dailyBatchCursor == 1)
    end
    if not early then finish(s) end
    SoilSaveFeedback.careerSaveCallback(g_currentMission.missionInfo)
    assert(receipt and receipt.ok and saved and saved["soilData#fieldCount"] == 4)
    local ledger = SoilStateLedgerBridge.buildState(manager).soil
    local result = {cursor=layerCursor, batch=layerDay, pending=s._pendingDailyUpdate,
        calls=table.concat(s.calls, ","), day=saved["soilData#lastUpdateDay"]}
    local today = queued and 30 or 20
    for _, source in ipairs({"xml","ledger"}) do
        local r = model(true)
        if source == "xml" then r:loadFromXMLFile(saved,"soilData") else r:applySoilStateTable(ledger) end
        for id=1,4 do r.fieldData[id]._polyVerts = polygon(id) end
        day(r, today)
        finish(r)
        local scalar, maps = values(r)
        result[source] = {scalar=scalar, maps=maps, plan=r:_plannedCropKey(4),
            mono=r.lastUpdateMonotonicDay, calls=table.concat(r.calls, ",")}
        day(r, today+1)
        finish(r)
        result[source].nextCalls = table.concat(r.calls, ",")
        result[source].nextScalar, result[source].nextMaps = values(r)
    end
    return result
end
for _, queued in ipairs({true, false}) do
    local label = queued and "queued day " or "partial day "
    local normal, early = save(false,queued), save(true,queued)
    local today = queued and 30 or 20
    assert(normal.calls == (queued and "20,20,20,20" or "10,10,10,10"))
    assert(normal.xml.maps == normal.ledger.maps and normal.xml.scalar == normal.ledger.scalar)
    T.eq(label.."cursor at first layer", early.cursor, 4)
    T.eq(label.."batch at first layer", early.batch, today)
    T.eq(label.."no pending tail", early.pending, false)
    T.eq(label.."daily applications by field", early.calls, normal.calls)
    T.eq(label.."scalar day", early.day, today)
    for _, source in ipairs({"xml","ledger"}) do
        local a, b, tag = early[source], normal[source], label..source.." "
        T.eq(tag.."monotonic day", a.mono, today)
        T.eq(tag.."plan", a.plan, "canola")
        T.eq(tag.."no replay", a.calls, "0,0,0,0")
        T.eq(tag.."cold scalar", a.scalar, b.scalar)
        T.eq(tag.."cold layers", a.maps, b.maps)
        T.eq(tag.."next day once", a.nextCalls, "1,1,1,1")
        T.eq(tag.."next scalar", a.nextScalar, b.nextScalar)
        T.eq(tag.."next layers", a.nextMaps, b.nextMaps)
    end
end
