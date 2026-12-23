-- =========================================================
-- FS25 Realistic Soil & Fertilizer - Status Palette
-- =========================================================
-- ONE place that answers "what colour means poor / fair / good".
--
-- Colorblind Mode promises, in its own setting text, to replace
-- "red/green status colors with orange/blue (Okabe-Ito palette)".
-- Before this module each surface answered that question for
-- itself, and most of them got it wrong: the HUD had a
-- colorblind-aware palette() but drew the Yield, compaction and
-- burn rows from literal RGB triples, the weed/pest/disease rows
-- read the non-colorblind constants directly, and
-- getStatusColors() was copy-pasted into two dialogs. That is the
-- reported fault - with the setting on, only some of the colours
-- changed and the Yield line stayed red/green.
--
-- Every status colour now resolves through here, so the setting is
-- honoured in one place and cannot drift apart again.
--
-- Deliberately NOT in scope:
--   * Heatmap value ramps - SoilMapOverlay:valueToLayerColor is
--     already colorblind-aware and SoilMinimapLayer defers to it.
--   * Map layer identity colours - they say WHICH layer you are
--     looking at, not whether a value is good or bad.
--   * Chrome (panel accents, close-button hover, the admin red)
--     and lone amber warnings - no red/green judgement is being
--     read off any of them.
-- =========================================================
-- See modDesc.xml and LICENSE for attribution.
-- =========================================================

---@class SoilPalette
SoilPalette = SoilPalette or {}

-- Default scheme: red / amber / green.
SoilPalette.C_POOR = {0.88, 0.25, 0.25, 1.00}
SoilPalette.C_FAIR = {0.90, 0.82, 0.18, 1.00}
SoilPalette.C_GOOD = {0.25, 0.85, 0.25, 1.00}
-- The slightly lighter green some surfaces use for a "good" accent.
SoilPalette.C_GOOD_ACCENT = {0.35, 0.85, 0.40, 1.00}

-- Okabe-Ito: vermillion / yellow / blue. Safe under deuteranopia and protanopia,
-- which is exactly what the setting text promises the player.
SoilPalette.CB_POOR = {0.90, 0.37, 0.00, 1.00}
SoilPalette.CB_FAIR = {0.94, 0.86, 0.00, 1.00}
SoilPalette.CB_GOOD = {0.00, 0.45, 0.70, 1.00}
SoilPalette.CB_GOOD_ACCENT = {0.00, 0.55, 0.82, 1.00}

-- True when the player has colorblind mode on.
--
-- `settings` is optional. A caller holding its own settings table passes it, so
-- a panel built before g_SoilFertilityManager exists still gets the right answer;
-- everyone else falls back to the manager's table.
function SoilPalette.isActive(settings)
    local s = settings
    if s == nil and g_SoilFertilityManager ~= nil then
        s = g_SoilFertilityManager.settings
    end
    if s == nil then
        return false
    end
    return s.colorblindMode == true
end

-- Returns poor, fair, good - in that order, matching the getStatusColors() that
-- the dialogs used to each declare for themselves.
function SoilPalette.statusColors(settings)
    if SoilPalette.isActive(settings) then
        return SoilPalette.CB_POOR, SoilPalette.CB_FAIR, SoilPalette.CB_GOOD
    end
    return SoilPalette.C_POOR, SoilPalette.C_FAIR, SoilPalette.C_GOOD
end

function SoilPalette.poor(settings)
    if SoilPalette.isActive(settings) then return SoilPalette.CB_POOR end
    return SoilPalette.C_POOR
end

function SoilPalette.fair(settings)
    if SoilPalette.isActive(settings) then return SoilPalette.CB_FAIR end
    return SoilPalette.C_FAIR
end

function SoilPalette.good(settings)
    if SoilPalette.isActive(settings) then return SoilPalette.CB_GOOD end
    return SoilPalette.C_GOOD
end

-- The "good" accent green (a touch lighter than C_GOOD). Flips to blue too: a
-- green accent still reads as "this is fine", which is the judgement the setting
-- exists to make legible.
function SoilPalette.goodAccent(settings)
    if SoilPalette.isActive(settings) then return SoilPalette.CB_GOOD_ACCENT end
    return SoilPalette.C_GOOD_ACCENT
end

-- Status strings as the HUD and the dialogs spell them ("Good" / "Fair" / else poor).
function SoilPalette.byStatus(status, settings)
    local poor, fair, good = SoilPalette.statusColors(settings)
    if status == "Good" then
        return good
    elseif status == "Fair" then
        return fair
    end
    return poor
end
