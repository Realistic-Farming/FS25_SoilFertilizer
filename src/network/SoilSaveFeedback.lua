-- Session-only warning for the protected Soil save refusal. The ordinary
-- career save remains owned by the engine; this notice makes no claim about it.
SoilSaveFeedback={}
local F=SoilSaveFeedback
local KEY='soilCoverageSaveWarning'
local FALLBACK='Soil progress was not saved. Check your Soil data and keep the game log for support.'
local function eligible(mission)
    if type(SoilUtils)=='table' and type(SoilUtils.isPlayerAdmin)=='function' then
        local ok,admin=pcall(SoilUtils.isPlayerAdmin)
        if ok and admin==true then return true end
    end
    local id=mission.playerUserId
    local farms=g_farmManager
    if id==nil or type(farms)~='table' or type(farms.getFarmByUserId)~='function' then return false end
    local ok,farm=pcall(farms.getFarmByUserId,farms,id)
    if not ok or type(farm)~='table' or type(farm.userIdToPlayer)~='table' then return false end
    local roster=farm.userIdToPlayer
    local member=rawget(roster,id)
    return type(member)=='table' and rawget(member,'isFarmManager')==true
        and g_currentMission==mission and g_farmManager==farms and farm.userIdToPlayer==roster
        and rawget(roster,id)==member and mission.playerUserId==id
end
local function display(manager,client,link)
    local mission=g_currentMission
    if type(mission)~='table' or g_SoilFertilityManager~=manager or manager.mission~=mission
        or manager._soilLoadClosed or manager.disableGUI or mission.isMissionStarted~=true then return end
    local hud=mission.hud
    local show=type(hud)=='table' and hud.showBlinkingWarning
    if type(show)~='function' or not eligible(mission) then return end
    local text=SoilL10n and SoilL10n.tr('sf_coverage_save_protected',FALLBACK) or FALLBACK
    if g_currentMission~=mission or g_SoilFertilityManager~=manager or manager.mission~=mission
        or manager._soilLoadClosed or mission.hud~=hud or hud.showBlinkingWarning~=show
        or (client~=nil and (g_client~=client or rawget(client,'serverConnection')~=link or g_server~=nil)) then return end
    show(hud,text,8000)
end
function F.report(manager,receipt)
    local mission,server=g_currentMission,g_server
    if type(receipt)~='table' or receipt.ok~=false
        or (receipt.reason~='COVERAGE_ORIGINAL_UNPROTECTED' and receipt.reason~='TREATMENT_ORIGINAL_UNPROTECTED' and receipt.reason~='TREATMENT_IN_PROGRESS' and receipt.reason~='CHEMICAL_CAP_UNVERIFIED')
        or type(manager)~='table' or manager~=g_SoilFertilityManager or server==nil
        or manager.mission~=mission or manager._soilLoadClosed then return end
    local bridge=SoilMaterialDownBridge
    local invocation=type(bridge)=='table' and bridge._invocationInstalled and bridge._saveInvocation
    if type(invocation)=='number' and invocation>0 then
        if manager._coverageWarnInvocation==invocation then return end
        manager._coverageWarnInvocation=invocation
    end
    manager._coverageWarnSequence=(manager._coverageWarnSequence or 0)+1
    local sequence=manager._coverageWarnSequence
    pcall(display,manager)
    if g_server==server and g_currentMission==mission and g_SoilFertilityManager==manager
        and mission.missionDynamicInfo and mission.missionDynamicInfo.isMultiplayer
        and type(server.broadcastEvent)=='function' and SoilSettingSyncEvent then
        server:broadcastEvent(SoilSettingSyncEvent.new(KEY,sequence))
    end
end
function F.receive(manager,connection,sequence)
    if g_server~=nil or type(sequence)~='number' or sequence<1 or sequence%1~=0
        or type(manager)~='table' or type(manager.getFieldSetupServerLink)~='function' then return end
    local ok,link,client=pcall(manager.getFieldSetupServerLink,manager)
    if not ok then return end
    if link==nil or link~=connection or type(client)~='table' or rawget(client,'serverConnection')~=link then return end
    local state=manager._coverageRemoteWarning
    if type(state)=='table' and state.client==client and state.link==link and sequence<=state.sequence then return end
    manager._coverageRemoteWarning={client=client,link=link,sequence=sequence}
    pcall(display,manager,client,link)
end

-- Installed as the career XML append. Soil failure must not skip the
-- independently owned settings, crop tuning or HUD layout saves.
function F.careerSaveCallback(missionInfo)
    local mission=g_currentMission
    if mission and mission.missionDynamicInfo and mission.missionDynamicInfo.isMultiplayer and g_server==nil then return end
    local manager=g_SoilFertilityManager
    if not manager then SoilLogger.warning('g_SoilFertilityManager is NIL - soil data NOT saved!');return end
    local ok,receipt=pcall(manager.saveSoilData,manager,missionInfo)
    if not ok then SoilLogger.error('Soil career save raised; persistence unverified: %s',tostring(receipt)) end
    if ok then pcall(F.report,manager,receipt) end
    if manager.settings then manager.settings:save() end
    if manager.cropTuning then manager.cropTuning:save() end
    if manager.soilHUD then manager.soilHUD:saveLayout() end
end
