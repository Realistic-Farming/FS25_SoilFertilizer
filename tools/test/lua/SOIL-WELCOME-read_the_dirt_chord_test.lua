-- SOIL-WELCOME: the welcome popup's Read the Dirt line must name the key the player really has.
--
-- Tina (641FABCB, Ally slot 20) read "Kneel and press Shift+G to read a spot" in the welcome popup
-- while the working action is crouch plus Right Shift+Comma. SF_HANDFUL ships bound to
-- Right Shift+Comma in modDesc.xml; Shift+G was a factory key that no longer exists. The line was
-- static text in SoilVersionDialog.xml, so it never followed a rebind either.
--
-- THE ENTRY POINT is the real SoilVersionDialog:onOpen, run from the real file with a fake
-- self that records what setText was given, over the REAL SoilLiveHint block cut verbatim out of
-- src/main.lua. The live-binding source is stubbed to answer from modDesc (the default), from a
-- rebind, with "unassigned", and with the action missing from the session.
--
-- Groups:
--   A  reached: the real dialog loaded, the real SoilLiveHint loaded, modDesc default parsed
--   B  the shipped default: onOpen puts the Right Shift+Comma chord on the line, never Shift+G
--   C  a rebind and an unbound action: the line follows, and never invents a key
--   D  no live-binding helper at all, or the action absent from the session: key-free words
--   E  the XML: the id the Lua looks up exists once, and its static text names no key
--   F  every line the player can see fits the 370px column
--
--!text: modDesc.xml, src/main.lua, src/ui/SoilVersionDialog.lua, xml/gui/SoilVersionDialog.xml

local MODDESC = SOURCE_TEXT["modDesc.xml"]
local MAIN    = SOURCE_TEXT["src/main.lua"]
local DLG     = SOURCE_TEXT["src/ui/SoilVersionDialog.lua"]
local XML     = SOURCE_TEXT["xml/gui/SoilVersionDialog.xml"]

-- XML attributes have no required order. Find the actual Text element first,
-- then read its attributes independently of their position.
local readDirtTag
for tag in XML:gmatch("<Text%s[^>]*>") do
    if tag:match('%s+id="([^"]*)"') == "sfVer_exReadDirt" then
        readDirtTag = tag
        break
    end
end
local staticText = readDirtTag and readDirtTag:match('%s+text="([^"]*)"') or nil

local KEYNAME = { rshift = "Right Shift", rctrl = "Right Ctrl", lshift = "Left Shift",
                  lctrl = "Left Ctrl", lalt = "Left Alt", ralt = "Right Alt" }
local function chordOf(inputAttr)
    local parts = {}
    for tok in inputAttr:gmatch("KEY_(%w+)") do
        parts[#parts + 1] = KEYNAME[tok] or (#tok == 1 and tok:upper())
            or (tok:sub(1, 1):upper() .. tok:sub(2))
    end
    return table.concat(parts, "+")
end
local DEFAULT_HANDFUL
do
    local body = MODDESC:match('<actionBinding%s+action="SF_HANDFUL">(.-)</actionBinding>')
    local input = body and body:match('input="([^"]+)"')
    DEFAULT_HANDFUL = input and chordOf(input) or nil
end

-- ── the real SoilLiveHint, cut verbatim from main.lua ─────────────────────────
local from = MAIN:find("SoilLiveHint = SoilLiveHint or {}", 1, true)
local fnAt = from and MAIN:find("function SoilLiveHint.rewrite(", from, true)
local to   = fnAt and MAIN:find("\nend%s", fnAt)

local CHORDS = {}
RfLiveBinding = { UNASSIGNED = "unassigned", getChord = function(action) return CHORDS[action] end }
g_inputDisplayManager = nil
InputAction = nil
SoilLiveHint = nil
local hintChunk = from and fnAt and to and load(MAIN:sub(from, to + 3), "SoilLiveHint-slice")
if hintChunk then hintChunk() end
local HINT = SoilLiveHint

-- ── the real dialog file, with the three engine names its top level touches ───
Class = function(_, _) return {} end
ScreenElement = {}
g_currentModDirectory = "mods/FS25_SoilFertilizer/"
SoilVersionDialog = nil
local dlgChunk = load(DLG, "SoilVersionDialog.lua")
if dlgChunk then dlgChunk() end
local DIALOG = SoilVersionDialog
if DIALOG then DIALOG.superClass = function()
    return { onOpen = function() end, onGuiSetupFinished = function() end }
end end

T.ok("SOIL-WELCOME A0 [reached: SoilLiveHint located, compiled and loaded]",
    from ~= nil and fnAt ~= nil and to ~= nil and hintChunk ~= nil and HINT ~= nil and HINT.chordKind ~= nil)
T.ok("SOIL-WELCOME A1 [reached: the real dialog file compiled and exposes onOpen and the line builder]",
    DIALOG ~= nil and type(DIALOG.onOpen) == "function" and type(DIALOG.readTheDirtLine) == "function")
T.eq("SOIL-WELCOME A2 [reached: modDesc ships SF_HANDFUL on Right Shift+Comma]", DEFAULT_HANDFUL, "Right Shift+Comma")
T.ok("SOIL-WELCOME A3 [reached: SF_HANDFUL is an action the live hint knows]",
    HINT ~= nil and HINT.ACTION_KEYS ~= nil and HINT.ACTION_KEYS.SF_HANDFUL ~= nil)

-- Run the REAL onOpen and return what the line element was given.
local function shown()
    local given, calls = staticText, 0
    local el = { setText = function(_, text) given = text; calls = calls + 1 end }
    local self = {
        getDescendantById = function(_, id)
            if id == "sfVer_exReadDirt" and readDirtTag ~= nil then return el end
        end,
        _buildChangelogLines = function() end
    }
    DIALOG.onGuiSetupFinished(self)
    DIALOG.onOpen(self)
    return given, calls
end

if DIALOG and HINT then
    -- ── GROUP B: the shipped default ─────────────────────────────────────────
    for k in pairs(CHORDS) do CHORDS[k] = nil end
    CHORDS.SF_HANDFUL = DEFAULT_HANDFUL
    InputAction = { SF_HANDFUL = 1 }
    local line, calls = shown()
    T.eq("SOIL-WELCOME B1: onOpen sets the Read the Dirt line once", calls, 1)
    T.eq("SOIL-WELCOME B2: the line quotes the shipped chord", line,
        "Kneel and press Right Shift+Comma to read a spot")
    T.eq("SOIL-WELCOME B3: and no longer names Shift+G", tostring(line):find("Shift+G", 1, true), nil)

    -- ── GROUP C: a rebind, and an unbound action ─────────────────────────────
    CHORDS.SF_HANDFUL = "Left Alt+B"
    T.eq("SOIL-WELCOME C1: a rebound key is what the line shows", (shown()),
        "Kneel and press Left Alt+B to read a spot")
    T.eq("SOIL-WELCOME C2: and the shipped default is gone from it",
        (shown()):find(DEFAULT_HANDFUL, 1, true), nil)
    CHORDS.SF_HANDFUL = "unassigned"
    local unb = shown()
    T.eq("SOIL-WELCOME C3: an unbound action says to assign it, not a key",
        unb, "Kneel and use the Read the Dirt key (assign it in Controls)")
    T.ok("SOIL-WELCOME C4: and the unbound line carries no chord at all", unb:find("+", 1, true) == nil)

    -- ── GROUP D: nothing to quote ────────────────────────────────────────────
    InputAction = {}
    CHORDS.SF_HANDFUL = nil
    local absent = shown()
    T.eq("SOIL-WELCOME D1: action absent from the session falls back to key-free words",
        absent, "Kneel and use the Read the Dirt key to read a spot")
    local saved = SoilLiveHint
    SoilLiveHint = nil
    local nohint = shown()
    SoilLiveHint = saved
    T.eq("SOIL-WELCOME D2: no SoilLiveHint at all falls back to the same key-free words",
        nohint, "Kneel and use the Read the Dirt key to read a spot")
    T.ok("SOIL-WELCOME D3: neither fallback names a key", absent:find("+", 1, true) == nil
        and nohint:find("+", 1, true) == nil)
    local liveBinding = RfLiveBinding
    RfLiveBinding = nil
    T.eq("SOIL-WELCOME D4: a missing binding provider and action use the key-free fallback",
        (shown()), "Kneel and use the Read the Dirt key to read a spot")
    RfLiveBinding = liveBinding

    -- ── GROUP F: width ───────────────────────────────────────────────────────
    -- 370px column, 13px text: about 56 characters. A long rebind chord is the worst case.
    CHORDS.SF_HANDFUL = DEFAULT_HANDFUL
    InputAction = { SF_HANDFUL = 1 }
    local worst = 0
    for _, chord in ipairs({ DEFAULT_HANDFUL, "Left Alt+B", "Right Ctrl+Right Shift+Insert" }) do
        CHORDS.SF_HANDFUL = chord
        local l = shown()
        if #l > worst then worst = #l end
    end
    T.ok("SOIL-WELCOME F1: the longest line (" .. tostring(worst) .. " chars) fits the column", worst <= 60)
    T.ok("SOIL-WELCOME F2: the unbound and absent lines fit too", #unb <= 60 and #absent <= 60)
end

-- ── GROUP E: the XML ───────────────────────────────────────────────────────────
local _, idN = XML:gsub('id="sfVer_exReadDirt"', "")
T.eq("SOIL-WELCOME E1: the Read the Dirt text carries the id exactly once", idN, 1)
T.ok("SOIL-WELCOME E2: and the dialog looks that id up",
    DLG:find('getDescendantById("sfVer_exReadDirt")', 1, true) ~= nil)
T.ok("SOIL-WELCOME E2b: the dialog loads the XML being inspected",
    DLG:find('modDirectory .. "xml/gui/SoilVersionDialog.xml"', 1, true) ~= nil)
T.eq("SOIL-WELCOME E3: the static fallback text is the key-free sentence", staticText,
    "Kneel and use the Read the Dirt key to read a spot")
T.ok("SOIL-WELCOME E4: the XML names no factory key anywhere", XML:find("Shift+G", 1, true) == nil)
T.ok("SOIL-WELCOME E5: and the popup names no chord in any static Explore line",
    XML:match('text="Kneel[^"]*%+') == nil)
