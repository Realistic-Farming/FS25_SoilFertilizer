-- =========================================================
-- FS25 Realistic Soil & Fertilizer - TopographyCache bridges
-- =========================================================
-- SF-77's own persistence + sync. The distance-to-water table is a STATIC
-- table (dirty only on terrain invalidation), so it is the one thing worth
-- persisting and broadcasting. Height, slope and sinks are peer-derived and
-- stay local. Thin delegate-when-present registration, exactly the shape the
-- soil bridges use: no-op when StateLedger / NetworkSync is absent.
-- =========================================================

SoilTopographyBridge = SoilTopographyBridge or {}

-- Provisional module ids (must be locked with Design before release, the
-- same <Mod>_<Thing> convention as the soil bridges).
SoilTopographyBridge.LEDGER_MODULE = "SoilFertilizer_Topography"
SoilTopographyBridge.SYNC_MODULE   = "SoilFertilizer_TopographySync"
SoilTopographyBridge.SYNC_CHANNEL  = "SoilFertilizer_TopographySync"

SoilTopographyBridge.ledgerActive = false
SoilTopographyBridge.syncActive   = false

-- A Ledger can deliver before the Soil system initializes. Keep that exact
-- payload through disabled saves; after the real cache build, a rejected old
-- shape must not keep overriding the current cache's serializable state.
local ledgerRegistration
function SoilTopographyBridge.applyPending(topo)
    local r = ledgerRegistration
    if r == nil or r.topo ~= topo or r.mission ~= g_currentMission
        or r.ledger ~= ((g_currentMission and g_currentMission.stateLedger) or g_stateLedger)
        or r.pending == nil then return false end
    local ok, applied = pcall(topo.applyStateTable, topo, r.pending)
    if ok and applied == true then
        r.pending = nil
        return true
    end
    return false
end

function SoilTopographyBridge.register(mgr)
    ledgerRegistration = nil
    local topo = mgr and mgr.topography
    if topo == nil then return end

    -- StateLedger: persist the static water-dist table.
    SoilTopographyBridge.ledgerActive = false
    local ledger = (g_currentMission ~= nil and g_currentMission.stateLedger) or g_stateLedger
    if ledger ~= nil and type(ledger.registerModule) == "function" then
        local ok, registered = pcall(function()
            local r = { topo = topo, mission = g_currentMission, ledger = ledger }
            ledgerRegistration = r
            return ledger:registerModule(SoilTopographyBridge.LEDGER_MODULE, {
                serialize = function()
                    if r.pending ~= nil and topo.isInitialized ~= true then return r.pending end
                    return topo:getStateTable()
                end,
                deserialize = function(data)
                    if data == nil then return end
                    r.pending = data
                    SoilTopographyBridge.applyPending(topo)
                end,
            })
        end)
        if ok and registered == true then
            SoilTopographyBridge.ledgerActive = true
            SoilLogger.info("[SF-77] TopographyCache registered with StateLedger")
        end
    end

    -- NetworkSync: deliver the static water-dist table to clients.
    SoilTopographyBridge.syncActive = false
    local ns = (g_currentMission ~= nil and g_currentMission.networkSync) or g_networkSync
    if ns ~= nil and type(ns.registerModule) == "function" then
        local ok = pcall(function()
            ns:registerModule(SoilTopographyBridge.SYNC_MODULE, {
                channel = SoilTopographyBridge.SYNC_CHANNEL,
                onWriteState = function() return topo:getStateTable() end,
                onReadState = function(data)
                    local t = mgr and mgr.topography
                    if t ~= nil then t:applyStateTable(data) end
                end,
            })
        end)
        if ok then
            SoilTopographyBridge.syncActive = true
            SoilLogger.info("[SF-77] TopographyCache registered with NetworkSync")
        end
    end
end

--- Mark the NetworkSync module dirty on a terrain invalidation (the static
--- table only changes then).
function SoilTopographyBridge.markDirty()
    if not SoilTopographyBridge.syncActive then return end
    local ns = (g_currentMission ~= nil and g_currentMission.networkSync) or g_networkSync
    if ns ~= nil then ns:markDirty(SoilTopographyBridge.SYNC_MODULE) end
end
