-- OBS-06: Field Info's Needs is a list of labels, not a formatted metric row.
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/ui/SoilHUD.lua
--!text: translations/translation_en.xml
local en = {}
for k,v in (SOURCE_TEXT["translations/translation_en.xml"] or ""):gmatch('<e%s+k="([^"]+)"%s+v="([^"]*)"') do en[k]=v end
g_i18n = { hasText=function(_,k) return en[k] ~= nil end, getText=function(_,k) return en[k] or k end }
local info = { fieldId=2, nitrogen={status="Good"}, phosphorus={status="Good"}, potassium={status="Good"},
    pH=6.5, organicMatter=4, compaction=15 }
local hud = setmetatable({}, {__index=SoilHUD})
local function needs()
    for _,row in ipairs(hud:buildFieldInfoLines(info)) do
        if row.label == en.sf_fieldinfo_needs then return row.value end
    end
end
T.eq("OBS06 Field 2 at 15% shows the localized compaction label", needs(), en.sf_map_layer_compaction)
info.compaction=10
T.eq("OBS06 threshold does not add compaction", needs(), en.sf_report_rec_optimal)
T.eq("OBS06 numeric HUD metric retains its format", string.format(en.sf_hud_compaction,15), "Compaction: 15%")
