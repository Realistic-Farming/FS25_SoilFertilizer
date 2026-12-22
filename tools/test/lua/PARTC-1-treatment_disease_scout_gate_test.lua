-- PARTC-1: the Treatment Prescription must not read hidden disease on an unscouted field.
--
-- Archie's 19 Nov guide shoot filmed the Monitor saying "Unscouted" while the treatment panel
-- said "Apply FUNGICIDE immediately" on the same field, which gives away exactly what scouting
-- is meant to earn (guide cards F022 and F103). The panel read info.diseasePressure, the raw
-- value. getFieldInfo already supplies shownDiseasePressure, which is nil until the field has
-- been scouted, and SoilTreatmentRates already honours it. This dialog did not.
--
-- buildPrescription is the real shipped function and is what both the dialog and the PDA inline
-- pane call. No rendering is proved here.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/ui/SoilTreatmentDialog.lua

local KEY_UNKNOWN = "sf_treat_action_disease_unknown"
local EN_UNKNOWN  = "Disease unknown - scout the field before any fungicide advice."
local EN_FUNGI    = "Apply FUNGICIDE immediately."
local EN_OK       = "OK"

-- The exact shape I18N.lua:186 builds for a key with no entry.
local function engineMissing(key) return "Missing '" .. key .. "' in l10n_en.xml" end

local function i18nWith(texts)
    return {
        getText = function(_self, key)
            local t = texts[key]
            if t == nil then return engineMissing(key) end
            return t
        end,
        hasText = function(_self, key) return texts[key] ~= nil end,
    }
end

-- raw is the hidden pressure; shown is the scout-gated value (nil = unscouted).
local function diseaseRow(raw, shown)
    g_SoilFertilityManager = {
        settings = { colorblindMode = false, replenishmentRate = 3 },
        soilSystem = {
            getFieldInfo = function(_self, _fieldId)
                return {
                    pH = 6.8, organicMatter = 4.2, fieldArea = 1.0,
                    nitrogen = { value = 99 }, phosphorus = { value = 99 }, potassium = { value = 99 },
                    weedPressure = 0, pestPressure = 0,
                    diseasePressure = raw,
                    shownDiseasePressure = shown,
                }
            end,
        },
    }
    local rx = SoilTreatmentDialog.buildPrescription(1)
    return rx and rx.disease or nil
end

local function sameColor(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for i = 1, 4 do
        if math.abs((a[i] or 0) - (b[i] or 0)) > 1e-6 then return false end
    end
    return true
end

-- ── GROUP A: unscouted means unknown, whatever the raw pressure is ────────────
do
    g_i18n = i18nWith({})

    local row = diseaseRow(45, nil)
    T.ok("PARTC-1 A0: the row exists", row ~= nil)
    T.eq("PARTC-1 A1: unscouted with hidden disease 45 reads the unknown sentence",
        row and row.text, EN_UNKNOWN)
    T.ok("PARTC-1 A2: it does NOT advise a fungicide (that would leak the hidden value)",
        row ~= nil and row.text ~= EN_FUNGI and not tostring(row.text):find("FUNGICIDE", 1, true))
    T.ok("PARTC-1 A3: it does NOT say OK either (that would be the opposite lie)",
        row ~= nil and row.text ~= EN_OK)

    local lowRow = diseaseRow(0, nil)
    T.eq("PARTC-1 A4: unscouted with no hidden disease is the same unknown sentence",
        lowRow and lowRow.text, EN_UNKNOWN)

    local hot, cold = diseaseRow(90, nil), diseaseRow(0, nil)
    T.eq("PARTC-1 A5: the unscouted row is identical whatever the hidden pressure is (no leak)",
        hot and hot.text, cold and cold.text)
    T.ok("PARTC-1 A6: and so is its colour",
        hot ~= nil and cold ~= nil and sameColor(hot.color, cold.color))
    T.ok("PARTC-1 A7: the unknown row is dimmed, not the poor (red) or good (green) colour",
        row ~= nil and sameColor(row.color, { 0.60, 0.60, 0.60, 1.0 }))
end

-- ── GROUP B: once scouted, the shown value drives the advice ──────────────────
do
    g_i18n = i18nWith({})
    local high = diseaseRow(45, 45)
    T.eq("PARTC-1 B1: scouted at 45 advises the fungicide", high and high.text, EN_FUNGI)
    local low = diseaseRow(5, 5)
    T.eq("PARTC-1 B2: scouted at 5 reads OK", low and low.text, EN_OK)
    T.ok("PARTC-1 B3: scouted-high and scouted-low differ in colour",
        high ~= nil and low ~= nil and not sameColor(high.color, low.color))

    local edge = diseaseRow(20, 20)
    T.eq("PARTC-1 B4: exactly at the 20 threshold advises the fungicide", edge and edge.text, EN_FUNGI)
    local under = diseaseRow(19.9, 19.9)
    T.eq("PARTC-1 B5: just under the threshold reads OK", under and under.text, EN_OK)

    -- Scouting reveals the SHOWN value; a stale raw value must not override it.
    local shownLow = diseaseRow(80, 5)
    T.eq("PARTC-1 B6: the advice follows the shown value, not the raw one", shownLow and shownLow.text, EN_OK)
end

-- ── GROUP C: the sentence goes through the l10n gate ──────────────────────────
do
    g_i18n = i18nWith({ [KEY_UNKNOWN] = "Krankheit unbekannt - erst die Flaeche erkunden." })
    local row = diseaseRow(45, nil)
    T.eq("PARTC-1 C1: a translated unknown sentence is used when present",
        row and row.text, "Krankheit unbekannt - erst die Flaeche erkunden.")

    g_i18n = i18nWith({})
    local fb = diseaseRow(45, nil)
    T.ok("PARTC-1 C2: with the key missing, the player never sees the engine's missing-key text",
        fb ~= nil and not tostring(fb.text):find("Missing '", 1, true))

    g_i18n = nil
    local nilRow = diseaseRow(45, nil)
    T.eq("PARTC-1 C3: with no i18n at all the English sentence still shows",
        nilRow and nilRow.text, EN_UNKNOWN)
end
