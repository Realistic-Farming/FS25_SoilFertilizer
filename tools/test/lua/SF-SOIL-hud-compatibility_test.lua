--!load: src/utils/Logger.lua, src/config/Constants.lua, src/ui/SoilHUDStyleRenderer.lua, src/ui/SoilHUD.lua, src/ui/SoilPalette.lua
local fields={"schemaVersion","titleFontSize","bodyFontSize","secondaryFontSize","lineHeight","padding","gap","bgAlpha"}
local canonical=SoilHUDStyleRenderer.new():getStyleDefaults()
local function inspect(host,expected,name)
    g_currentMission={masterHUD={renderer=host}}
    g_masterHUD=nil
    SoilHUD.invalidateRendererBinding()
    local match=SoilHUD.resolveRendererBinding()
    T.eq(name.." choice",match.compatibleHost,expected)
    T.eq(name.." is host",match.renderer==host,expected)
    T.eq(name.." same renderer across panels and text",SoilHUD.getSharedTextRenderer()==SoilHUD.getBaseGameRenderer(),true)
    -- The Renderer returns a versioned copy. The facade may hand back the raw
    -- canonical STYLE table, whose separate STYLE_SCHEMA is not a display field.
    local effective=match.renderer:getStyleDefaults()
    T.eq(name.." renderer version",effective.schemaVersion,canonical.schemaVersion)
    for _,key in ipairs(fields) do
        if key~="schemaVersion" then
            T.eq(name.." visible "..key,SoilHUD.getStyleDefaults()[key],canonical[key])
            T.eq(name.." effective "..key,effective[key],canonical[key])
        end
    end
end
local function host()
    local h=SoilHUDStyleRenderer.new()
    local custom={}
    for _,key in ipairs(fields) do custom[key]=canonical[key] end
    h.getStyleDefaults=function()return custom end
    return h,custom
end
inspect(nil,false,"no master")
local good=host()
inspect(good,true,"master")
for _,fn in ipairs({"renderPanel","renderProgressBar","getStyleDefaults","renderTextAt"}) do
    local test=host()
    test[fn]=false
    inspect(test,false,"missing "..fn)
end
for _,field in ipairs(fields) do
    local test,custom=host()
    custom[field]=custom[field]+0.001
    inspect(test,false,"different "..field)
end
local broken=host()
broken.getStyleDefaults=function() error("absent style") end
inspect(broken,false,"unavailable master defaults")
