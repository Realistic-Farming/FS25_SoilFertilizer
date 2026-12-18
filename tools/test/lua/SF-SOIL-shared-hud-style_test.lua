--!load: src/utils/Logger.lua, src/config/Constants.lua, src/ui/SoilHUDStyleRenderer.lua, src/ui/SoilHUD.lua, src/ui/SoilPalette.lua
--!text: src/main.lua, src/ui/SoilHUD.lua, src/ui/SoilSmartSensorPanel.lua, src/ui/SoilVariableRatePanel.lua, src/ui/SoilSprayerInfoPanel.lua, src/ui/SoilHarvesterPanel.lua

local style = SoilHUDStyleRenderer.new():getStyleDefaults()
T.eq("standalone HUD renderer uses shared schema", style.schemaVersion, 1)
T.eq("standalone title font matches shared style", style.titleFontSize, 14)
T.eq("standalone body font matches shared style", style.bodyFontSize, 12)
T.eq("standalone secondary font matches shared style", style.secondaryFontSize, 10)
T.eq("standalone line height matches shared style", style.lineHeight, 1.45)
T.eq("standalone padding matches shared style", style.padding, 0.005)
T.eq("standalone gap matches shared style", style.gap, 0.006)
T.eq("standalone panel opacity default matches shared style", style.bgAlpha, 0.6)

local overlays, draws = {}, {}
g_overlayManager = {
    createOverlay = function(_, name)
        overlays[#overlays + 1] = name
        local overlay = { name = name }
        function overlay:setColor(r, g, b, a) self.color = { r, g, b, a } end
        function overlay:setDimension(w, h) self.dimension = { w, h } end
        function overlay:setPosition(x, y) self.position = { x, y } end
        function overlay:render() draws[#draws + 1] = self.name end
        function overlay:delete() end
        return overlay
    end,
}
local renderer = SoilHUDStyleRenderer.new()
T.eq("shared chrome accepts panel opacity", renderer:renderPanel(0.1, 0.2, 0.3, 0.4, 0.58), true)
T.eq("shared chrome uses MasterHUD top slice", overlays[1], "gui.hudExtension_top")
T.eq("shared chrome uses MasterHUD middle slice", overlays[2], "gui.hudExtension_middle")
T.eq("shared chrome uses MasterHUD bottom slice", overlays[3], "gui.hudExtension_bottom")
T.eq("shared chrome renders the three slices", #draws, 3)

local textCalls = {}
RenderText = RenderText or { ALIGN_LEFT = 0, ALIGN_CENTER = 1, ALIGN_RIGHT = 2 }
setTextBold = function(v) textCalls[#textCalls + 1] = { "bold", v } end
setTextColor = function(r, g, b, a) textCalls[#textCalls + 1] = { "color", r, g, b, a } end
setTextAlignment = function(v) textCalls[#textCalls + 1] = { "align", v } end
renderText = function(x, y, size, text) textCalls[#textCalls + 1] = { "text", x, y, size, text } end
T.eq("shared text primitive renders", renderer:renderTextAt(0.2, 0.3, 0.014, "Soil", {0.2,0.8,0.3,1}, RenderText.ALIGN_RIGHT, true), true)
T.eq("shared text preserves position", textCalls[4][2], 0.2)
T.eq("shared text preserves semantic color", textCalls[2][2], 0.2)
T.eq("shared text preserves alignment", textCalls[3][2], RenderText.ALIGN_RIGHT)

-- Soil adopts the compatible host renderer and uses its packaged renderer when
-- the host is absent or exposes an older, unversioned API.
local compatible = SoilHUDStyleRenderer.new()
local sharedStyleCalls = 0
local getSharedStyle = compatible.getStyleDefaults
compatible.getStyleDefaults = function(self)
    sharedStyleCalls = sharedStyleCalls + 1
    return getSharedStyle(self)
end
g_masterHUD = { renderer = compatible }
g_currentMission = {}
T.eq("compatible installed MasterHUD renderer is shared", SoilHUD.getBaseGameRenderer(), compatible)
T.eq("text and bar use the identical compatible renderer", SoilHUD.getSharedTextRenderer(), compatible)
T.eq("compatible style defaults are cached for the binding", SoilHUD.getStyleDefaults().schemaVersion, 1)
T.eq("repeated per-run style reads do not re-probe the host", sharedStyleCalls, 1)
T.near("normal-scale body text uses shared font default", SoilHUD.getTextSize("body"), 0.012, 1e-12)
T.near("alternate UI scale multiplies shared body default", SoilHUD.getTextSize("body", 1.25), 0.015, 1e-12)
T.near("default Soil opacity is sourced from shared panel style", SoilHUD.getPanelOpacity({}), style.bgAlpha, 1e-12)
T.near("explicit clear opacity remains a user override", SoilHUD.getPanelOpacity({ hudTransparency = 1 }), 0.42, 1e-12)
local hostedAlpha = SoilHUD.getPanelOpacity({})
local legacy = {
    renderPanel = function() return true end,
    renderProgressBar = function() return true end,
    renderTextAt = function() return true end,
    getStyleDefaults = function() return { schemaVersion = 0 } end,
}
g_masterHUD = { renderer = legacy }
local localRenderer = SoilHUD.getBaseGameRenderer()
T.ok("older MasterHUD uses bundled renderer for panel and bar too", localRenderer ~= legacy
    and type(localRenderer.renderPanel) == "function" and type(localRenderer.renderProgressBar) == "function")
local textRenderer = SoilHUD.getSharedTextRenderer()
T.eq("older MasterHUD uses the same bundled renderer for text", textRenderer, localRenderer)
T.eq("bundled style copy remains schema one", textRenderer:getStyleDefaults().schemaVersion, 1)
g_masterHUD = nil
localRenderer = SoilHUD.getBaseGameRenderer()
T.eq("no MasterHUD uses the same packaged renderer", localRenderer, SoilHUD._standaloneStyleRenderer)
T.eq("absent-host text selection remains renderer-identical", SoilHUD.getSharedTextRenderer(), localRenderer)
T.eq("hosted and packaged panel defaults match", hostedAlpha, SoilHUD.getPanelOpacity({}))
T.eq("ordinary Soil row spacing comes from shared body line-height",
    SoilHUD.LINE_H, style.bodyFontSize * style.lineHeight / 1000)

local source = SOURCE_TEXT["src/main.lua"]:gsub("\r\n", "\n")
local styleAt = source:find('source(modDirectory .. "src/ui/SoilHUDStyleRenderer.lua")', 1, true)
local hudAt = source:find('source(modDirectory .. "src/ui/SoilHUD.lua")', 1, true)
T.ok("main loads shared renderer before Soil HUD", styleAt ~= nil and hudAt ~= nil and styleAt < hudAt)
for _, path in ipairs({
    "src/ui/SoilHUD.lua", "src/ui/SoilSmartSensorPanel.lua", "src/ui/SoilVariableRatePanel.lua",
    "src/ui/SoilSprayerInfoPanel.lua", "src/ui/SoilHarvesterPanel.lua",
}) do
    local text = SOURCE_TEXT[path]:gsub("\r\n", "\n")
    local _, rawDraws = text:gsub("renderText%s*%(", "")
    T.eq(path .. " retains only its safe raw-engine fallback", rawDraws, 1)
end

T.summary()
