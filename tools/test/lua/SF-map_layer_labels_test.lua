-- SF-map_layer_labels_test.lua: the Map Overlay option in the settings panel names the layer
-- the map shows, for each of its 13 values (0 Off to 12 Organic status).
--
-- THE DEFECT. The setting activeMapLayer runs 0 to 12 (SettingsSchema.lua, min 0, max 12),
-- and the map names its layers with SoilMapOverlay.LAYER_KEYS[0..12]. The panel had its own
-- list of 12 keys, sf_layer_1 to sf_layer_12, with no "Yield" in it. The panel reads
-- opts[val - min + 1] or opts[1], so value 11 (Yield) showed "Organic Status" and value 12
-- (Organic status) found no label and showed "Off".
--
-- ENTRY POINT. The real SoilSettingsPanel:drawMultiControl on a real SoilSettingsPanel.new,
-- with the real SettingsSchema and SoilMapOverlay loaded. The i18n holds the shipped English
-- strings, read from translations/translation_en.xml. The render calls are sinks that keep
-- each string drawn.
--
-- Groups:
--   L  each value 0 to 12 shows the map's own layer name (the fix)
--   N  value 11 shows "Yield" and value 12 "Organic Status" (the player-visible defect)
--   W  the label is drawn with the label box width as its fit limit
--
-- Not covered: the look of the panel in game (a visual check).
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/utils/SoilUtils.lua, src/utils/SoilL10n.lua, src/ui/SoilMapOverlay.lua, src/ui/SoilSettingsPanel.lua
--!text: translations/translation_en.xml

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- The shipped English strings.
local EN = (SOURCE_TEXT and SOURCE_TEXT["translations/translation_en.xml"]) or ""
local savedI18n = g_i18n
local texts = {}
for k, v in EN:gmatch('<e k="([^"]+)" v="([^"]*)"') do texts[k] = v end
g_i18n = {
  hasText = function(_, key) return key ~= nil and texts[key] ~= nil end,
  getText = function(_, key)
    return texts[key] or string.format("Missing '%s' in l10n_en.xml", tostring(key))
  end,
}

-- Engine render calls: sinks that keep every string drawn, with its fit width.
RenderText = RenderText or { ALIGN_LEFT = 0, ALIGN_CENTER = 1, ALIGN_RIGHT = 2 }
local savedRender = { setTextColor = setTextColor, setTextBold = setTextBold,
                      setTextAlignment = setTextAlignment, renderText = renderText }
function setTextColor() end
function setTextBold() end
function setTextAlignment() end
function renderText() end

local function labelFor(value)
  local panel = SoilSettingsPanel.new({ enabled = true, activeMapLayer = value })
  panel.getValue = function(_, id) if id == "activeMapLayer" then return value end end
  local calls = {}
  local realDrawText = panel.drawText
  panel.drawText = function(self, x, y, size, text, col, align, bold, maxWidth)
    calls[#calls + 1] = { text = text, bold = bold, maxWidth = maxWidth }
    return realDrawText(self, x, y, size, text, col, align, bold, maxWidth)
  end
  local rects = {}
  panel.drawRect = function(_, x, y, w, h) rects[#rects + 1] = w end
  panel.mouseX, panel.mouseY = -1, -1
  panel:drawMultiControl(0.8, 0.5, "activeMapLayer", true)
  -- Draw order in drawMultiControl: "<", the label, ">". The label is the only one not bold.
  -- drawRect order: the left arrow, the label box, the right arrow.
  for _, c in ipairs(calls) do
    if c.bold == false then return c.text, c.maxWidth, rects[2] end
  end
  return nil
end

group("L", function()
  local keys = SoilMapOverlay.LAYER_KEYS
  T.ok("L0 [reached] the map defines 13 layer keys, 0 to 12", keys and keys[0] ~= nil and keys[12] ~= nil and keys[13] == nil)
  local def = SettingsSchema.byId and SettingsSchema.byId.activeMapLayer
  T.ok("L0b [reached] the setting runs 0 to 12", def ~= nil and def.min == 0 and def.max == 12)
  for v = 0, 12 do
    local want = texts[keys[v]]
    T.eq(string.format("L%d value %d shows the map's name for layer %d (%s)", v + 1, v, v, tostring(want)),
         labelFor(v), want)
  end
end)

group("N", function()
  T.eq("N1 value 11 shows Yield", labelFor(11), "Yield")
  T.eq("N2 value 12 shows Organic Status, not Off", labelFor(12), "Organic Status")
  local seen, dup = {}, nil
  for v = 0, 12 do
    local l = labelFor(v)
    if l ~= nil and seen[l] then dup = l end
    seen[l or ("nil" .. v)] = true
  end
  T.ok("N3 the 13 values show 13 different labels", dup == nil, "repeated: " .. tostring(dup))
end)

group("W", function()
  local _, w, box = labelFor(12)
  T.ok("W0 [reached] the label box rectangle is drawn", type(box) == "number" and box > 0, tostring(box))
  T.eq("W1 the label's fit width is the label box width", w, box)
end)

g_i18n = savedI18n
for k, v in pairs(savedRender) do _G[k] = v end
