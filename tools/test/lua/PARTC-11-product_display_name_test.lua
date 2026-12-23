-- PARTC-11: the Treatment surfaces name PRODUCTS, not code keys.
--
-- Archie's 19 Nov guide shoot filmed the Treatment panel printing LIQUID_POTASH and LIQUIDLIME
-- (cards F025 to F027). Those are FERTILIZER_PROFILES keys, not names: every locale was shown
-- an English identifier. Each product owns a fill type whose .title the engine has already
-- localised, so the label resolves through that.
--
-- Five surfaces print a product, and the shoot only caught the dialog: the PDA product table,
-- its plain-text plan lines, its static pH rows, the "Next:" tip, and the dialog's own rate
-- string. A fix that closes one of them reads as fixed in a per-commit look and is not, so
-- every surface is driven here through the real shipped function.
--
-- THE ACRONYM TRAP. getCropDisplayName title-cases its fallback, which is right for GREENRYE
-- and wrong here: MAP, DAP, AMS, AN and UAN32 are real product keys, and title case turns them
-- into "Map", "Dap" and "An". The fallback therefore opens up underscores and leaves case alone.
--
-- Rows keep profileKey as the RAW key on purpose (the dry/liquid lookup and the Next tip read
-- it); only the text a player reads is resolved.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/utils/SoilUtils.lua, src/config/Constants.lua, src/ui/SoilTreatmentRates.lua, src/ui/SoilTreatmentDialog.lua, src/ui/RfPdaSoilPanel.lua
--!text: src/ui/SoilTreatmentRates.lua, src/ui/SoilTreatmentDialog.lua, src/utils/SoilUtils.lua, xml/gui/rfEscProfiles.xml, xml/gui/RfPdaMenuPage.xml, xml/gui/SoilTreatmentDialog.xml

local TITLES = {
    UREA = "Harnstoff", UAN32 = "UAN 32 Fluessig", POTASH = "Kali",
    LIQUID_POTASH = "Fluessiges Kali", LIME = "Kalk", LIQUIDLIME = "Fluessiger Kalk",
    GYPSUM = "Gips", EMPTYTITLE = "", NOTITLE = nil,
}

local function installFillTypes()
    _G.g_fillTypeManager = {
        getFillTypeByName = function(_self, name)
            if name == "NOTITLE" then return {} end
            local title = TITLES[name]
            if title == nil then return nil end
            return { title = title }
        end,
    }
end

local function engineMissing(key) return "Missing '" .. key .. "' in l10n_en.xml" end
_G.g_i18n = {
    getText = function(_self, key) return engineMissing(key) end,
    hasText = function(_self, _key) return false end,
}

-- ══════════════════════════════════════════════════════════════════════════════
-- A. The shared resolver
-- ══════════════════════════════════════════════════════════════════════════════
T.ok("PARTC-11 A0 the shared resolver exists on SoilUtils",
    type(SoilUtils.getProductDisplayName) == "function")

installFillTypes()
T.eq("PARTC-11 A1 a product with a localised title reads as that title",
    SoilUtils.getProductDisplayName("LIQUID_POTASH"), "Fluessiges Kali")
T.eq("PARTC-11 A2 and the second one Archie filmed",
    SoilUtils.getProductDisplayName("LIQUIDLIME"), "Fluessiger Kalk")
T.eq("PARTC-11 A3 an unknown key opens its underscores up and keeps its case",
    SoilUtils.getProductDisplayName("LIQUID_POTASH_X"), "LIQUID POTASH X")
T.eq("PARTC-11 A4 an empty title is not a title",
    SoilUtils.getProductDisplayName("EMPTYTITLE"), "EMPTYTITLE")
T.eq("PARTC-11 A5 a fill type with no title at all falls back too",
    SoilUtils.getProductDisplayName("NOTITLE"), "NOTITLE")
for _, acronym in ipairs({ "MAP", "DAP", "AMS", "AN", "UAN32X" }) do
    T.eq("PARTC-11 A6 the acronym " .. acronym .. " survives the fallback intact",
        SoilUtils.getProductDisplayName(acronym), acronym)
end
T.ok("PARTC-11 A7 CONTROL: the crop twin title-cases the same input, which is why products "
    .. "needed their own resolver (it renders MAP as " .. tostring(SoilUtils.getCropDisplayName("MAP")) .. ")",
    SoilUtils.getCropDisplayName("MAP") == "Map")
T.ok("PARTC-11 A8 empty and nil input return nil so a caller picks its own placeholder",
    SoilUtils.getProductDisplayName("") == nil and SoilUtils.getProductDisplayName(nil) == nil)

_G.g_fillTypeManager = { getFillTypeByName = function() error("control: boom") end }
local okRaise, res = pcall(SoilUtils.getProductDisplayName, "LIQUID_POTASH")
T.ok("PARTC-11 A9 a raising fill-type manager is absorbed, not propagated into a draw: "
    .. tostring(res), okRaise and res == "LIQUID POTASH")
_G.g_fillTypeManager = nil
T.eq("PARTC-11 A10 and with no manager at all the fallback still answers",
    SoilUtils.getProductDisplayName("LIQUID_POTASH"), "LIQUID POTASH")

-- ══════════════════════════════════════════════════════════════════════════════
-- B. The PDA product table, plan lines and Next tip
-- ══════════════════════════════════════════════════════════════════════════════
local info
local function setInfo(t)
    info = {
        fieldArea = 1, pH = 6.8, organicMatter = 4.2,
        nitrogen = { value = 90 }, phosphorus = { value = 90 }, potassium = { value = 90 },
    }
    for k, v in pairs(t or {}) do info[k] = v end
    _G.g_SoilFertilityManager = {
        settings = { replenishmentRate = 3 },
        soilSystem = { getFieldInfo = function(_self, _id) return info end },
    }
end

local function rowFor(rows, profileKey)
    for _, r in ipairs(rows or {}) do
        if r.profileKey == profileKey then return r end
    end
    return nil
end

local function has(s, needle) return type(s) == "string" and s:find(needle, 1, true) ~= nil end

installFillTypes()

-- B1. Poor nitrogen: UREA preferred, UAN32 the alternate.
setInfo({ nitrogen = { value = 10 } })
local rows = SoilTreatmentRates.buildPlanTableRows(1)
local urea, uan = rowFor(rows, "UREA"), rowFor(rows, "UAN32")
T.ok("PARTC-11 B0 both nitrogen rows exist", urea ~= nil and uan ~= nil)
T.eq("PARTC-11 B1 the preferred row reads the localised title plus its method",
    urea and urea.product, "Harnstoff · spreader")
T.eq("PARTC-11 B2 the alternate row keeps its 'or' and reads the title",
    uan and uan.product, "or UAN 32 Fluessig · sprayer/tank")
T.ok("PARTC-11 B3 neither row prints the raw key",
    urea ~= nil and uan ~= nil and not has(urea.product, "UREA") and not has(uan.product, "UAN32"))
T.ok("PARTC-11 B4 profileKey stays the RAW key (the Next tip and dry/liquid lookup read it)",
    urea ~= nil and urea.profileKey == "UREA" and uan ~= nil and uan.profileKey == "UAN32")
T.ok("PARTC-11 B5 the rate and total are still computed",
    urea ~= nil and has(urea.rate, "kg/ha") and has(urea.total, " kg"))
T.ok("PARTC-11 B6 the alternate is still flagged as one and still reads liquid units",
    uan ~= nil and uan.isAlternate == true and has(uan.rate, "L/ha"))

-- B1a. Shipped long translations must reach resizable UI text elements intact.
local shippedTitles = {
    UREA = "Urea 46-0-0 (N)",
    UAN32 = "UAN 32 Nitrogén műtrágya (N)",
    LIQUID_POTASH = "Liquid Potash (K)",
}
_G.g_fillTypeManager = {
    getFillTypeByName = function(_self, name)
        local title = shippedTitles[name]
        return title and { title = title } or nil
    end,
}
setInfo({ nitrogen = { value = 10 } })
rows = SoilTreatmentRates.buildPlanTableRows(1)
urea, uan = rowFor(rows, "UREA"), rowFor(rows, "UAN32")
T.ok("PARTC-11 B6a shipped long English and Hungarian titles survive into product rows",
    urea ~= nil and urea.product == shippedTitles.UREA .. " · spreader"
    and uan ~= nil and uan.product == "or " .. shippedTitles.UAN32 .. " · sprayer/tank")
local longNext = SoilTreatmentRates.buildNextStepLine(1)
T.ok("PARTC-11 B6b the long-title Next tip is passed intact to its bounded UI element",
    has(longNext, shippedTitles.UREA) and has(longNext, "kg/ha"))
installFillTypes()

-- B2. Poor potassium: LIQUID_POTASH is the filmed case.
setInfo({ potassium = { value = 5 } })
rows = SoilTreatmentRates.buildPlanTableRows(1)
local potash, liqPotash = rowFor(rows, "POTASH"), rowFor(rows, "LIQUID_POTASH")
T.ok("PARTC-11 B7 both potassium rows exist", potash ~= nil and liqPotash ~= nil)
T.eq("PARTC-11 B8 LIQUID_POTASH reads as its title",
    liqPotash and liqPotash.product, "or Fluessiges Kali · sprayer/tank")
T.eq("PARTC-11 B9 POTASH reads as its title",
    potash and potash.product, "Kali · spreader")

local lines = SoilTreatmentRates.buildPlanLines(1)
local kLine
for _, l in ipairs(lines) do if l.label == "K" then kLine = l end end
T.ok("PARTC-11 B10 the plain-text plan has a K line", kLine ~= nil)
T.ok("PARTC-11 B11 and it names both products by title, not by key",
    kLine ~= nil and has(kLine.text, "Kali · spreader") and has(kLine.text, "Fluessiges Kali")
    and not has(kLine.text, "LIQUID_POTASH") and not has(kLine.text, "POTASH"))

-- B3. The static pH rows: LIME + LIQUIDLIME below 6.5, GYPSUM above 7.5.
setInfo({ pH = 5.5 })
rows = SoilTreatmentRates.buildPlanTableRows(1)
local lime, liqLime = rowFor(rows, "LIME"), rowFor(rows, "LIQUIDLIME")
T.ok("PARTC-11 B12 both lime rows exist", lime ~= nil and liqLime ~= nil)
T.eq("PARTC-11 B13 LIME reads as its title", lime and lime.product, "Kalk · spreader")
T.eq("PARTC-11 B14 LIQUIDLIME reads as its title, the other filmed case",
    liqLime and liqLime.product, "or Fluessiger Kalk · sprayer/tank")
setInfo({ pH = 7.9 })
rows = SoilTreatmentRates.buildPlanTableRows(1)
local gypsum = rowFor(rows, "GYPSUM")
T.eq("PARTC-11 B15 GYPSUM reads as its title", gypsum and gypsum.product, "Gips · spreader")

-- B4. The "Next:" tip.
setInfo({ nitrogen = { value = 10 } })
local nextLine = SoilTreatmentRates.buildNextStepLine(1)
T.ok("PARTC-11 B16 the Next tip names the product by title",
    has(nextLine, "Harnstoff") and not has(nextLine, "UREA"))
setInfo({ pH = 5.5 })
nextLine = SoilTreatmentRates.buildNextStepLine(1)
T.ok("PARTC-11 B17 the pH Next tip (a static row, no rate) also names it by title",
    has(nextLine, "Kalk") and not has(nextLine, "LIME") and not has(nextLine, "LIQUIDLIME"))

-- B5. The public string helpers.
local rs = SoilTreatmentRates.rateString("UREA", "N", 20, 1, 1)
T.ok("PARTC-11 B18 rateString leads with the title", rs ~= nil and rs:sub(1, 10) == "Harnstoff ")
T.ok("PARTC-11 B19 and keeps the amount", has(rs, "kg/ha"))
local txt = SoilTreatmentRates.nutrientActionText(10, 50, 1, 1, { { "UREA", "N" }, { "UAN32", "N" } }, "fallback")
T.ok("PARTC-11 B20 nutrientActionText names both products by title",
    has(txt, "Harnstoff ") and has(txt, "UAN 32 Fluessig ") and not has(txt, "UREA") and not has(txt, "UAN32"))
local parts = SoilTreatmentRates.rateParts("UREA", "N", 20, 1, 1)
T.ok("PARTC-11 B21 rateParts carries the title as label and the key as product",
    parts ~= nil and parts.label == "Harnstoff" and parts.product == "UREA")

-- B6. No localised title: acronyms must not be title-cased.
_G.g_fillTypeManager = nil
setInfo({ phosphorus = { value = 5 } })
rows = SoilTreatmentRates.buildPlanTableRows(1)
local map, dap = rowFor(rows, "MAP"), rowFor(rows, "DAP")
T.eq("PARTC-11 B22 MAP survives with no fill type", map and map.product, "MAP · spreader")
T.eq("PARTC-11 B23 DAP survives with no fill type", dap and dap.product, "or DAP · spreader")
setInfo({ potassium = { value = 5 } })
rows = SoilTreatmentRates.buildPlanTableRows(1)
liqPotash = rowFor(rows, "LIQUID_POTASH")
T.eq("PARTC-11 B24 with no title an underscore key still opens up",
    liqPotash and liqPotash.product, "or LIQUID POTASH · sprayer/tank")

-- ══════════════════════════════════════════════════════════════════════════════
-- C. The treatment dialog's own rate string
-- ══════════════════════════════════════════════════════════════════════════════
installFillTypes()
setInfo({ nitrogen = { value = 10 }, potassium = { value = 5 } })
info.weedPressure, info.pestPressure = 0, 0
g_SoilFertilityManager.settings.colorblindMode = false
local rx = SoilTreatmentDialog.buildPrescription(1)
T.ok("PARTC-11 C0 the dialog built a prescription with N and K actions",
    rx ~= nil and rx.n ~= nil and rx.k ~= nil)
T.ok("PARTC-11 C1 the nitrogen action names both products by title",
    rx ~= nil and rx.n ~= nil and has(rx.n.text, "Harnstoff ") and has(rx.n.text, "UAN 32 Fluessig "))
T.ok("PARTC-11 C2 and prints neither raw key",
    rx ~= nil and rx.n ~= nil and not has(rx.n.text, "UREA") and not has(rx.n.text, "UAN32"))
T.ok("PARTC-11 C3 the potassium action names both products by title (the filmed case)",
    rx ~= nil and rx.k ~= nil and has(rx.k.text, "Kali ") and has(rx.k.text, "Fluessiges Kali ")
    and not has(rx.k.text, "LIQUID_POTASH") and not has(rx.k.text, "POTASH"))
T.ok("PARTC-11 C4 the dialog still prints the amount",
    rx ~= nil and rx.k ~= nil and has(rx.k.text, "kg/ha") and has(rx.k.text, "L/ha"))

_G.g_fillTypeManager = {
    getFillTypeByName = function(_self, name)
        local title = shippedTitles[name]
        return title and { title = title } or nil
    end,
}
rx = SoilTreatmentDialog.buildPrescription(1)
T.ok("PARTC-11 C5 the dialog keeps the shipped full titles before TextElement fitting",
    rx ~= nil and rx.n ~= nil and has(rx.n.text, shippedTitles.UREA)
    and has(rx.n.text, shippedTitles.UAN32)
    and rx.k ~= nil and has(rx.k.text, shippedTitles.LIQUID_POTASH))

-- ══════════════════════════════════════════════════════════════════════════════
-- D. Source bars. The defect was one surface fixed and another not, which only a
--    per-surface check sees.
-- ══════════════════════════════════════════════════════════════════════════════
local RATES  = SOURCE_TEXT["src/ui/SoilTreatmentRates.lua"]
local DIALOG = SOURCE_TEXT["src/ui/SoilTreatmentDialog.lua"]
local UTILS  = SOURCE_TEXT["src/utils/SoilUtils.lua"]
local PROFILES = SOURCE_TEXT["xml/gui/rfEscProfiles.xml"]
local PDA_XML = SOURCE_TEXT["xml/gui/RfPdaMenuPage.xml"]
local DIALOG_XML = SOURCE_TEXT["xml/gui/SoilTreatmentDialog.xml"]
T.ok("PARTC-11 D0 all three sources are readable",
    type(RATES) == "string" and type(DIALOG) == "string" and type(UTILS) == "string"
    and type(PROFILES) == "string" and type(PDA_XML) == "string" and type(DIALOG_XML) == "string")
T.ok("PARTC-11 D1 the resolver is defined once",
    select(2, UTILS:gsub("function SoilUtils%.getProductDisplayName", "")) == 1)
T.ok("PARTC-11 D2 the dialog resolves through the shared resolver and keeps no private copy",
    DIALOG:find("SoilUtils.getProductDisplayName", 1, true) ~= nil
    and DIALOG:find("getFillTypeByName", 1, true) == nil)
T.ok("PARTC-11 D3 the Rates file resolves through the shared resolver and keeps no private copy",
    RATES:find("SoilUtils.getProductDisplayName", 1, true) ~= nil
    and RATES:find("getFillTypeByName", 1, true) == nil)
T.ok("PARTC-11 D4 neither file formats a bare profileKey into player text any more",
    RATES:find('string.format("%s %d %s (%d %s)", profileKey', 1, true) == nil
    and DIALOG:find('string.format("%s %d %s (%d %s)", profileKey', 1, true) == nil)
local function profileBlock(xml, profileName)
    local startAt = xml:find('<Profile name="' .. profileName .. '"', 1, true)
    if startAt == nil then return "" end
    local endAt = xml:find("</Profile>", startAt, true)
    return endAt and xml:sub(startAt, endAt + #"</Profile>" - 1) or ""
end
local actionProfile = profileBlock(DIALOG_XML, "sfTreat_action")
T.ok("PARTC-11 D7 dialog action rows resize long localized products in one line",
    has(actionProfile, '<textMaxNumLines value="1"/>')
    and has(actionProfile, '<textLayoutMode value="resize"/>')
    and has(actionProfile, '<textMinSize value="10px"/>'))

-- The sibling-owned page is reached via the mission bridge. Its elements use
-- the same default profiles as development and start in truncate mode.
local savedGui, savedText = GuiUtils, TextElement
GuiUtils = { getNormalizedYValue = function(px) return tonumber(px:match("%d+")) / 1080 end }
TextElement = { LAYOUT_MODE = { RESIZE = 27 } }
local function cell()
    return { textLayoutMode = 0, setText = function(self, text)
        self.value, self.modeAtBind, self.linesAtBind, self.minAtBind =
            text, self.textLayoutMode, self.textMaxNumLines, self.textMinSize
    end, setTextColor = function() end }
end
local hu = { UREA = "Karbamid 46-0-0 (N)", UAN32 = shippedTitles.UAN32,
    MAP = "MAP műtrágya 11-52-0 (P)", DAP = "DAP műtrágya 18-46-0 (P)" }
g_fillTypeManager = { getFillTypeByName = function(_, key)
    return hu[key] and { title = hu[key] } or nil
end }
setInfo({ nitrogen = { value = 10 }, phosphorus = { value = 20 } })
info.weedPressure, info.pestPressure = 0, 0
g_SoilFertilityManager.settings.colorblindMode = false
local expectedRows = SoilTreatmentRates.buildPlanTableRows(1)
for _, owner in ipairs({ "Soil", "sibling" }) do
    local page = { fieldData = { { fieldId = 1, info = info } }, selectedFieldId = 1,
        treatNextLabel = cell(), treatPlanLines = cell(), treatProdRows = {} }
    for i = 1, 8 do
        page.treatProdRows[i] = {row = {}, name = cell(), rate = cell(), total = cell()}
    end
    local panel = owner == "Soil" and RfPdaSoilPanel or g_currentMission.rfPdaSoilPanel
    panel.refreshTreatmentPlan(page)
    local seen = {}
    for i, row in ipairs(expectedRows) do
        local slot = page.treatProdRows[i]
        if hu[row.profileKey] then
            seen[row.profileKey] = true
            T.ok(owner .. " " .. row.profileKey .. " complete name and resizing at bind",
                has(slot.name.value, hu[row.profileKey]) and slot.name.modeAtBind == 27
                and slot.name.linesAtBind == 1 and slot.name.minAtBind == 10/1080)
            T.ok(owner .. " " .. row.profileKey .. " separate rate and total",
                slot.rate.value == row.rate and slot.total.value == row.total
                and slot.rate.modeAtBind == 0 and slot.total.modeAtBind == 0)
        end
    end
    T.ok(owner .. " dry and liquid choices", seen.UREA and seen.UAN32 and seen.MAP and seen.DAP)
    T.ok(owner .. " next step preserved with three lines", has(page.treatNextLabel.value, SoilTreatmentRates.buildNextStepLine(1))
        and page.treatNextLabel.modeAtBind == 27 and page.treatNextLabel.linesAtBind == 3
        and page.treatNextLabel.minAtBind == 14/1080)
    page.fieldData = {}
    panel.refreshTreatmentPlan(page)
    T.ok(owner .. " status uses one resizing line", page.treatPlanLines.modeAtBind == 27
        and page.treatPlanLines.linesAtBind == 1 and page.treatPlanLines.minAtBind == 12/1080)
end
local action = cell()
local huRx = SoilTreatmentDialog.buildPrescription(1)
SoilTreatmentDialog:_setAction(action, huRx.n.text, huRx.n.color)
T.ok("standalone action keeps the full pair", has(action.value, hu.UREA) and has(action.value, hu.UAN32))
GuiUtils, TextElement = savedGui, savedText
