-- SF-version_dialog_action_name_test.lua: the version dialog's Explore column names the
-- Read the Dirt action and prints no key chord.
--
-- THE DEFECT. The Explore column of xml/gui/SoilVersionDialog.xml said "Kneel and press
-- Shift+G to read a spot". The default binding of SF_HANDFUL is Right Shift+Comma
-- (modDesc.xml, actionBinding SF_HANDFUL, KEY_rshift KEY_comma), and the player can rebind it.
-- The rule in modDesc.xml next to the bindings is "Help names the action rather than baking
-- a chord". This text is static XML: no Lua sets or rewrites it (SoilLiveHint.rewrite runs
-- only on the changelog lines), so the wrong chord reached every player.
--
-- ENTRY POINT. The dialog text is engine-loaded XML with no Lua path, so this bar reads the
-- shipped files as text: the dialog XML, modDesc.xml and the English translation.
--
-- Groups:
--   B  the bug: the chord in the old text is not the default binding (proves why it was wrong)
--   X  no text in the Explore column carries a "<Modifier>+<key>" chord
--   A  the Read the Dirt line names the action by its Controls name
--
-- Not covered: the look of the dialog in game (a visual check).
--
--!text: xml/gui/SoilVersionDialog.xml, modDesc.xml, translations/translation_en.xml

local function textOf(path) return ((SOURCE_TEXT and SOURCE_TEXT[path]) or ""):gsub("\r\n", "\n") end

local XML = textOf("xml/gui/SoilVersionDialog.xml")
local MOD = textOf("modDesc.xml")
local EN = textOf("translations/translation_en.xml")

-- The Explore column: from its comment marker to the footer marker.
local exStart = XML:find("RIGHT COLUMN: EXPLORE", 1, true)
local exEnd = XML:find("FOOTER BAND", 1, true)
local explore = (exStart and exEnd and exEnd > exStart) and XML:sub(exStart, exEnd) or ""

local texts = {}
for t in explore:gmatch('text="([^"]*)"') do texts[#texts + 1] = t end

-- B: the default binding of SF_HANDFUL from modDesc.xml.
local handfulBinding = MOD:match('<actionBinding action="SF_HANDFUL">%s*<binding device="KB_MOUSE_DEFAULT" input="([^"]*)"')
T.ok("B0 [reached] modDesc.xml gives SF_HANDFUL a keyboard default", handfulBinding ~= nil)
T.ok("B1 the default is not a G key (so 'Shift+G' was never right)",
     handfulBinding ~= nil and not handfulBinding:find("KEY_g", 1, true), tostring(handfulBinding))

-- X: no chord in the Explore column.
T.ok("X0 [reached] the Explore column has its 11 text lines", #texts == 11, tostring(#texts))
-- A chord is printed with a "+" in every language ("Shift+G", "RShift+,", "Umschalt + G").
-- No Explore text needs a "+" for anything else, so any "+" is a chord.
local chords = {}
for _, t in ipairs(texts) do
  if t:find("+", 1, true) then chords[#chords + 1] = t end
end
T.ok("X1 no Explore text prints a key chord (no '+')", #chords == 0, table.concat(chords, " | "))
T.ok("X2 no Explore text says Shift+G", not explore:find("Shift+G", 1, true))

-- A: the Read the Dirt line names the action.
local actionName = EN:match('<e k="input_SF_HANDFUL" v="([^"(]*)')
actionName = actionName and actionName:gsub("%s+$", "") or nil
T.ok("A0 [reached] the English action name of SF_HANDFUL is read", actionName ~= nil and actionName ~= "")
local descAfterLabel = explore:match('text="Read the Dirt"[^\n]*\n%s*<Text profile="sfVer_exDesc"%s+text="([^"]*)"')
T.ok("A1 [reached] the Read the Dirt label has a description line", descAfterLabel ~= nil)
T.ok("A2 the description names the action (" .. tostring(actionName) .. ")",
     descAfterLabel ~= nil and actionName ~= nil and descAfterLabel:find(actionName, 1, true) ~= nil,
     tostring(descAfterLabel))
