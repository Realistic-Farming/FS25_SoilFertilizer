-- PARTC-5 (guide shoot R5 + Game Help): the key text must match the keys the mod ships.
--
-- Archie's shoot caught three kinds of false key text:
--   * the Field Guide says "Most keys ship unbound" / "(ships unbound)", but HUD toggle, map
--     layer, HUD drag, variable rate, scout and treatment all have a default chord in modDesc;
--   * Game Help says "Open the HUD (J key)" / "Press J" and "Open the Soil Report (K key)" /
--     "Press K"; J and K are not bound to anything, the HUD is Right Ctrl+Z, and the report is
--     the ESC menu's Soil & Fertilizer page (there is no report hotkey);
--   * the guide rows that do quote a chord run through SoilLiveHint.rewrite at draw, which only
--     rewrites an action that is in SoilLiveHint.ACTION_KEYS. SF_TOGGLE_HUD was not, so once its
--     row quoted Right Ctrl+Z a player who rebound it would still read the old key.
--
-- READ FROM THE REAL SOURCES. The default chords are parsed out of modDesc.xml itself. The
-- guide rows are scanned out of SoilGuideDialog.lua and resolved through the English file the
-- way the dialog's tr() does. The rewrite is the REAL SoilLiveHint block, cut verbatim out of
-- src/main.lua and run, with the live-binding source stubbed to answer from modDesc (the
-- default), from a rebind, and with "unassigned".
--
-- Groups:
--   B  the modDesc default-binding table parsed here (reached; the claims below hang off it)
--   H  Game Help: the four paragraphs that named J / K now name the real route
--   G  Field Guide: no row still says a key ships unbound; each key row shows its real chord
--   L  the live rewrite follows a rebind and an unbound action
--   K  every new key ships in all 27 language files
--
--!text: modDesc.xml, src/main.lua, src/ui/SoilGuideDialog.lua, translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

local MODDESC = SOURCE_TEXT["modDesc.xml"]
local MAIN    = SOURCE_TEXT["src/main.lua"]
local GUIDE   = SOURCE_TEXT["src/ui/SoilGuideDialog.lua"]

local LANGS = {}
for path in pairs(SOURCE_TEXT) do
    local lang = path:match("^translations/translation_(%a%a)%.xml$")
    if lang then LANGS[#LANGS + 1] = lang end
end
table.sort(LANGS)

local function unxml(s)
    return (s:gsub("&#10;", "\n"):gsub("&gt;", ">"):gsub("&lt;", "<"):gsub("&quot;", '"'):gsub("&amp;", "&"))
end

local function entries(lang)
    local out = {}
    local text = SOURCE_TEXT["translations/translation_" .. lang .. ".xml"]
    for k, v in string.gmatch(text, "<e k=\"([^\"]+)\"%s+v=\"([^\"]*)\"") do out[k] = unxml(v) end
    return out
end
local EN = entries("en")

-- ── GROUP B: the shipped default chords, parsed from modDesc ──────────────────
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

local DEFAULT, DECLARED, BOUND_N = {}, {}, 0
for name in MODDESC:gmatch('<action%s+name="([%w_]+)"') do DECLARED[#DECLARED + 1] = name end
for name, body in MODDESC:gmatch('<actionBinding%s+action="([%w_]+)">(.-)</actionBinding>') do
    local input = body:match('input="([^"]+)"')
    if input then DEFAULT[name] = chordOf(input); BOUND_N = BOUND_N + 1 end
end

T.ok("PARTC-5 B0 [reached: modDesc parsed, " .. tostring(BOUND_N) .. " default bindings of "
    .. tostring(#DECLARED) .. " actions]", BOUND_N >= 10 and #DECLARED >= 12)
T.eq("PARTC-5 B1: HUD toggle default is Right Ctrl+Z", DEFAULT.SF_TOGGLE_HUD, "Right Ctrl+Z")
T.eq("PARTC-5 B2: map layer default is Right Shift+M", DEFAULT.SF_CYCLE_MAP_LAYER, "Right Shift+M")
T.eq("PARTC-5 B3: variable rate default is Right Shift+V", DEFAULT.SF_VARIABLE_RATE, "Right Shift+V")
T.eq("PARTC-5 B4: HUD drag default is Right Shift+End", DEFAULT.SF_HUD_DRAG, "Right Shift+End")
T.eq("PARTC-5 B5: scout default is Right Shift+K", DEFAULT.SF_SCOUT, "Right Shift+K")
T.eq("PARTC-5 B6: treatment default is Right Shift+T", DEFAULT.SF_TREATMENT, "Right Shift+T")

-- "Most SF keys have a default" must be true: more actions bound than not.
T.ok("PARTC-5 B7: most declared actions ship with a default chord", BOUND_N * 2 > #DECLARED)
T.ok("PARTC-5 B8: but not all of them do (so an 'every key' claim would be false)", BOUND_N < #DECLARED)
T.eq("PARTC-5 B9: there is no soil-report hotkey action (the report is the ESC page)",
    MODDESC:find('<action%s+name="SF_SOIL_REPORT"') == nil, true)

-- ── GROUP H: Game Help ────────────────────────────────────────────────────────
-- Every $l10n_helpLine_ key modDesc references, in document order.
local HELP = {}
for key in MODDESC:gmatch('text="%$l10n_(helpLine_[%w_]+)"') do HELP[#HELP + 1] = key end
T.ok("PARTC-5 H0 [reached: " .. tostring(#HELP) .. " help line keys referenced by modDesc]", #HELP > 40)

local function refd(key) for _, k in ipairs(HELP) do if k == key then return true end end return false end

-- The four paragraphs, by their new keys.
local TITLE_HUD, TEXT_HUD = "helpLine_sf_gs_p1_hud2_title", "helpLine_sf_gs_p1_hud2_text"
local TITLE_TOG, TEXT_TOG = "helpLine_sf_hu_p1_toggle2_title", "helpLine_sf_hu_p1_toggle2_text"
local TITLE_REP, TEXT_REP = "helpLine_sf_gs_p1_report2_title", "helpLine_sf_gs_p1_report2_text"
local TITLE_OPN, TEXT_OPN = "helpLine_sf_hu_p3_open2_title", "helpLine_sf_hu_p3_open2_text"

for _, key in ipairs({ TITLE_HUD, TEXT_HUD, TITLE_TOG, TEXT_TOG, TITLE_REP, TEXT_REP, TITLE_OPN, TEXT_OPN }) do
    T.ok("PARTC-5 H1: modDesc points at " .. key, refd(key))
    T.ok("PARTC-5 H2: and English has a non-empty value for " .. key, (EN[key] or "") ~= "")
end
for _, key in ipairs({ "helpLine_sf_gs_p1_hud_title", "helpLine_sf_gs_p1_hud_text",
                       "helpLine_sf_hu_p1_toggle_title", "helpLine_sf_hu_p1_toggle_text",
                       "helpLine_sf_gs_p1_report_title", "helpLine_sf_gs_p1_report_text",
                       "helpLine_sf_hu_p3_open_title", "helpLine_sf_hu_p3_open_text" }) do
    T.ok("PARTC-5 H3: modDesc no longer points at the stale " .. key, not refd(key))
end

-- No help line the player reads may name a bare single-letter key. Code forms: "(J key)",
-- "Press J ", "J key".
for _, key in ipairs(HELP) do
    local v = EN[key]
    if v ~= nil then
        local bad = v:find("%(%u key%)") or v:find("Press %u[%s%p]") or v:find("%f[%w]%u key%f[%W]")
        T.ok("PARTC-5 H4: " .. key .. " names no bare single-letter key", not bad)
    end
end

T.ok("PARTC-5 H5: HUD title names the shipped default chord (" .. tostring(DEFAULT.SF_TOGGLE_HUD) .. ")",
    (EN[TITLE_HUD] or ""):find(DEFAULT.SF_TOGGLE_HUD, 1, true) ~= nil)
T.ok("PARTC-5 H6: HUD text names the shipped default chord",
    (EN[TEXT_HUD] or ""):find(DEFAULT.SF_TOGGLE_HUD, 1, true) ~= nil)
T.ok("PARTC-5 H7: and says a rebound key counts (Options > Controls > Mods)",
    (EN[TEXT_HUD] or ""):find("Options > Controls > Mods", 1, true) ~= nil)
T.ok("PARTC-5 H8: toggle title names the shipped default chord",
    (EN[TITLE_TOG] or ""):find(DEFAULT.SF_TOGGLE_HUD, 1, true) ~= nil)
T.ok("PARTC-5 H9: toggle text names the shipped default chord",
    (EN[TEXT_TOG] or ""):find(DEFAULT.SF_TOGGLE_HUD, 1, true) ~= nil)
for _, key in ipairs({ TITLE_REP, TEXT_REP, TITLE_OPN, TEXT_OPN }) do
    T.ok("PARTC-5 H10: " .. key .. " sends the player to the ESC menu", (EN[key] or ""):find("ESC menu", 1, true) ~= nil)
end
T.ok("PARTC-5 H11: report text names the page (Soil & Fertilizer)",
    (EN[TEXT_REP] or ""):find("Soil & Fertilizer", 1, true) ~= nil)
T.ok("PARTC-5 H12: open text names the page (Soil & Fertilizer)",
    (EN[TEXT_OPN] or ""):find("Soil & Fertilizer", 1, true) ~= nil)
T.ok("PARTC-5 H13: the report help names no chord at all",
    not ((EN[TEXT_REP] or ""):find("%u%l+%+%u") or (EN[TEXT_OPN] or ""):find("%u%l+%+%u")))

-- ── the real SoilLiveHint, cut verbatim from main.lua ─────────────────────────
local from = MAIN:find("SoilLiveHint = SoilLiveHint or {}", 1, true)
local fnAt = from and MAIN:find("function SoilLiveHint.rewrite(", from, true)
local to   = fnAt and MAIN:find("\nend%s", fnAt)
T.ok("PARTC-5 L0 [reached: SoilLiveHint block located in main.lua]", from ~= nil and fnAt ~= nil and to ~= nil)

local CHORDS = {}
RfLiveBinding = { UNASSIGNED = "unassigned", getChord = function(action) return CHORDS[action] end }
g_inputDisplayManager = nil
InputAction = nil
SoilLiveHint = nil
local chunk, err = load(MAIN:sub(from, to + 3), "SoilLiveHint-slice")
T.ok("PARTC-5 L1 [reached: the slice compiles] " .. tostring(err), chunk ~= nil)
if chunk then chunk() end
local LIVE = (SoilLiveHint ~= nil and SoilLiveHint.rewrite ~= nil)
T.ok("PARTC-5 L2 [reached: the real rewrite is loaded]", LIVE)

local function setDefaults()
    for k in pairs(CHORDS) do CHORDS[k] = nil end
    for name, chord in pairs(DEFAULT) do CHORDS[name] = chord end
end
local function shownRewrite(text) return LIVE and SoilLiveHint.rewrite(text) or text end

T.ok("PARTC-5 L3: SF_TOGGLE_HUD is an action the rewrite follows",
    LIVE and SoilLiveHint.ACTION_KEYS and SoilLiveHint.ACTION_KEYS.SF_TOGGLE_HUD ~= nil)

-- ── GROUP G: the Field Guide ──────────────────────────────────────────────────
-- Rows in file order: { t=, k=, v=, page= }.
local ROWS = {}
local pageAt = {}
for n = 1, 5 do pageAt[n] = GUIDE:find("SoilGuideDialog.PAGE" .. n .. " = {", 1, true) end
for pos, t, k, v in GUIDE:gmatch('()%{%s*t="(%u)",%s*k="([%w_]+)",%s*v="([^"]*)"%s*%}') do
    local page = 0
    for n = 1, 5 do if pageAt[n] and pos > pageAt[n] then page = n end end
    ROWS[#ROWS + 1] = { t = t, k = k, v = v, page = page, text = EN[k] or v }
end
T.ok("PARTC-5 G0 [reached: " .. tostring(#ROWS) .. " guide rows scanned]", #ROWS > 200)

for _, row in ipairs(ROWS) do
    local low = row.text:lower()
    T.ok("PARTC-5 G1: guide row " .. row.k .. " does not claim a key ships unbound",
        low:find("unbound", 1, true) == nil and low:find("ships unbound", 1, true) == nil)
end

local function rowWith(needle, page)
    for _, row in ipairs(ROWS) do
        if row.text:find(needle, 1, true) and (page == nil or row.page == page) then return row end
    end
end
-- The rows after a heading, up to the next heading or spacer.
local function blockAfter(headingNeedle, page)
    local out, on = {}, false
    for _, row in ipairs(ROWS) do
        if row.page == page then
            if row.t == "H" then on = (row.text:find(headingNeedle, 1, true) ~= nil)
            elseif on then out[#out + 1] = row end
        end
    end
    return out
end

setDefaults()
local hudRow = rowWith("Key: Toggle Soil HUD", 1)
local mapRow = rowWith("Key: Cycle Soil Map Layer", 1)
local vrRow  = rowWith("Key: Toggle Variable Rate", 1)
T.ok("PARTC-5 G2 [reached: the three key rows are found]", hudRow ~= nil and mapRow ~= nil and vrRow ~= nil)
if hudRow and mapRow and vrRow then
    T.eq("PARTC-5 G3: HUD row shows the shipped default", shownRewrite(hudRow.text),
        "  Key: Toggle Soil HUD (" .. DEFAULT.SF_TOGGLE_HUD .. ").")
    T.eq("PARTC-5 G4: map layer row shows the shipped default", shownRewrite(mapRow.text),
        "  Key: Cycle Soil Map Layer (" .. DEFAULT.SF_CYCLE_MAP_LAYER .. ").")
    T.eq("PARTC-5 G5: variable rate row shows the shipped default", shownRewrite(vrRow.text),
        "  Key: Toggle Variable Rate (" .. DEFAULT.SF_VARIABLE_RATE .. "). Admin on.")
end

local function joined(rows, fn)
    local parts = {}
    for _, r in ipairs(rows) do parts[#parts + 1] = fn(r.text) end
    return table.concat(parts, " ")
end
local function ident(s) return s end

local p1 = blockAfter("KEYBINDINGS", 1)
T.eq("PARTC-5 G6 [reached: the page 1 keybindings block has 4 rows]", #p1, 4)
local p1show = joined(p1, shownRewrite)
T.ok("PARTC-5 G7: block says MOST keys have a default (not all: the sensor switches have none)",
    p1[1] and p1[1].text:find("Most ", 1, true) ~= nil and p1[1].text:find("have a default", 1, true) ~= nil)
for _, a in ipairs({ "SF_HUD_DRAG", "SF_VARIABLE_RATE", "SF_SCOUT", "SF_TREATMENT" }) do
    T.ok("PARTC-5 G8: page 1 block shows the shipped chord for " .. a .. " (" .. DEFAULT[a] .. ")",
        p1show:find(DEFAULT[a], 1, true) ~= nil)
end

local p5 = blockAfter("WHERE DO I ASSIGN KEYBOARD SHORTCUTS", 5)
T.eq("PARTC-5 G9 [reached: the page 5 shortcuts block has 4 rows]", #p5, 4)
local p5show = joined(p5, shownRewrite)
T.ok("PARTC-5 G10: page 5 says MOST keys have a default",
    p5[2] and p5[2].text:find("Most ", 1, true) ~= nil and p5[2].text:find("have a default", 1, true) ~= nil)
-- p5 wraps one sentence over two rows; join them with no extra space to read it as one.
local p5flat = {}
for _, r in ipairs(p5) do p5flat[#p5flat + 1] = shownRewrite(r.text) end
local p5sentence = table.concat(p5flat, " ", 3, 4)
for _, a in ipairs({ "SF_HUD_DRAG", "SF_VARIABLE_RATE", "SF_SCOUT", "SF_TREATMENT" }) do
    T.ok("PARTC-5 G11: page 5 block shows the shipped chord for " .. a .. " (" .. DEFAULT[a] .. ")",
        p5sentence:find(DEFAULT[a], 1, true) ~= nil)
end
T.ok("PARTC-5 G12: neither block still names the old Shift+H or Alt+7 once rewritten",
    not (p1show:find("Shift+H", 1, true) or p1show:find("Alt+7", 1, true)
      or p5sentence:find("Shift+H", 1, true) or p5sentence:find("Alt+7", 1, true)))
T.ok("PARTC-5 G13 [control: unrewritten the blocks do carry the stale tokens the rewrite looks for]",
    joined(p1, ident):find("Shift+H", 1, true) ~= nil and joined(p1, ident):find("Alt+7", 1, true) ~= nil)

-- Fallback v= must equal the English file, or the dialog says one thing with l10n and another without.
for _, row in ipairs(ROWS) do
    if row.k:find("_v2$") then
        T.eq("PARTC-5 G14: fallback v= equals English for " .. row.k, row.v, EN[row.k])
    end
end

-- ── GROUP L: a rebind, and an unbound action ──────────────────────────────────
if hudRow and mapRow then
    setDefaults()
    CHORDS.SF_TOGGLE_HUD = "Left Alt+B"
    T.eq("PARTC-5 L4: a rebound HUD key is what the guide row shows", shownRewrite(hudRow.text),
        "  Key: Toggle Soil HUD (Left Alt+B).")
    T.eq("PARTC-5 L5: and the shipped default is gone from it",
        shownRewrite(hudRow.text):find(DEFAULT.SF_TOGGLE_HUD, 1, true), nil)
    setDefaults()
    CHORDS.SF_TOGGLE_HUD = "unassigned"
    T.eq("PARTC-5 L6: an unbound HUD key reads unassigned, not the old default", shownRewrite(hudRow.text),
        "  Key: Toggle Soil HUD (unassigned).")
    setDefaults()
    CHORDS.SF_CYCLE_MAP_LAYER = "Left Ctrl+F5"
    T.eq("PARTC-5 L7: a rebound map layer key follows", shownRewrite(mapRow.text),
        "  Key: Cycle Soil Map Layer (Left Ctrl+F5).")
    T.eq("PARTC-5 L8: and rebinding the map layer left the HUD row alone", shownRewrite(hudRow.text),
        "  Key: Toggle Soil HUD (" .. DEFAULT.SF_TOGGLE_HUD .. ").")
    setDefaults()
end
if #p1 == 4 then
    setDefaults()
    CHORDS.SF_HUD_DRAG = "Left Ctrl+F9"
    T.ok("PARTC-5 L9: a rebound HUD drag key follows in the block",
        joined(p1, shownRewrite):find("Left Ctrl+F9", 1, true) ~= nil)
    setDefaults()
end

-- ── GROUP K: the new keys ship in every language file ─────────────────────────
local NEW = { "sf_guide_mh_toggle", "sf_guide_mh_keys", "sf_guide_mh_layout", "sf_guide_mh_faq", TITLE_HUD, TEXT_HUD, TITLE_TOG, TEXT_TOG, TITLE_REP, TEXT_REP, TITLE_OPN, TEXT_OPN }
for _, row in ipairs(ROWS) do if row.k:find("_v2$") then NEW[#NEW + 1] = row.k end end
T.ok("PARTC-5 K0 [reached: " .. tostring(#NEW) .. " new keys, 27 language files]", #NEW >= 17 and #LANGS == 27)
for _, lang in ipairs(LANGS) do
    local e = entries(lang)
    local missing = {}
    for _, key in ipairs(NEW) do if e[key] == nil or e[key] == "" then missing[#missing + 1] = key end end
    T.ok("PARTC-5 K1: " .. lang .. " carries all new keys" .. (#missing > 0 and (" (missing " .. table.concat(missing, ", ") .. ")") or ""),
        #missing == 0)
end

-- Registration retires both Soil HUD keys under Master HUD, even if their
-- bindings still have labels. Drive the real page builder with both owners.
local dialogChunk = assert(load(GUIDE, "SoilGuideDialog"))
dialogChunk()
local function rendered(host, strings)
    g_currentMission = {masterHUD=host}
    g_gui = {getProfile=function() return {} end}
    g_i18n = {
        hasText=function(_, k) return strings[k] ~= nil end,
        getText=function(_, k) return assert(strings[k]) end
    }
    local lines = {}
    TextElement = {new=function()
        return {loadProfile=function() end, onGuiSetupFinished=function() end,
            setText=function(_, s) lines[#lines+1]=s end}
    end}
    local box = {addElement=function() end, invalidateLayout=function() end}
    local dialog = {_contentLineEls={}, _elCol1=box, _elCol2=box}
    for _, page in ipairs({1,2,5}) do SoilGuideDialog._buildContent(dialog, page) end
    return table.concat(lines, "\n")
end
setDefaults()
CHORDS.SF_TOGGLE_HUD, CHORDS.SF_HUD_DRAG = "Ctrl+F7", "Alt+F8"
CHORDS.SF_VARIABLE_RATE = "Ctrl+F6"
for _, strings in ipairs({EN, entries("de"), {}}) do
    local standalone = rendered(nil, strings)
    T.ok("Standalone toggle follows live binding", standalone:find("Ctrl+F7", 1, true))
    T.ok("Standalone panel move follows live binding", standalone:find("Alt+F8", 1, true))
    local shared = rendered({}, strings)
    T.eq("Hosted guide omits inert toggle", shared:find("Ctrl+F7", 1, true), nil)
    T.eq("Hosted guide omits inert drag across pages", shared:find("Alt+F8", 1, true), nil)
    T.ok("Hosted guide identifies the shared owner", shared:find("Master HUD", 1, true))
    T.ok("Hosted guide preserves variable rate", shared:find("Ctrl+F6", 1, true))
end
g_masterHUD = {}
T.eq("Global Master HUD also owns toggle", rendered(nil, EN):find("Ctrl+F7", 1, true), nil)
g_masterHUD = nil
for _, key in ipairs({TEXT_HUD,TEXT_TOG}) do
    T.ok("Static help explains who owns the toggle", EN[key]:find("Master HUD",1,true))
end
