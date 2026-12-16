--!load: src/utils/Logger.lua, src/config/Constants.lua, src/ui/SoilHUD.lua, src/ui/SoilVariableRatePanel.lua, src/ui/SoilSmartSensorPanel.lua, src/ui/SoilSprayerInfoPanel.lua
-- Exercise the actual panel geometry. Stock bounds model the 16:9 help and
-- right-hand instrument lanes at 100% and 125%; native placement needs a visual check.
RenderText = { ALIGN_LEFT=0, ALIGN_CENTER=1, ALIGN_RIGHT=2 }
setTextBold=function() end; setTextAlignment=function() end; setTextColor=function() end
setOverlayColor=function() end; renderOverlay=function() end
renderText=function() end
g_i18n={getText=function(_,k) return k end}
g_currentMission={isRunning=true}
g_inputDisplayManager={getEventHelpElements=function() error('layout must not estimate help rows') end}
local settings={hudPosition=1, independentPanels=false, enabled=true}
local hud=setmetatable({settings=settings, freePos={}, editMode=true, widthMult=.967188}, {__index=SoilHUD})
hud.getCurrentSprayer=function() return nil end
local vr=setmetatable({settings=settings, drawRect=function() end}, {__index=SoilVariableRatePanel})
local sensor=setmetatable({settings=settings, drawRect=function() end}, {__index=SoilSmartSensorPanel})
local sfm={soilHUD=hud, settings=settings, variableRatePanel=vr, sensorManager={}}
g_SoilFertilityManager=sfm
local tool=SoilSprayerInfoPanel.new({}, settings)
tool.initialized=true; tool.editMode=true
tool._f1Cache={x=.015625,y=.98,lineBgW=.24,lineBgH=.04,comboBgH=.05}

for _, scale in ipairs({1.085710, 1.085710*1.25}) do
    hud.scale=scale
    hud:updatePosition()
    hud:drawSprayerRatePanel(); vr:drawPanel(nil,sfm); sensor:drawPanel(nil,sfm); tool:draw()
    local tag=tostring(scale)..' '
    T.ok(tag..'default stack stays left of stock right instrument lane',
        sensor.lastDrawRect.x+sensor.lastDrawRect.w <= .80)
    T.ok(tag..'rate and sensor share the inward lane',
        hud.appRateDrawRect.x==sensor.lastDrawRect.x and vr.lastDrawRect.x==sensor.lastDrawRect.x)
    T.ok(tag..'separate readout clears stock help lane',tool._lastPanelX >= .24)
    T.ok(tag..'separate readout ends before the stack',tool._lastPanelX+tool._lastPanelW < sensor.lastDrawRect.x)
    T.ok(tag..'separate readout uses stable default bottom',tool._lastPanelY==SoilSprayerInfoPanel.DEFAULT_Y)
end

settings.hudPosition=6; hud.panelX=.11; hud.panelY=.42; hud:updatePosition()
T.eq('custom main x preserved',hud.panelX,.11); T.eq('custom main y preserved',hud.panelY,.42)
settings.independentPanels=true; hud.freePos={varRate={x=.21,y=.32},smartSensor={x=.31,y=.22}}
vr:drawPanel(nil,sfm); sensor:drawPanel(nil,sfm)
T.eq('custom variable position preserved',vr.lastDrawRect.x,.21)
T.eq('custom sensor position preserved',sensor.lastDrawRect.y,.22)
tool.panelX=.12; tool.panelY=.34; tool:draw()
T.eq('custom tool position preserved',tool._lastPanelX,.12)
T.eq('custom tool bottom preserved',tool._lastPanelY,.34)
