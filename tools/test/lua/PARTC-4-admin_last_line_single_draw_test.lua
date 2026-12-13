-- PARTC-4: the admin pages' "Last: ..." result line must not repeat the popup and must not
-- land on top of the settings rows.
--
-- Archie's 19 Nov guide shoot filmed the Admin output box drawing its text twice, with the
-- second copy overlapping mid-box, and the drain output then showing up inside the Admin list
-- under "Rain Effects" (the N12 evidence clips).
--
--   * THE DUPLICATE. adminShowMsg sets adminMsg AND the popup text AND a blinking warning, so one
--     command's output appeared in three places. The popup already shows the whole text.
--   * THE LEAK. The "Last:" line is drawn at a FIXED y (just above the info bar) while the rows
--     draw from the top down. When a page overflows, its rows run to the bottom edge and the
--     line lands on top of them. The old guard (msgY <= CY_TOP) asked whether the line was
--     inside the box, which was never the question.
--
-- So the line is drawn only when the popup is closed AND the page does not overflow. Nothing is
-- lost in either case: the popup and the blinking warning both carried the message.
--
-- Driven through the real panel: new, toggle, handleClick (adminShowMsg is the shipped path
-- behind every admin result) and draw / drawAdminPage. Every string handed to renderText is kept.
--
-- Measured page heights (CH = 0.624): admin 0.751 overflows; field_tools 0.199, vehicle_tools
-- 0.059 and smart_systems 0.386 fit with room to spare.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/utils/SoilUtils.lua, src/utils/SoilL10n.lua, src/SoilSensorManager.lua, src/ui/SoilSettingsPanel.lua

local drawn = {}
RenderText = RenderText or { ALIGN_LEFT = 0, ALIGN_CENTER = 1, ALIGN_RIGHT = 2 }
function setTextColor() end
function setTextBold() end
function setTextAlignment() end
function setOverlayColor() end
function renderOverlay() end
function getTextWidth() return 0.01 end
function getTextHeight() return 0.01 end
function renderText(_x, _y, _size, text) drawn[#drawn + 1] = tostring(text) end

local MSG = "Drained 2 tanks: LIQUID_POTASH 2000 of 2000 L"

local function lastLines()
    local n = 0
    for _, s in ipairs(drawn) do
        if s:sub(1, 6) == "Last: " then n = n + 1 end
    end
    return n
end

local function countContaining(needle)
    local n = 0
    for _, s in ipairs(drawn) do
        if s:find(needle, 1, true) then n = n + 1 end
    end
    return n
end

-- A fresh panel, opened by the real toggle, admin rights stubbed as MAINT-194 does.
local function freshPanel(page)
    local p = SoilSettingsPanel.new({ enabled = true, allowsBypassTools = function() return true end })
    p:toggle()
    p.isAdmin = function() return true end
    p.page = page
    p.pageScrollPx = 0
    return p
end

-- One real result through adminShowMsg: a non-admin pressing a save button gets this refusal,
-- which goes through the same adminShowMsg every admin result uses.
local function realResult(p)
    p.isAdmin = function() return false end
    p:handleClick("set_state_save")
    p.isAdmin = function() return true end
end

local function drawPage(p) drawn = {}; local ok, err = pcall(p.drawAdminPage, p); return ok, err end

-- ── GROUP L: reached, and the real result path sets what the draw reads ───────
do
    local p = freshPanel("field_tools")
    realResult(p)
    T.ok("PARTC-4 L1 [reached: a real admin result sets adminMsg and opens the popup]",
        type(p.adminMsg) == "string" and p.adminMsg ~= "" and p.popupVisible == true)
    T.ok("PARTC-4 L2: and the popup text is that same message",
        p.popupMsg == p.adminMsg)
end

-- ── GROUP A: a page that FITS shows the line once the popup is closed ─────────
for _, pg in ipairs({ "field_tools", "vehicle_tools", "smart_systems" }) do
    local p = freshPanel(pg)
    p.adminMsg = MSG
    p.popupVisible = false
    local ok, err = drawPage(p)
    T.ok("PARTC-4 A0 " .. pg .. " [reached: the page draws] " .. tostring(err), ok and #drawn > 0)
    T.eq("PARTC-4 A1 " .. pg .. ": the 'Last:' line is drawn exactly once", lastLines(), 1)
    T.eq("PARTC-4 A2 " .. pg .. ": and it carries the message", countContaining("Last: " .. MSG), 1)
end

-- ── GROUP B: the popup is up, so the page does not repeat it ──────────────────
for _, pg in ipairs({ "field_tools", "vehicle_tools", "smart_systems", "admin" }) do
    local p = freshPanel(pg)
    realResult(p)
    drawn = {}
    local ok, err = pcall(p.draw, p)
    T.ok("PARTC-4 B0 " .. pg .. " [reached: the whole panel draws with the popup up] " .. tostring(err),
        ok and #drawn > 0)
    T.eq("PARTC-4 B1 " .. pg .. ": no 'Last:' line under the popup", lastLines(), 0)
    T.eq("PARTC-4 B2 " .. pg .. ": the message text is drawn exactly once (by the popup)",
        countContaining(p.adminMsg), 1)

    -- The panel already skips the page while the popup is up; the line carries its own guard so
    -- a direct caller cannot bring the duplicate back.
    p.popupVisible = true
    local ok2 = drawPage(p)
    T.ok("PARTC-4 B3 " .. pg .. " [reached: drawAdminPage called directly]", ok2)
    T.eq("PARTC-4 B4 " .. pg .. ": drawAdminPage itself draws no 'Last:' while the popup is up",
        lastLines(), 0)
end

-- ── GROUP C: a page that OVERFLOWS never draws the line over its rows ─────────
do
    local p = freshPanel("admin")
    p.adminMsg = MSG
    p.popupVisible = false
    local ok, err = drawPage(p)
    T.ok("PARTC-4 C0 [reached: the overflowing admin page draws] " .. tostring(err), ok and #drawn > 0)
    T.ok("PARTC-4 C1 [precondition: this page really overflows the box]",
        p:_adminContentHeight() > 0.624 + 0.05)
    T.eq("PARTC-4 C2: top of the page, no 'Last:' line over the rows", lastLines(), 0)

    p.pageScrollPx = 10
    local ok2 = drawPage(p)
    T.ok("PARTC-4 C3 [reached: scrolled to the bottom]", ok2 and #drawn > 0)
    T.ok("PARTC-4 C4 [precondition: the scroll clamped to a real offset]",
        p.pageScrollPx > 0 and p.pageScrollPx < 10)
    T.eq("PARTC-4 C5: scrolled to the bottom, still no 'Last:' line over the rows", lastLines(), 0)
end

-- ── GROUP D: the popup closes and the line follows the page ───────────────────
do
    local p = freshPanel("smart_systems")
    realResult(p)
    p:handleClick("popup_close")
    T.ok("PARTC-4 D0 [reached: closing the popup]", p.popupVisible == false)
    drawn = {}
    pcall(p.draw, p)
    T.eq("PARTC-4 D1: after closing, the fitting page shows the line once", lastLines(), 1)

    local q = freshPanel("admin")
    realResult(q)
    q:handleClick("popup_close")
    drawn = {}
    pcall(q.draw, q)
    T.eq("PARTC-4 D2: after closing, the overflowing page still shows no line", lastLines(), 0)
end

-- ── GROUP E: nothing to show, nothing drawn; long text is cut ─────────────────
do
    local p = freshPanel("field_tools")
    p.adminMsg = nil
    local okNil, errNil = drawPage(p)
    T.ok("PARTC-4 E0 [reached: the page draws with no message and does not raise] " .. tostring(errNil),
        okNil and #drawn > 0)
    T.eq("PARTC-4 E1: no message means no 'Last:' line", lastLines(), 0)

    local long = string.rep("x", 200)
    p.adminMsg = long
    drawPage(p)
    local got
    for _, s in ipairs(drawn) do if s:sub(1, 6) == "Last: " then got = s end end
    T.eq("PARTC-4 E2: a long message is cut to 90 characters", got, "Last: " .. string.rep("x", 90))
end
