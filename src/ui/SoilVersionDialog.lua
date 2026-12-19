-- =========================================================
-- FS25 Soil & Fertilizer - Version / Changelog Dialog
-- =========================================================
-- Shown once per mod version on first savegame load.
-- Changelog lines are intentionally hardcoded here and will
-- NOT be translated (version notes are always in English).
--
-- Add as many lines as needed to CHANGELOG - the BoxLayout
-- in the XML stacks them automatically, no fixed slots.
-- =========================================================
-- Author: TisonK
-- =========================================================

---@class SoilVersionDialog
SoilVersionDialog = SoilVersionDialog or {}
local SoilVersionDialog_mt = Class(SoilVersionDialog, ScreenElement)

local SF_VER_MOD_DIR  = (SoilFertilizerModDirectory or g_currentModDirectory)

SoilVersionDialog.INSTANCE = nil

-- Hardcoded changelog for this release - update each version bump.
-- Max 11 lines are visible in the box; if more exist we stop on a bullet boundary and add a "full changelog on GitHub" note.
-- These are intentionally NOT translated, as they are always in English and often contain technical terms that don't translate well.
SoilVersionDialog.CHANGELOG = {
    "- Rain and irrigation now wash nutrients out by game time. The same rain",
    "    costs the same N, P, K and pH at any game speed and while you sleep.",
    "    Above 15 days per month each hour leaches less, so a year stays even.",
    "- Soybean, pea and beans take less N from the soil, because they fix",
    "    their own. The next spring adds up to 4.5 points, once per harvest.",
    "2.6.1.0:",
    "- Every system that used to sit behind Experimental Systems now runs for",
    "    everyone. The Experimental Systems setting and the Release Gate screen",
    "    are gone.",
    "- Nutrient leaching pauses while the ground is frozen, and the Soil HUD",
    "    fits long translations instead of running past the panel edge.",
    "- AUTO now says why it stopped on bare ground and on land the sprayer",
    "    cannot reach, and its rate row reads 0 while it is paused.",
    "- New Pre-Plant P and K Build setting, on by default. With AUTO on and no",
    "    growing crop, a mineral P or K product builds P and K to the soil-test",
    "    window instead of pausing. Nitrogen is never a target there.",
    "- Spraying land the game refuses to spray no longer drains the tank or",
    "    raises the soil values, and on game 1.25 the tank drains by the product",
    "    the soil is credited with.",
    "- Potassium leaches by soil class. Clay holds it and sand loses it faster.",
    "- See & Spray reads the game's weed map, keeps a fertilizer boom running",
    "    while any nozzle still needs ground, and says why when all nozzles close.",
    "- Soil products now dose evenly instead of painting stripes, the large-map",
    "    midnight freeze is gone, and the pass line says estimated where coverage",
    "    comes from litres.",
    "- Organic harvests are recognised on dedicated servers and with hired",
    "    workers, and organic AT-RISK fields get an advisory HUD warning.",
}

-- ── i18n helper ───────────────────────────────────────────

local function tr(key, fallback)
    -- Gate on hasText, never on the returned string: getText never returns nil,
    -- "" or ("$l10n_" .. key), and for an absent key I18N.lua:186 returns
    -- "Missing '<key>' in l10n<suffix>.xml", which is what the old guard let
    -- through to the player. Past hasText the return is opaque: check type and
    -- non-empty, never inspect it.
    local i18n = g_i18n
    if i18n == nil or type(i18n.hasText) ~= "function" or type(i18n.getText) ~= "function" then
        return fallback or key
    end
    local okHas, has = pcall(i18n.hasText, i18n, key)
    if not okHas or has ~= true then return fallback or key end
    local ok, text = pcall(i18n.getText, i18n, key)
    if not ok or type(text) ~= "string" or text == "" then return fallback or key end
    return text
end

-- ── Constructor ───────────────────────────────────────────

function SoilVersionDialog.new(target, customMt)
    local self = ScreenElement.new(target, customMt or SoilVersionDialog_mt)
    self._changelogLineEls = {}
    return self
end

function SoilVersionDialog.register(modDirectory)
    if SoilVersionDialog.INSTANCE ~= nil then return end

    SF_VER_MOD_DIR = modDirectory
    local xmlPath = modDirectory .. "xml/gui/SoilVersionDialog.xml"

    SoilVersionDialog.INSTANCE = SoilVersionDialog.new()
    SoilLogger.info("SoilVersionDialog: registering from %s", xmlPath)

    local ok, err = pcall(function()
        g_gui:loadGui(xmlPath, "SoilVersionDialog", SoilVersionDialog.INSTANCE)
    end)

    if not ok then
        SoilLogger.error("SoilVersionDialog: loadGui failed: %s", tostring(err))
        SoilVersionDialog.INSTANCE = nil
    else
        SoilLogger.info("SoilVersionDialog: registered successfully")
    end
end

---@param version string  e.g. "2.1.5.6"
function SoilVersionDialog.show(version)
    if SoilVersionDialog.INSTANCE == nil then
        SoilVersionDialog.register(SF_VER_MOD_DIR)
    end

    local inst = SoilVersionDialog.INSTANCE
    if inst == nil then return end

    inst._version = version

    g_gui:showDialog("SoilVersionDialog")
end

-- ── Lifecycle ─────────────────────────────────────────────

function SoilVersionDialog:onGuiSetupFinished()
    SoilVersionDialog:superClass().onGuiSetupFinished(self)

    self._elTitle           = self:getDescendantById("sfVer_title")
    self._elChangelogHeader = self:getDescendantById("sfVer_changelogHeader")
    self._elChangelogBox    = self:getDescendantById("sfVer_changelogBox")
    self._elFooter1         = self:getDescendantById("sfVer_footer1")
    self._elFooter2         = self:getDescendantById("sfVer_footer2")
    self._elFooter3         = self:getDescendantById("sfVer_footer3")
    self._elFooter4         = self:getDescendantById("sfVer_footer4")
    self._elReadDirt        = self:getDescendantById("sfVer_exReadDirt")
end

-- The Explore line for Read the Dirt names the live chord of SF_HANDFUL, never a
-- factory key. With no chord to quote it falls back to words that name no key.
function SoilVersionDialog.readTheDirtLine()
    local chord, kind = nil, "absent"
    if SoilLiveHint ~= nil and SoilLiveHint.chordKind ~= nil then
        chord, kind = SoilLiveHint.chordKind("SF_HANDFUL")
    end
    if kind == "live" then
        return "Kneel and press " .. tostring(chord) .. " to read a spot"
    end
    if kind == "unassigned" then
        return "Kneel and use the Read the Dirt key (assign it in Controls)"
    end
    return "Kneel and use the Read the Dirt key to read a spot"
end

function SoilVersionDialog:onOpen()
    SoilVersionDialog:superClass().onOpen(self)

    -- Title
    if self._elTitle then
        self._elTitle:setText("FS25_SoilFertilizer  |  v" .. (self._version or "?"))
    end

    -- "What's new" header
    if self._elChangelogHeader then
        self._elChangelogHeader:setText(tr("sf_startup_dialog_version", "What's new in this version:"))
    end

    if self._elReadDirt then
        self._elReadDirt:setText(SoilVersionDialog.readTheDirtLine())
    end

    -- Build changelog lines dynamically
    self:_buildChangelogLines()

    -- Footer
    if self._elFooter1 then
        self._elFooter1:setText(tr("sf_startup_dialog_footer",  "Thank you for using my mod, it means a lot to me <3"))
    end
    if self._elFooter2 then
        self._elFooter2:setText(tr("sf_startup_dialog_footer2", "Found a bug? Please report it on github!"))
    end
    if self._elFooter3 then
        self._elFooter3:setText(tr("sf_startup_dialog_footer3", "Happy farming and don't forget:"))
    end
    if self._elFooter4 then
        self._elFooter4:setText(tr("sf_startup_dialog_footer4", "Your soil remembers everything..."))
    end
end

function SoilVersionDialog:onClose()
    SoilVersionDialog:superClass().onClose(self)
    self._version = nil
    -- Remove dynamically created lines so they don't stack on re-open
    self:_clearChangelogLines()
end

-- ── Dynamic changelog builder ─────────────────────────────

-- The changelog box (sfVer_changelogBox) is a fixed 490px-tall BoxLayout. A
-- BoxLayout stacks its children WITHOUT clipping, so more lines than fit render
-- past the box and over the footer/buttons (#666). At ~21px per line (12px text
-- + 4px spacing) about 24 lines fit; cap there. If CHANGELOG is longer we stop on
-- a bullet boundary (never mid-bullet) and add a "full changelog on GitHub" note.
-- Keep this in sync with the sfVer_changelogBox height in the XML.
SoilVersionDialog.MAX_VISIBLE_LINES = 24

function SoilVersionDialog:_buildChangelogLines()
    if not self._elChangelogBox then return end

    local profileLine    = g_gui:getProfile("sfVer_changelogLine")
    local profileVersion = g_gui:getProfile("sfVer_changelogVersion")
    local profileIndent  = g_gui:getProfile("sfVer_changelogIndent")
    if not profileLine then
        SoilLogger.warning("SoilVersionDialog: profile 'sfVer_changelogLine' not found")
        return
    end

    -- Render one CHANGELOG entry as a styled TextElement (version / bullet / indent).
    local function addLine(lineText)
        local profile = profileLine
        local displayText = lineText
        if lineText:match("^v%d") then
            profile = profileVersion or profileLine
        elseif lineText:match("^%s%s") then
            -- Indented continuation - strip leading spaces, re-indent.
            displayText = "    " .. lineText:match("^%s*(.+)$")
            profile = profileIndent or profileLine
        elseif lineText:match("^%- ") then
            displayText = "  >  " .. lineText:sub(3)
            profile = profileLine
        end

        -- [SF-66] Restores the BUILD 22:36 rewrite the tree overwrite dropped:
        -- a changelog line that quotes the old "<modifier>+G" chord of SF_HANDFUL shows
        -- the live binding (SoilLiveHint.ACTION_KEYS in main.lua).
        if SoilLiveHint ~= nil and SoilLiveHint.rewrite ~= nil then
            displayText = SoilLiveHint.rewrite(displayText, { "SF_HANDFUL" })
        end

        local el = TextElement.new()
        el:loadProfile(profile, true)
        el:setText(displayText)
        self._elChangelogBox:addElement(el)
        el:onGuiSetupFinished()
        table.insert(self._changelogLineEls, el)
    end

    -- Group lines into bullets (a "- "/version line plus its indented continuations)
    -- so truncation never cuts a bullet in half.
    local lines  = SoilVersionDialog.CHANGELOG
    local groups = {}
    local i = 1
    while i <= #lines do
        local group = { lines[i] }
        local j = i + 1
        while j <= #lines and lines[j]:match("^%s%s") do
            group[#group + 1] = lines[j]
            j = j + 1
        end
        groups[#groups + 1] = group
        i = j
    end

    local maxLines = SoilVersionDialog.MAX_VISIBLE_LINES
    local rendered = 0
    for idx, group in ipairs(groups) do
        -- Reserve one line for the "...and more" note while groups still remain.
        local budget = maxLines - ((idx < #groups) and 1 or 0)
        if rendered + #group > budget then
            addLine("- ...and more. Full changelog on GitHub.")
            break
        end
        for _, gl in ipairs(group) do
            addLine(gl)
            rendered = rendered + 1
        end
    end

    self._elChangelogBox:invalidateLayout()
end

function SoilVersionDialog:_clearChangelogLines()
    for _, el in ipairs(self._changelogLineEls) do
        if self._elChangelogBox then
            self._elChangelogBox:removeElement(el)
        end
    end
    self._changelogLineEls = {}
end

-- ── Button ────────────────────────────────────────────────

function SoilVersionDialog:onClickOk()
    g_gui:closeDialogByName("SoilVersionDialog")
end

function SoilVersionDialog:onClickGuide()
    g_gui:closeDialogByName("SoilVersionDialog")
    if SoilGuideDialog then
        SoilGuideDialog.show()
    end
end

function SoilVersionDialog:onClickDontShowAgain()
    if g_SoilFertilityManager and self._version then
        g_SoilFertilityManager.lastSeenVersion = self._version
        -- [GCC 6] Persist the version alone. A full saveSoilData here rewrote the ground
        -- condition layers outside any native save, so a player who quit without saving
        -- loaded with all ground condition unavailable.
        g_SoilFertilityManager:persistLastSeenVersion()
    end
    g_gui:closeDialogByName("SoilVersionDialog")
end
