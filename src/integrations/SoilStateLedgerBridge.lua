-- =========================================================
-- FS25 Realistic Soil & Fertilizer - StateLedger bridge
-- =========================================================
-- Author: TisonK
-- =========================================================
-- Optional bridge to FS25_StateLedger. SoilFertilizer ships standalone, so this
-- is strictly delegate-when-present:
--   * StateLedger installed  -> the master save file is the LOAD source of truth
--     (soilData.xml is still written every save as a safety copy, so removing the
--     ledger later never loses data).
--   * StateLedger absent     -> nothing changes; soilData.xml is primary as always.
--
-- On the first load after installing the ledger onto an existing save, the ledger
-- has no soil block yet (deserialize delivers nil), so loadSoilData falls back to
-- importing the existing soilData.xml. From then on the ledger carries the state.
--
-- The cross-mod handle is g_currentMission.stateLedger (the bare g_stateLedger
-- global is only visible inside StateLedger's own mod environment). Registration
-- is order-independent: StateLedger delivers our deserialize exactly once, whether
-- we register before or after it parses the master file.
-- =========================================================

SoilStateLedgerBridge = SoilStateLedgerBridge or {}

-- Provisional module id. This is the persistence KEY inside the master file, so it
-- must be locked with Design before any release (a later rename orphans saved
-- soil data). Matches StateLedger's <Mod>_<Thing> example convention.
SoilStateLedgerBridge.MODULE_ID = "SoilFertilizer_Soil"
SoilStateLedgerBridge.SCHEMA    = 1

SoilStateLedgerBridge.active       = false   -- ledger present and we registered
SoilStateLedgerBridge.delivered    = false   -- deserialize has fired (once)
SoilStateLedgerBridge.pendingState = nil     -- cached table from deserialize (nil = new/no block)

-- Compose the full soil state: soil system fields + FieldSentry + lastSeenVersion.
-- Mirrors exactly what saveSoilData writes into soilData.xml.
function SoilStateLedgerBridge.buildState(mgr)
    local out = { schema = SoilStateLedgerBridge.SCHEMA }
    if mgr ~= nil and mgr.soilSystem ~= nil and mgr.soilSystem.getSoilStateTable ~= nil then
        out.soil = mgr.soilSystem:getSoilStateTable()
    end
    if FieldSentry_API ~= nil and FieldSentry_API.getStateTable ~= nil then
        out.fieldSentry = FieldSentry_API.getStateTable()
    end
    -- [SF-53 One Ground] Growth-credit small metadata mirrors through the ledger
    -- like the rest of the soil block (brief 3.8: "the same normalized table
    -- nested in SoilStateLedgerBridge.buildState when the optional ledger
    -- exists"). No per-cell list; the dense truth is the two GRLE files.
    if mgr ~= nil and mgr.growthCredit ~= nil and type(mgr.growthCredit.getStateTable) == 'function' then
        out.growthCredit = mgr.growthCredit:getStateTable()
    end
    -- [SF-78 One Ground] Growth-block hold metadata mirrors the same way; no
    -- per-cell list, the dense capture truth is the two GRLE files.
    if mgr ~= nil and mgr.growthBlock ~= nil and type(mgr.growthBlock.getStateTable) == 'function' then
        out.growthBlock = mgr.growthBlock:getStateTable()
    end
    -- [SF-14 One Ground] Zone-yield receipt/fallback metadata mirrors the same
    -- way; no per-cell list, the dense capture truth is the yieldEfficiency GRLE.
    if mgr ~= nil and mgr.zoneYield ~= nil and type(mgr.zoneYield.getStateTable) == 'function' then
        out.zoneYield = mgr.zoneYield:getStateTable()
    end
    out.lastSeenVersion = (mgr ~= nil and mgr.lastSeenVersion) or ""
    -- [CD-15 1b] The local disease header, the same one saveSoilData writes into soilData.xml
    -- (brief :85: one extensions.cd15Disease header in the selected backend, never the cells).
    if CD15Save ~= nil and CD15Save.current ~= nil then
        local okCd, header = pcall(CD15Save.current.headerForSave, CD15Save.current)
        if okCd and header ~= nil then out.extensions = { cd15Disease = CD15Save.copyHeader(header) } end
    end
    return out
end

-- Apply the cached ledger state into the manager. Returns true if a real block was
-- applied, false when there is nothing to apply (new save / no block yet).
-- [SF-79] xmlRootMarked is the root #sf79PHSchema of the soilData.xml safety copy,
-- read by loadSoilData. Every ledger snapshot written before #982 lacks the key,
-- so on this path "absent" cannot mean "unmarked"; the safety copy those same
-- builds did write carries the answer, and it travels alongside the block here.
function SoilStateLedgerBridge.applyState(mgr, xmlRootMarked)
    local data = SoilStateLedgerBridge.pendingState
    if type(data) ~= "table" or mgr == nil then return false end

    if mgr.soilSystem ~= nil and mgr.soilSystem.applySoilStateTable ~= nil then
        mgr.soilSystem:applySoilStateTable(data.soil, xmlRootMarked)
    end
    if FieldSentry_API ~= nil and FieldSentry_API.applyStateTable ~= nil then
        FieldSentry_API.applyStateTable(data.fieldSentry)
    end
    -- [SF-53 One Ground] Restore the growth-credit metadata block (nil-safe).
    if mgr.growthCredit ~= nil and type(mgr.growthCredit.applyStateTable) == 'function' then
        mgr.growthCredit:applyStateTable(data.growthCredit)
    end
    -- [SF-78 One Ground] Restore the growth-block hold metadata block (nil-safe).
    if mgr.growthBlock ~= nil and type(mgr.growthBlock.applyStateTable) == 'function' then
        mgr.growthBlock:applyStateTable(data.growthBlock)
    end
    -- [SF-14 One Ground] Restore the zone-yield receipt/fallback block (nil-safe).
    if mgr.zoneYield ~= nil and type(mgr.zoneYield.applyStateTable) == 'function' then
        mgr.zoneYield:applyStateTable(data.zoneYield)
    end
    mgr.lastSeenVersion = data.lastSeenVersion or ""
    -- [CD-15 1b] The local disease header of this backend (nil when the block has none).
    if CD15Save ~= nil then
        local ext = type(data.extensions) == "table" and data.extensions or nil
        CD15Save.noteLoadedHeader(CD15Save.headerFromTable(ext ~= nil and ext.cd15Disease or nil), "LEDGER")
    end
    return true
end

-- True when the ledger is the source of truth for this load (present, registered,
-- and it delivered an actual block). When present but empty, loadSoilData imports
-- the existing soilData.xml instead.
function SoilStateLedgerBridge.hasLedgerState()
    return SoilStateLedgerBridge.active
        and SoilStateLedgerBridge.delivered
        and SoilStateLedgerBridge.pendingState ~= nil
end

-- Register with StateLedger if present. Called at loadMission00Finished, after the
-- ledger has published its g_currentMission handle (Mission00.load).
function SoilStateLedgerBridge.register(mgr)
    -- Reset per-load so a map swap / reload starts clean.
    SoilStateLedgerBridge.active       = false
    SoilStateLedgerBridge.delivered    = false
    SoilStateLedgerBridge.pendingState = nil

    local ledger = (g_currentMission ~= nil and g_currentMission.stateLedger) or g_stateLedger
    if ledger == nil then
        SoilLogger.info("StateLedger not detected; soil data uses its own soilData.xml")
        return
    end
    if mgr == nil then return end

    local ok, err = pcall(function()
        ledger:registerModule(SoilStateLedgerBridge.MODULE_ID, {
            serialize = function()
                -- Preserve the delivered primary block while Soil is disabled or
                -- its scalar load is unresolved. The sidecar may be saved then too.
                local soil = mgr.soilSystem
                local idle = type(soil) == "table" and soil.isInitialized == false
                local states = type(SoilFertilityManager) == "table" and SoilFertilityManager.LOAD_STATE or nil
                local unresolved = states ~= nil and mgr.soilLoadState ~= nil
                    and mgr.soilLoadState ~= states.NONE and mgr.soilLoadState ~= states.VALID
                if idle or unresolved then
                    local kept = SoilStateLedgerBridge.pendingState
                    if type(kept) == "table" then return kept end
                    return nil
                end
                return SoilStateLedgerBridge.buildState(mgr)
            end,
            deserialize = function(data)
                SoilStateLedgerBridge.delivered    = true
                SoilStateLedgerBridge.pendingState = data   -- nil on a brand-new save
            end,
        })
    end)

    if ok then
        SoilStateLedgerBridge.active = true
        SoilLogger.info("Registered with StateLedger as '%s' (soilData.xml kept as safety copy)",
            SoilStateLedgerBridge.MODULE_ID)
    else
        SoilLogger.warning("StateLedger registration failed: %s (falling back to soilData.xml)", tostring(err))
    end
end
