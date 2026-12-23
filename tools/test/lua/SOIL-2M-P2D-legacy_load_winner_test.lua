--!separate-load-scopes
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/utils/SoilContextInput.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/FrozenGround.lua, src/OrganicCertification.lua, src/FieldSentry.lua, src/GrowthCredit.lua, src/GrowthBlock.lua, src/ZoneYield.lua, src/disease/CD15Grid.lua, src/disease/CD15Save.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua
--!text: src/SoilFertilityManager.lua, src/integrations/SoilStateLedgerBridge.lua, src/ground/SoilNativeSave.lua, src/grid/SoilFineGridSave.lua, src/config/SettingsSchema.lua, src/network/NetworkEvents.lua, src/ui/SoilLayerSystem.lua

-- Run the setting classes as real modules. The harness's ordinary concatenated
-- source chunk is already near Lua's per-function local limit.
for _, path in ipairs({ "src/SoilFertilityManager.lua", "src/integrations/SoilStateLedgerBridge.lua", "src/ground/SoilNativeSave.lua", "src/grid/SoilFineGridSave.lua", "src/config/SettingsSchema.lua", "src/network/NetworkEvents.lua", "src/ui/SoilLayerSystem.lua" }) do
    assert(load(SOURCE_TEXT[path], "=" .. path, "t", _ENV))()
end

local actualFieldSentry, actualDiseaseSave = FieldSentry_API, CD15Save
FieldSentry_API, CD15Save = nil, nil
local boot = SoilFineGridSave
local ledger = SoilStateLedgerBridge
local mission = { missionInfo = { savegameDirectory = "legacy-winner" } }
g_currentMission, g_server = mission, {}
local boundary = SoilNativeSave.new(mission)
boundary:activate()
local reads, applied, value = 0, 0, nil
local soil = {
    loadFromXMLFile = function(self)
        reads = reads + 1
        self.fieldData, value = { [4] = {} }, 40
        return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData)
    end,
    applySoilStateTable = function(self, data)
        applied = applied + 1
        self.fieldData, value = { [4] = {} }, data and data.value
        return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData)
    end,
}
local manager = setmetatable({ soilSystem = soil, _readSoilXMLSchemaMarker = function() return true end },
    { __index = SoilFertilityManager })
local xmlFound, xmlHandle, root, closeResult, closes = true, 2, true, true, 0
fileExists = function(path) return path == "legacy-winner/soilData.xml" and xmlFound end
loadXMLFile = function() return xmlHandle end
getXMLString = function() return "" end
hasXMLProperty = function(_, key) return key == "soilData" and root end
delete = function()
    closes = closes + 1
    return closeResult
end
local function source()
    if boot.legacyLoadSource ~= nil then return boot.legacyLoadSource(mission, soil, boundary) end
end

ledger.active, ledger.delivered, ledger.pendingState = true, true, { soil = { value = 70, fields = { [4] = {} } } }
manager:loadSoilData()
T.eq("real manager prefers the supplied Ledger block to XML", value, 70)
T.eq("Ledger winner does not import competing XML", reads, 0)
T.eq("writer latch after: Ledger winner does not import competing XML", manager.soilLoadState, "VALID")
T.eq("the scalar loader publishes the actual Ledger winner", manager.soilLoadWinner, "LEDGER")
local need, mode = boot.standaloneRequirement(mission, soil)
T.eq("a parser block alone does not prove a live joined owner", need, nil)
T.eq("the missing registered owner has a distinct hold reason", mode, "BUNDLE_LEDGER_UNVERIFIED")
local winner, current = source()
T.eq("actual Ledger load proves its legacy source", winner, "LEDGER")
T.eq("the exact applied Ledger block remains current", current and current(), true)
local original = ledger.pendingState
ledger.pendingState = { soil = { value = 85 } }
T.eq("an unseen Ledger replacement cannot authorize a migration", source(), nil)
ledger.pendingState = original
T.eq("an observed Ledger replacement retires the old grant", current and current(), false)

local masterName, masterPresent, masterDocument = "RealisticFarming_MasterState.xml", false, nil
local ledgerOwner = { hasParsed = true, parsedData = {}, SAVE_FILE = masterName, SAVE_VERSION = 1,
    getSaveFilePath = function() return mission.missionInfo.savegameDirectory .. "/" .. masterName end,
    registerModule = function(_, _, hooks) hooks.deserialize(nil); return true end }
mission.stateLedger = ledgerOwner
ledger.register(manager)
local ordinaryExists = fileExists
fileExists = function(path)
    if path == "legacy-winner/" .. masterName then return masterPresent end
    return ordinaryExists(path)
end
local previousXmlAPI = XMLFile
XMLFile = { loadIfExists = function() return masterDocument end }
manager:loadSoilData()
T.eq("delivered-empty Ledger delegates the legacy read to XML", value, 40)
T.eq("actual XML load proves its legacy source", source(), "XML")
T.eq("verified absent Ledger master permits a loaded XML original", manager.soilLoadState, "VALID")
need, mode = boot.standaloneRequirement(mission, soil)
T.eq("joined empty delivery legitimately delegates the fallback XML", need, "NONE")
T.eq("a verified fallback remains under the registered Ledger owner", mode, "LEDGER_JOINED")
mission.stateLedger = {}
T.eq("a same-mission replacement of the joined owner is unverified", boot.standaloneRequirement(mission, soil), nil)
mission.stateLedger = ledgerOwner
T.eq("observed owner replacement requires a new load before delegation", boot.standaloneRequirement(mission, soil), nil)
manager:loadSoilData()
T.eq("a fresh load through the actual registered owner can delegate again", boot.standaloneRequirement(mission, soil), "NONE")
masterPresent = true
manager:loadSoilData()
T.eq("a present unreadable Ledger master does not prevent the compatibility XML read", value, 40)
T.eq("a present unreadable Ledger master keeps the writer latched", manager.soilLoadState, "UNAVAILABLE")
T.eq("a present unreadable Ledger master cannot certify the XML winner", source(), nil)
xmlFound = false
local freshManager = setmetatable({ soilSystem = soil }, { __index = SoilFertilityManager })
ledger.register(freshManager)
freshManager:loadSoilData()
T.eq("a present unreadable Ledger master cannot masquerade as a new career", freshManager.soilLoadState, "UNAVAILABLE")
T.eq("a present unreadable Ledger master issues no new-career grant", source(), nil)
ledger.register(manager)
xmlFound = true

local moduleName, declared, observed = "Other_Companion", 1, 1
ledgerOwner.loadedVersion = 1
masterDocument = {
    getInt = function(_, key) if key == "RealisticFarming#saveVersion" then return 1 end return declared end,
    getNumOfElements = function() return observed end,
    getString = function() return moduleName end,
    delete = function() return true end,
}
manager:loadSoilData()
T.eq("a complete readable other-module master permits current XML", manager.soilLoadState, "VALID")
T.eq("other-module master does not mask valid XML winner evidence", source(), "XML")
moduleName = ledger.MODULE_ID
manager:loadSoilData()
T.eq("an unreported Soil module keeps the writer latched", manager.soilLoadState, "UNAVAILABLE")
T.eq("an unreported Soil module cannot certify XML authority", source(), nil)
moduleName, observed = "Other_Companion", 2
manager:loadSoilData()
T.eq("a master with undeclared module rows remains unresolved", manager.soilLoadState, "UNAVAILABLE")
observed = 1
local closeMaster = masterDocument.delete
masterDocument.delete = function() return false end
manager:loadSoilData()
T.eq("unverified Ledger master close does not grant the XML latch", manager.soilLoadState, "UNAVAILABLE")
masterDocument.delete = function()
    ledgerOwner.parsedData = {}
    return true
end
manager:loadSoilData()
T.eq("a displaced parsed Ledger roster cannot validate absence", manager.soilLoadState, "UNAVAILABLE")
masterDocument.delete = closeMaster
manager:loadSoilData()
T.eq("a newly verified retry of readable Ledger absence works", manager.soilLoadState, "VALID")
masterPresent, masterDocument, ledgerOwner.loadedVersion = false, nil, nil
XMLFile, fileExists = previousXmlAPI, ordinaryExists
ledger.delivered = false
manager:loadSoilData()
T.eq("ordinary XML behavior is preserved while Ledger is pending", value, 40)
T.eq("a pending Ledger cannot certify the XML winner", source(), nil)
T.eq("writer latch after: a pending Ledger cannot certify the XML winner", manager.soilLoadState, "PENDING_RETRY")

ledger.delivered, ledger.pendingState = true, {}
manager:loadSoilData()
T.eq("a malformed Ledger block preserves the ordinary load decision", applied, 2)
T.eq("a block without actual Soil cannot certify import", source(), nil)
T.eq("writer latch after: a block without actual Soil cannot certify import", manager.soilLoadState, "UNAVAILABLE")
ledger.active, ledger.pendingState = false, nil
xmlHandle = 0
manager:loadSoilData()
T.eq("unreadable XML cannot certify import", source(), nil)
T.eq("writer latch after: unreadable XML cannot certify import", manager.soilLoadState, "PENDING_RETRY")
xmlHandle, root = 2, false
manager:loadSoilData()
T.eq("XML without a Soil root cannot certify import", source(), nil)
T.eq("writer latch after: XML without a Soil root cannot certify import", manager.soilLoadState, "INVALID_CONFIRMED")

root = true
local loadXml, applyLedger = soil.loadFromXMLFile, soil.applySoilStateTable
soil.loadFromXMLFile = function() return 1 end
manager:loadSoilData()
T.eq("a no-op XML loader cannot certify its preexisting field table", source(), nil)
soil.loadFromXMLFile = function(self) self.fieldData = {}; return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData) end
manager:loadSoilData()
T.eq("the XML count must match the published roster", source(), nil)
soil.loadFromXMLFile = function(self) self.fieldData = {}; return 0, self.fieldData, boot.captureLegacyRoster(self.fieldData) end
manager:loadSoilData()
T.eq("an applied empty XML roster can be the legacy winner", source(), "XML")
T.eq("writer latch after: an applied empty XML roster can be the legacy winner", manager.soilLoadState, "VALID")
soil.loadFromXMLFile = function(self)
    local appliedFields = { [4] = {} }
    self.fieldData = { [4] = {} }
    return 1, appliedFields, boot.captureLegacyRoster(appliedFields)
end
manager:loadSoilData()
T.eq("XML proof does not borrow an equal roster installed during the loader", source(), nil)
soil.loadFromXMLFile = function(self)
    self.fieldData = { [4] = {} }
    error("injected XML parser failure")
end
local oldCloses = closes
local parsed = pcall(manager.loadSoilData, manager)
T.eq("the existing XML parser failure still reaches the loader caller", parsed, false)
T.eq("a parser failure still closes its XML handle", closes, oldCloses + 1)
T.eq("a partially populated XML roster produces no load winner", source(), nil)
T.eq("writer latch after: a partially populated XML roster produces no load winner", manager.soilLoadState, "UNAVAILABLE")
soil.loadFromXMLFile = loadXml
closeResult = false
manager:loadSoilData()
T.eq("an XML handle reporting failed close cannot certify its load", source(), nil)
T.eq("writer latch after: an XML handle reporting failed close cannot certify its load", manager.soilLoadState, "UNAVAILABLE")
closeResult = true
FieldSentry_API = { loadFromXMLFile = function() soil.fieldData = { [4] = {} } end }
manager:loadSoilData()
T.eq("another load callback cannot replace the applied XML roster and keep its proof", source(), nil)
T.eq("writer latch after: another load callback cannot replace the applied XML roster and keep its proof", manager.soilLoadState, "UNAVAILABLE")
local function replaceFieldId(rows)
    rows[4], rows[9] = nil, {}
end
local function replaceFieldRow(rows)
    rows[4] = {}
end
for _, mutation in ipairs({
    { label = "equal-count different IDs", apply = replaceFieldId },
    { label = "same-ID row substitution", apply = replaceFieldRow },
}) do
    FieldSentry_API = { loadFromXMLFile = function() mutation.apply(soil.fieldData) end }
    manager:loadSoilData()
    T.eq("XML refuses " .. mutation.label .. " before granting import", source(), nil)
end
FieldSentry_API = nil
manager:loadSoilData()
local xmlWinner, xmlCurrent = source()
T.eq("an unmodified XML load still grants import", xmlWinner, "XML")
local appliedRow = soil.fieldData[4]
replaceFieldId(soil.fieldData)
T.eq("XML refuses consumption after a later same-table ID swap", xmlCurrent(), false)
T.eq("ordinary legacy writing can still use verified file absence with a changed live roster",
    boot.claimLegacyDailyNutrients(mission, soil, 2, 2), true)
soil.fieldData[9], soil.fieldData[4] = nil, appliedRow
T.eq("putting the original XML row back cannot revive a retired grant", xmlCurrent(), false)

ledger.active, ledger.delivered = true, true
ledger.pendingState = { soil = { value = 70, fields = { [4] = {}, [5] = {} } } }
manager:loadSoilData()
T.eq("a partly applied Ledger roster cannot provide a save winner", source(), nil)
ledger.pendingState = { soil = { value = 70 } }
manager:loadSoilData()
T.eq("a Ledger scalar table without the roster cannot provide a save winner", source(), nil)
ledger.pendingState = original
soil.applySoilStateTable = function() return 1 end
manager:loadSoilData()
T.eq("a no-op Ledger loader cannot reuse the previous roster", source(), nil)
soil.applySoilStateTable = function(self)
    self.fieldData = {}
    return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData)
end
manager:loadSoilData()
T.eq("a matching Ledger result count alone cannot certify fewer loaded fields", source(), nil)
soil.applySoilStateTable = function(self)
    local appliedFields = { [4] = {} }
    self.fieldData = { [4] = {} }
    return 1, appliedFields, boot.captureLegacyRoster(appliedFields)
end
manager:loadSoilData()
T.eq("Ledger proof does not borrow an equal roster installed during the loader", source(), nil)
soil.applySoilStateTable = applyLedger
FieldSentry_API = { applyStateTable = function() soil.fieldData = { [4] = {} } end }
manager:loadSoilData()
T.eq("another load callback cannot replace the applied Ledger roster and keep its proof", source(), nil)
T.eq("writer latch after: another load callback cannot replace the applied Ledger roster and keep its proof", manager.soilLoadState, "UNAVAILABLE")
for _, mutation in ipairs({
    { label = "equal-count different IDs", apply = replaceFieldId },
    { label = "same-ID row substitution", apply = replaceFieldRow },
}) do
    FieldSentry_API = { applyStateTable = function() mutation.apply(soil.fieldData) end }
    manager:loadSoilData()
    T.eq("Ledger refuses applied " .. mutation.label .. " before granting import", source(), nil)
    FieldSentry_API = { applyStateTable = function() mutation.apply(original.soil.fields) end }
    manager:loadSoilData()
    T.eq("Ledger refuses source " .. mutation.label .. " before granting import", source(), nil)
    original.soil.fields = { [4] = {} }
end
FieldSentry_API = nil
ledger.pendingState = { soil = { fields = {} } }
soil.applySoilStateTable = function(self)
    self.fieldData = {}
    return 0, self.fieldData, boot.captureLegacyRoster(self.fieldData)
end
manager:loadSoilData()
T.eq("an applied empty Ledger roster can be the legacy winner", source(), "LEDGER")
T.eq("writer latch after: an applied empty Ledger roster can be the legacy winner", manager.soilLoadState, "VALID")
ledger.pendingState, soil.applySoilStateTable = original, applyLedger
manager:loadSoilData()
local verified, stillCurrent = source()
T.eq("a complete applied Ledger roster still returns its winner", verified, "LEDGER")
original.soil.fields = { [4] = {} }
T.eq("changing the nested Ledger roster invalidates even an equal-valued previously read source", source(), nil)
T.eq("the previous nested Ledger grant remains retired", stillCurrent and stillCurrent(), false)
manager:loadSoilData()
_, stillCurrent = source()
replaceFieldRow(soil.fieldData)
T.eq("Ledger refuses consumption after a later same-ID applied row substitution", stillCurrent(), false)
manager:loadSoilData()
_, stillCurrent = source()
replaceFieldId(original.soil.fields)
T.eq("Ledger refuses consumption after a later same-table source ID swap", stillCurrent(), false)
original.soil.fields = { [4] = {} }
T.eq("restoring the source IDs does not revive the retired Ledger grant", stillCurrent(), false)
local replacement = { loadFromXMLFile = loadXml, applySoilStateTable = applyLedger }
local schema = manager._readSoilXMLSchemaMarker
manager._readSoilXMLSchemaMarker = function()
    manager.soilSystem = replacement
    return true
end
manager:loadSoilData()
T.eq("Ledger data applied to a replacement system cannot certify the original system", source(), nil)
T.eq("writer latch after: Ledger data applied to a replacement system cannot certify the original system", manager.soilLoadState, "UNAVAILABLE")
manager.soilSystem, manager._readSoilXMLSchemaMarker = soil, schema
ledger.active, ledger.pendingState = false, nil
local hasRoot = hasXMLProperty
hasXMLProperty = function(handle, key)
    manager.soilSystem = replacement
    return hasRoot(handle, key)
end
manager:loadSoilData()
T.eq("an XML probe cannot redirect the loaded roster to another system and certify the original", source(), nil)
manager.soilSystem, hasXMLProperty = soil, hasRoot

xmlFound = false
manager:loadSoilData()
T.eq("disappearance of an observed original retains the write latch", manager.soilLoadState, "UNAVAILABLE")
T.eq("disappearance of an observed original cannot grant a fresh migration", source(), nil)
xmlFound = true
manager:loadSoilData()
T.eq("a verified retry of the original clears the latch", manager.soilLoadState, "VALID")

do
    local previousMission, previousManager, previousOwner = g_currentMission, g_SoilFertilityManager, SoilNativeSave.current
    local exists, int, float = fileExists, getXMLInt, getXMLFloat
    local previousEvent, previousBroadcast = SoilFieldUpdateEvent, SoilNetworkEvents_BroadcastFieldUpdate
    FieldSentry_API = actualFieldSentry
    for _, mode in ipairs({ "OWN", "JOINED" }) do
        local career = { missionInfo = { savegameDirectory = "legacy-winner" },
            missionDynamicInfo = { isMultiplayer = true } }
        if mode == "JOINED" then
            career.stockGuard = { getCapabilities = function() return { nativeMaterialSave = 1 } end,
                registerNativeSaveParticipant = function() return true end }
        end
        g_currentMission = career
        local owner = SoilNativeSave.new(career)
        owner:activate()
        local controller = { onSaveStartComplete = function() end, onSaveComplete = function() end }
        T.eq("retro fixture installs the " .. mode .. " owner", owner:installForMission({ SavegameController = controller }), mode)
        local row = { nitrogen = 50, phosphorus = 40, potassium = 45 }
        local legacy = { loadFromXMLFile = function(self)
            self.fieldData = { [4] = row }
            return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData)
        end, applyRetroactiveDrain = SoilFertilitySystem.applyRetroactiveDrain,
            notifyRetroactiveDrain = SoilFertilitySystem.notifyRetroactiveDrain }
        local loaded = setmetatable({ soilSystem = legacy }, { __index = SoilFertilityManager })
        g_SoilFertilityManager = loaded
        local values = { ["soilData.fieldSentry#version"] = 2, ["soilData.fieldSentry#count"] = 1,
            ["soilData.fieldSentry.field(0)#id"] = 4, ["soilData.fieldSentry.field(0)#retroSeq"] = 5 }
        getXMLInt = function(_, key) return values[key] end
        getXMLFloat = function(_, key)
            if key == "soilData.fieldSentry.field(0)#retroLiters" then return 1000 end
        end
        local broadcasts = 0
        SoilFieldUpdateEvent = {}
        SoilNetworkEvents_BroadcastFieldUpdate = function(id, sent)
            broadcasts = broadcasts + 1
            T.eq("only the elected legacy writer broadcasts " .. mode, loaded.soilLoadState, "VALID")
            T.eq("the broadcast carries the applied row " .. mode, sent, row)
            local saved = {}
            FieldSentry_API.saveToXMLFile(saved, "fieldSentry")
            T.eq("reentrant serialization sees the deducted row " .. mode, row.nitrogen, 48)
            T.eq("reentrant serialization sees the matching receipt " .. mode,
                saved["fieldSentry.field(0)#lastContractSeq"], 5)
            T.eq("reentrant serialization cannot save the applied contract as pending " .. mode,
                saved["fieldSentry.field(0)#retroSeq"], nil)
            if loaded.soilLoadState == "VALID" and broadcasts == 1 then error("modeled notification failure") end
        end
        loaded:loadSoilData()
        local f = FieldSentry_Core.FieldState[4]
        T.eq("loaded " .. mode .. " catches up the saved contract after election", row.nitrogen, 48)
        T.eq("an applied drain remains acknowledged after a failed broadcast " .. mode, f.lastContractSeq, 5)
        T.eq("the loaded drain clears its own pending record " .. mode, f.pendingRetro, nil)
        T.eq("the loaded drain broadcasts once " .. mode, broadcasts, 1)
        local seal = "legacy-winner/soilFineGridSeal.xml"
        loaded.scalarSnapshot = { state = "STAGED" }
        fileExists = function(path)
            if path == seal then loaded.scalarSnapshot.state = "UNVERIFIED" end
            return exists(path)
        end
        T.eq("late save-authority loss holds the next contract " .. mode,
            select(2, FieldSentry_API.applyRetroactiveHarvest(4, 1000, "wheat", 6)), "held")
        T.eq("authority loss leaves the legacy field unchanged " .. mode, row.nitrogen, 48)
        local oldFruit = g_fruitTypeManager
        g_fruitTypeManager = { getFruitTypeByIndex = function() return { name = "GRASS" } end }
        legacy.settings = { enabled = true, nutrientCycles = true, difficulty = "realistic" }
        legacy.getOrCreateField = function(self, id) return self.fieldData[id] end
        local mow = SoilFertilitySystem.onMow
        loaded.scalarSnapshot.state = "STAGED"
        T.eq("late save-authority loss also holds mowing before its cap " .. mode, mow(legacy, 4, 1, 0.25), false)
        T.eq("refused mowing leaves the daily area cap unspent " .. mode, legacy._mowAreaToday, nil)
        T.eq("refused mowing leaves the nitrogen unchanged " .. mode, row.nitrogen, 48)
        fileExists = exists
        loaded.scalarSnapshot.state = "STAGED"
        mow(legacy, 4, 1, 0.25)
        local afterMow = row.nitrogen
        T.ok("the elected legacy mower still depletes nitrogen " .. mode, afterMow < 48)
        T.eq("the accepted cut charges its actual area " .. mode, legacy._mowAreaToday[4].used, 0.25)
        loaded.scalarSnapshot.state = "STAGED"
        fileExists = function(path) return path == seal or exists(path) end
        T.eq("a fine seal blocks the coarse writer even with no installed grid " .. mode,
            select(2, FieldSentry_API.applyRetroactiveHarvest(4, 1000, "wheat", 6)), "held")
        T.eq("a fine seal also holds mowing without a live fine grid " .. mode, mow(legacy, 4, 1, 0.25), false)
        T.eq("held mowing preserves the accepted cap " .. mode, legacy._mowAreaToday[4].used, 0.25)
        T.eq("a held fine career keeps the legacy field unchanged " .. mode, row.nitrogen, afterMow)
        T.eq("a held fine career sends no additional notification " .. mode, broadcasts, 1)
        T.eq("held contracts do not advance the receipt " .. mode, f.lastContractSeq, 5)
        fileExists = exists
        g_fruitTypeManager = oldFruit
        owner:close()
    end
    g_currentMission, g_SoilFertilityManager, SoilNativeSave.current = previousMission, previousManager, previousOwner
    getXMLInt, getXMLFloat = int, float
    SoilFieldUpdateEvent, SoilNetworkEvents_BroadcastFieldUpdate = previousEvent, previousBroadcast
    FieldSentry_API.reset()
    FieldSentry_API = nil
end

hasXMLProperty = nil
manager:loadSoilData()
T.eq("a missing root API cannot confirm the original is invalid", manager.soilLoadState, "UNAVAILABLE")
hasXMLProperty = function() error("injected root probe failure") end
manager:loadSoilData()
T.eq("a throwing root API cannot confirm the original is invalid", manager.soilLoadState, "UNAVAILABLE")
hasXMLProperty = hasRoot

ledger.active, ledger.delivered, ledger.pendingState = true, true, original
local originalInfoLog = SoilLogger.info
SoilLogger.info = function(format, ...)
    if format:find("Applied the StateLedger Soil candidate", 1, true) then replaceFieldId(original.soil.fields) end
    return originalInfoLog(format, ...)
end
manager:loadSoilData()
T.eq("a final Ledger callback cannot change the source roster and release the latch", manager.soilLoadState, "UNAVAILABLE")
T.eq("a final Ledger callback cannot change the source roster and grant migration", source(), nil)
SoilLogger.info, original.soil.fields = originalInfoLog, { [4] = {} }
manager:loadSoilData()
T.eq("a restored and verified Ledger source releases the write latch", manager.soilLoadState, "VALID")
ledger.active, ledger.pendingState = false, nil

local originalDelete, originalInfo = delete, mission.missionInfo
local currentDuringLoad, recursiveState
delete = function(handle)
    currentDuringLoad = manager.soilLoadState
    delete = originalDelete
    manager:loadSoilData()
    recursiveState = manager.soilLoadState
    mission.missionInfo = { savegameDirectory = originalInfo.savegameDirectory }
    return originalDelete(handle)
end
manager:loadSoilData()
T.eq("writes are latched during the final load callback", currentDuringLoad, "PENDING_RETRY")
T.eq("a recursive load cannot replace the in-progress latch", recursiveState, "PENDING_RETRY")
T.eq("same-path mission-info replacement refuses loaded authority", manager.soilLoadState, "UNAVAILABLE")
mission.missionInfo, delete = originalInfo, originalDelete

local beforeExtensionCloses = closes
FieldSentry_API = { loadFromXMLFile = function() error("injected extension failure") end }
T.eq("the original extension error still reaches the load caller", pcall(manager.loadSoilData, manager), false)
T.eq("a throwing extension still closes the owned handle once", closes, beforeExtensionCloses + 1)
T.eq("extension failure keeps writes latched", manager.soilLoadState, "UNAVAILABLE")
FieldSentry_API = nil
manager:loadSoilData()
T.eq("a valid retry after extension failure clears the latch", manager.soilLoadState, "VALID")

manager = setmetatable({ soilSystem = soil }, { __index = SoilFertilityManager })
local originalExists = fileExists
fileExists = function() return nil end
manager:loadSoilData()
T.eq("unavailable presence is not proof of a first career", manager.soilLoadState, "UNAVAILABLE")
fileExists = originalExists
xmlFound = false
local noBlockReads = 0
CD15Save = { noteLoadedHeader = function() xmlFound = true; noBlockReads = noBlockReads + 1 end }
manager:loadSoilData()
T.eq("the ordinary empty-header callback still runs", noBlockReads, 1)
T.eq("a file arriving during that callback withholds the empty-career latch", manager.soilLoadState, "UNAVAILABLE")
T.eq("a late-arriving file withholds the empty-career migration", source(), nil)
CD15Save = nil
manager = setmetatable({ soilSystem = soil }, { __index = SoilFertilityManager })
xmlFound = false
manager:loadSoilData()
T.eq("an explicitly absent legacy XML can use the new-career path", source(), "NEW")
T.eq("a genuinely empty new career releases the scalar write latch", manager.soilLoadState, "NONE")
T.eq("verified absence elects NEW separately from the loader state", manager.soilLoadWinner, "NEW")
local alternative = SoilNativeSave.new(mission)
alternative:activate()
T.eq("a different save owner cannot reuse that boot grant", source(), nil)
boundary:activate()
T.eq("restoring a displaced boundary cannot reuse its boot grant", source(), nil)


-- The StockGuard-owned stage can inspect the already checked original but
-- cannot acquire Soil's OWN stage lease.
do
    local oldExists, oldHas, oldDelete, oldLoad = fileExists, hasXMLProperty, delete, loadXMLFile
    local info, originalStock = mission.missionInfo, mission.stockGuard
    local oldBoundary = SoilNativeSave.current
    local oldMissionLedger, oldGlobalLedger = mission.stateLedger, g_stateLedger
    mission.stateLedger, g_stateLedger = nil, nil
    local stockGuard = {
        getCapabilities = function() return { nativeMaterialSave = 1 } end,
        registerNativeSaveParticipant = function() return true end,
        unregisterNativeSaveParticipant = function() return true end,
    }
    mission.stockGuard = stockGuard
    local joinedBoundary = SoilNativeSave.new(mission)
    joinedBoundary:activate()
    local groundSpec = {
        beginAttempt = function() end, freezeAfterCareerXML = function() end, finishAttempt = function() end,
    }
    T.eq("the JOINED original fixture registers its Soil ground participant",
        joinedBoundary:register("soilGroundCondition", groundSpec), true)
    T.eq("the JOINED original fixture uses the real StockGuard boundary election",
        joinedBoundary:installForMission({}), "JOINED")
    local joinedSoil = {
        fieldData = {},
        loadFromXMLFile = function(self)
            self.fieldData = {}
            return 0, self.fieldData, boot.captureLegacyRoster(self.fieldData)
        end,
    }
    local joinedManager = setmetatable({ soilSystem = joinedSoil }, { __index = SoilFertilityManager })
    local original = info.savegameDirectory
    local scalarFile, fineFile, sealFile = original .. "/soilData.xml", original .. "/soilFineGrid.xml",
        original .. "/soilFineGridSeal.xml"
    local files, opens = {}, 0
    local embedded, stamp, unreadable, closeDrift = false, false, false, false
    fileExists = function(path) return files[path] == true end
    loadXMLFile = function(_, path)
        T.eq("joined observation reads the original XML, never the redirected destination", path, scalarFile)
        opens = opens + 1
        return unreadable and 0 or 2
    end
    hasXMLProperty = function(_, path)
        if path == "soilData" then return true end
        if path == "soilData.fineCheckpoint" then return embedded end
        if path == "soilData.snapshot" then return stamp end
        return false
    end
    delete = function()
        if closeDrift then mission.stockGuard = {} end
        return true
    end
    joinedManager:loadSoilData()
    T.eq("a checked empty original elects NEW", joinedManager.soilLoadWinner, "NEW")
    info.savegameDirectory = "external-owned-stage"
    local function assertJoined(expected, case)
        local need, reason = boot.standaloneRequirement(mission, joinedSoil)
        T.eq(case .. " does not grant OWN stage authority", need, nil)
        T.eq(case .. " gives the matching read-only disposition", reason, expected)
    end
    local verified, unavailable = "BUNDLE_JOINED_ORIGINAL_LEGACY_ONLY", "BUNDLE_JOINED_ORIGINAL_UNVERIFIED"
    assertJoined(verified, "the positively empty original")
    T.eq("the new-career observation opens no XML file", opens, 0)
    files[fineFile] = true
    assertJoined(unavailable, "a late fine payload")
    files[fineFile], files[sealFile] = nil, true
    assertJoined(unavailable, "a late fine seal")
    files[fineFile] = true
    assertJoined(unavailable, "a complete late fine pair")
    files[fineFile], files[sealFile], files[scalarFile] = nil, nil, true
    assertJoined(unavailable, "a new scalar file after the EMPTY election")
    files[scalarFile] = nil
    local originalSoil, originalManager = joinedSoil, joinedManager
    for _, companion in ipairs({ "soilDisease.xml", "soilGroundConditionCompletion.xml" }) do
        info.savegameDirectory = original
        joinedSoil = { fieldData = {}, loadFromXMLFile = originalSoil.loadFromXMLFile }
        joinedManager = setmetatable({ soilSystem = joinedSoil }, { __index = SoilFertilityManager })
        joinedManager:loadSoilData()
        info.savegameDirectory = "external-owned-stage"
        assertJoined(verified, "prior to late " .. companion)
        files[original .. "/" .. companion] = true
        assertJoined(unavailable, "later " .. companion)
        files[original .. "/" .. companion] = nil
        assertJoined(unavailable, "after removing already observed " .. companion)
        info.savegameDirectory = original
        joinedManager:loadSoilData()
        T.eq("later " .. companion .. " also prevents a NEW election on reload", joinedManager.soilLoadWinner, nil)
    end
    joinedSoil, joinedManager = originalSoil, originalManager
    files[scalarFile], files[original .. "/soilDisease.xml"] = true, true
    info.savegameDirectory = original
    joinedManager:loadSoilData()
    T.eq("a checked legacy original elects XML", joinedManager.soilLoadWinner, "XML")
    info.savegameDirectory = "external-owned-stage"
    assertJoined(verified, "the positively legacy original can have CD15 evidence")
    files[original .. "/soilDisease.xml"] = nil
    local replacementStockGuard = {
        getCapabilities = stockGuard.getCapabilities,
        registerNativeSaveParticipant = stockGuard.registerNativeSaveParticipant,
        unregisterNativeSaveParticipant = stockGuard.unregisterNativeSaveParticipant,
    }
    mission.stockGuard = replacementStockGuard
    assertJoined(unavailable, "a fresh public handle without owning boundary registration before entry")
    mission.stockGuard = stockGuard
    assertJoined(verified, "the real original StockGuard owner remains registered")
    embedded = true
    assertJoined(unavailable, "a later embedded checkpoint on the original path")
    embedded, stamp = false, true
    assertJoined(unavailable, "a later scalar stamp on the original path")
    stamp, unreadable = false, true
    assertJoined(unavailable, "an unreadable original")
    unreadable, closeDrift = false, true
    assertJoined(unavailable, "StockGuard owner drift during original XML close")
    mission.stockGuard, closeDrift = stockGuard, false
    assertJoined(verified, "a fresh observation of the restored original")

    info.savegameDirectory = original
    joinedBoundary:close()
    mission.stockGuard = replacementStockGuard
    local fresh = SoilNativeSave.new(mission)
    fresh:activate()
    T.eq("the new boundary registers on StockGuard B", fresh:register("soilGroundCondition", groundSpec), true)
    T.eq("the genuine new StockGuard B boundary joins", fresh:installForMission({}), "JOINED")
    joinedManager:loadSoilData()
    info.savegameDirectory = "external-owned-stage"
    assertJoined(verified, "a real legacy boot under newly registered StockGuard B")
    info.savegameDirectory = original
    fresh:close()
    mission.stockGuard = originalStock
    mission.stateLedger, g_stateLedger = oldMissionLedger, oldGlobalLedger
    SoilNativeSave.current = oldBoundary
    fileExists, hasXMLProperty, delete, loadXMLFile = oldExists, oldHas, oldDelete, oldLoad
end

-- A scalar file omitted by an earlier save cannot turn remaining Soil
-- evidence into a clean first career.
do
    local previousExists, originalDisease = fileExists, CD15Save
    local path = mission.missionInfo.savegameDirectory
    local suffix, unknown = nil, false
    fileExists = function(name)
        if suffix ~= nil and name == path .. "/" .. suffix then
            if unknown then return nil end
            return true
        end
        return false
    end
    local function newManager()
        return setmetatable({ soilSystem = { fieldData = {} } }, { __index = SoilFertilityManager })
    end
    for _, filename in ipairs({
        "soilFineGrid.xml", "soilFineGridSeal.xml", "soilDisease.xml", "soilGroundConditionCompletion.xml",
    }) do
        local unqualified = newManager()
        suffix = filename
        unqualified:loadSoilData()
        T.eq(filename .. " fences an omitted scalar original", unqualified.soilLoadState, "UNAVAILABLE")
        T.eq(filename .. " yields no first migration grant",
            boot.legacyLoadSource(mission, unqualified.soilSystem, boundary), nil)
        suffix = nil
        unqualified:loadSoilData()
        T.eq(filename .. " already observed cannot be forgotten after disappearance", unqualified.soilLoadState, "UNAVAILABLE")
    end
    local uncertain = newManager()
    suffix, unknown = "soilFineGridSeal.xml", true
    uncertain:loadSoilData()
    T.eq("unreadable companion presence refuses a first career", uncertain.soilLoadState, "UNAVAILABLE")
    suffix, unknown = nil, false
    uncertain:loadSoilData()
    T.eq("a refreshed absence proof can retry without prior positive evidence", uncertain.soilLoadWinner, "NEW")
    local oldFine = SoilFineGridSave
    SoilFineGridSave = nil
    for _, file in ipairs({ "soilFineGrid.xml", "soilFineGridSeal.xml" }) do
        suffix = file
        local olderPackage = newManager()
        olderPackage:loadSoilData()
        T.eq("without the FineGrid module " .. file .. " still fences NEW", olderPackage.soilLoadState, "UNAVAILABLE")
        T.eq("without the FineGrid module " .. file .. " elects no winner", olderPackage.soilLoadWinner, nil)
    end
    suffix, unknown = "soilFineGridSeal.xml", true
    local unknownSeal = newManager()
    unknownSeal:loadSoilData()
    T.eq("an unreadable fine seal still fences NEW without the FineGrid module", unknownSeal.soilLoadState, "UNAVAILABLE")
    suffix, unknown = nil, false
    unknownSeal:loadSoilData()
    T.eq("positively empty older package remains a valid new career", unknownSeal.soilLoadWinner, "NEW")
    SoilFineGridSave = oldFine
    local heldFromInstall = newManager()
    CD15Save = {
        current = { mission = mission, loadedDir = path, evidenceAtInstall = true },
        noteLoadedHeader = function() end,
    }
    heldFromInstall:loadSoilData()
    T.eq("a real install observation survives disappearance before scalar load", heldFromInstall.soilLoadState, "UNAVAILABLE")
    CD15Save, fileExists = originalDisease, previousExists
end

-- Drive the actual retained decoder and manager together. A readable root is
-- insufficient if the parser met an incomplete row before the true end.
do
    local xmlSource = setmetatable({ fieldData = {}, herbicideAppliedDay = {},
        insecticideAppliedDay = {}, fungicideAppliedDay = {} }, { __index = SoilFertilitySystem })
    local xmlManager = setmetatable({ soilSystem = xmlSource }, { __index = SoilFertilityManager })
    local reopened = SoilNativeSave.new(mission)
    reopened:activate()
    local document, nodes, unknownEnd
    local function scalar(xml, key) return xml[key] end
    getXMLString, getXMLInt, getXMLFloat, getXMLBool = scalar, scalar, scalar, scalar
    xmlFound, root = true, true
    loadXMLFile = function() return document end
    hasXMLProperty = function(_, key)
        if unknownEnd == key then return nil end
        return nodes[key] == true or document[key] ~= nil
    end
    local function parse(case, input, existingNodes, expected, loaded, first, declared, unavailableNode)
        document, nodes = input, { soilData = true }
        unknownEnd = unavailableNode
        document["soilData#fieldCount"] = declared
        for _, index in ipairs(existingNodes) do nodes["soilData.field(" .. index .. ")"] = true end
        xmlManager:loadSoilData()
        local seen = 0
        for _ in pairs(xmlSource.fieldData) do seen = seen + 1 end
        T.eq(case .. " retains the ordinary decoded prefix", seen, loaded)
        if first ~= nil then T.eq(case .. " retains the first decoded load value", xmlSource.fieldData[4].nitrogen, first) end
        T.eq(case .. " has the expected writer disposition", xmlManager.soilLoadState, expected and "VALID" or "UNAVAILABLE")
        local wanted
        if expected then wanted = "XML" end
        T.eq(case .. " publishes only the confirmed scalar winner", xmlManager.soilLoadWinner, wanted)
        T.eq(case .. " requires a complete roster for the fine migration grant",
            SoilFineGridSave.legacyLoadSource(mission, xmlSource, reopened), wanted)
    end
    parse("present malformed first row followed by a valid row",
        { ["soilData.field(0)#nitrogen"] = 23, ["soilData.field(1)#id"] = 7 }, { 0, 1 }, false, 0)
    parse("present malformed middle row followed by a valid row",
        { ["soilData.field(0)#id"] = 4, ["soilData.field(0)#nitrogen"] = 61,
          ["soilData.field(1)#nitrogen"] = 23, ["soilData.field(2)#id"] = 7 }, { 0, 1, 2 }, false, 1, 61)
    parse("unavailable terminal presence", {}, {}, false, 0, nil, nil, "soilData.field(0)")
    parse("truly empty legacy root", {}, {}, true, 0)
    parse("complete legacy root without a declared count",
        { ["soilData.field(0)#id"] = 4, ["soilData.field(0)#nitrogen"] = 61,
          ["soilData.field(1)#id"] = 7 }, { 0, 1 }, true, 2, 61)
    parse("missing declared row despite terminal absence",
        { ["soilData.field(0)#id"] = 4 }, { 0 }, false, 1, nil, 2)
    parse("present but malformed declared count",
        { ["soilData.field(0)#id"] = 4 }, { 0 }, false, 1, nil, "invalid")
    parse("complete root matching the declared count",
        { ["soilData.field(0)#id"] = 4 }, { 0 }, true, 1, nil, 1)
    for _, id in ipairs({ 0, -3 }) do
        parse("invalid legacy ID " .. id .. " without declared count",
            { ["soilData.field(0)#id"] = id }, { 0 }, false, 1)
        parse("invalid legacy ID " .. id .. " with matching declared count",
            { ["soilData.field(0)#id"] = id }, { 0 }, false, 1, nil, 1)
    end
    parse("valid prefix with an invalid last ID",
        { ["soilData.field(0)#id"] = 4, ["soilData.field(0)#nitrogen"] = 61,
          ["soilData.field(1)#id"] = -3 }, { 0, 1 }, false, 2, 61, 2)
    parse("distinct row indices with a duplicate field ID",
        { ["soilData.field(0)#id"] = 4, ["soilData.field(1)#id"] = 4 }, { 0, 1 }, false, 1, nil, 2)
    mission.stateLedger = nil
    parse("readable legacy after failed roster", {}, {}, true, 0)
    T.eq("known legacy without required fine files can retain scalar-only persistence",
        SoilFineGridSave.standaloneRequirement(mission, xmlSource), "NONE")
    local path = mission.missionInfo.savegameDirectory
    mission.missionInfo.savegameDirectory = "foreign-career"
    T.eq("an unowned redirected XML destination cannot borrow the legacy absence grant",
        SoilFineGridSave.standaloneRequirement(mission, xmlSource), nil)
    mission.missionInfo.savegameDirectory = path
    mission.stateLedger = {}
    T.eq("a newly encountered Ledger pointer does not elect a joined owner",
        SoilFineGridSave.standaloneRequirement(mission, xmlSource), nil)
    mission.stateLedger = nil
    xmlManager:loadSoilData()
    local wasFile = fileExists
    fileExists = function(path) return path:match("/soilFineGrid.xml$") ~= nil or wasFile(path) end
    T.eq("a newly present fine payload does not grant scalar-only save",
        SoilFineGridSave.standaloneRequirement(mission, xmlSource), nil)
    fileExists = wasFile
    for _, section in ipairs({ "soilData.snapshot", "soilData.fineCheckpoint" }) do
        local originalFields = xmlSource.fieldData
        document, nodes = {}, { soilData = true, [section] = true, ["soilData.field(0)"] = true }
        document["soilData.field(0)#id"] = 7
        xmlManager:loadSoilData()
        T.eq(section .. " without paired authentication withholds scalar winner", xmlManager.soilLoadWinner, nil)
        T.eq(section .. " without paired authentication is unavailable", xmlManager.soilLoadState, "UNAVAILABLE")
        T.eq(section .. " cannot replace the original live rows", xmlSource.fieldData, originalFields)
        T.eq(section .. " cannot authorize a scalar-only write",
            SoilFineGridSave.standaloneRequirement(mission, xmlSource), nil)
        local ordinaryProbe = hasXMLProperty
        local auxiliaryReads = 0
        FieldSentry_API = { loadFromXMLFile = function() auxiliaryReads = auxiliaryReads + 1 end }
        hasXMLProperty = function(handle, key)
            if key == "soilData" then error("root inspection failed independently of readable children") end
            return ordinaryProbe(handle, key)
        end
        xmlManager:loadSoilData()
        T.eq(section .. " preserves live fields on a throwing root presence read", xmlSource.fieldData, originalFields)
        T.eq(section .. " reaches no auxiliary reader on a throwing root presence read", auxiliaryReads, 0)
        T.eq(section .. " reports no scalar winner on a throwing root presence read", xmlManager.soilLoadWinner, nil)
        FieldSentry_API, hasXMLProperty = nil, ordinaryProbe
    end
    do
        local previousCount = getXMLNumOfElements
        local originalBroadcast, oldDynamic = SoilFertilitySystem.broadcastAllFieldData, mission.missionDynamicInfo
        local broadcast = 0
        SoilFertilitySystem.broadcastAllFieldData = function() broadcast = broadcast + 1 end
        mission.missionDynamicInfo = { isMultiplayer = true }
        getXMLNumOfElements = function(_, key)
            local count = 0
            for node in pairs(nodes) do
                if key == "soilData.field" and node:match("^soilData%.field%(%d+%)$") then count = count + 1 end
            end
            return count
        end
        local originalFields, originalDays, planted = xmlSource.fieldData, xmlSource.herbicideAppliedDay, 12
        xmlSource.lastUpdateMonotonicDay = planted
        xmlSource.frozenGround = FrozenGround.new()
        local originalFreeze = xmlSource.frozenGround
        local previousManager = g_SoilFertilityManager
        local organic = OrganicCertification.new(xmlSource)
        local originalFractions = { [1] = { [2] = { frac = 0.8, total = 50 } } }
        organic.organicFraction = originalFractions
        g_SoilFertilityManager = { soilSystem = xmlSource, organic = organic }
        local function decode(input, indices)
            document, nodes = input, { soilData = true }
            for _, index in ipairs(indices) do nodes["soilData.field(" .. index .. ")"] = true end
            return xmlSource:decodeStandaloneScalarXML(document)
        end
        FieldSentry_API, CD15Save = actualFieldSentry, actualDiseaseSave
        FieldSentry_API.reset()
        FieldSentry_API.setFieldManual(4, true)
        local oldFlush = FieldSentry_API.flushPendingRetro
        local flushes = 0
        FieldSentry_API.flushPendingRetro = function() flushes = flushes + 1 end
        local priorDiseaseHeader = { schema = 1, status = "QUARANTINED", reason = "prior-session" }
        local diseaseOwner = CD15Save.new(mission)
        diseaseOwner.loadedHeader = priorDiseaseHeader
        CD15Save.current = diseaseOwner
        local decoded = decode({
            ["soilData.extensions.cd15Disease#schema"] = 1,
            ["soilData.extensions.cd15Disease#status"] = "SAVED",
            ["soilData.extensions.cd15Disease#attemptId"] = 45,
            ["soilData.extensions.cd15Disease.images#count"] = 1,
            ["soilData.extensions.cd15Disease.images.image(0)#file"] = "densityMap_fruits.gdm",
            ["soilData.fieldSentry#version"] = 2, ["soilData.fieldSentry#count"] = 1,
            ["soilData.fieldSentry.field(0)#id"] = 8, ["soilData.fieldSentry.field(0)#meadow"] = 1,
            ["soilData.fieldSentry.field(0)#retroSeq"] = 11, ["soilData.fieldSentry.field(0)#retroLiters"] = 212,
            ["soilData.fieldSentry.field(0)#retroFruit"] = "WHEAT",
            ["soilData.growthCredit#count"] = 1, ["soilData.growthCredit.farmland(0)#id"] = 2,
            ["soilData.growthCredit.farmland(0)#lastDay"] = 21,
            ["soilData.growthBlock#count"] = 1, ["soilData.growthBlock#captureGeneration"] = 17,
            ["soilData.growthBlock.farmland(0)#id"] = 3, ["soilData.growthBlock.farmland(0)#active"] = 1,
            ["soilData.zoneYield#schema"] = 1,
            ["soilData.zoneYield#fallbackCount"] = 1, ["soilData.zoneYield.fallback(0)#key"] = "wheat",
            ["soilData.zoneYield.fallback(0)#scalar"] = 0.85,
            ["soilData.zoneYield#receiptCount"] = 1, ["soilData.zoneYield.receipt(0)#farmlandId"] = 3,
            ["soilData.zoneYield.receipt(0)#fruit"] = 1, ["soilData.zoneYield.receipt(0)#polygon"] = "parcel",
            ["soilData.zoneYield.receipt(0)#ownerHash"] = "owner",
            ["soilData#lastSeenVersion"] = "2.6.1",
            ["soilData#fieldCount"] = 1, ["soilData.field(0)#id"] = 8, ["soilData.field(0)#nitrogen"] = 34,
            ["soilData.field(0)#herbicideAppliedDay"] = 13, ["soilData#lastUpdateMonotonicDay"] = 45,
            ["soilData#groundFrozen"] = 1, ["soilData#groundColdDays"] = 6,
            ["soilData.organicFraction(0)#farmId"] = 1, ["soilData.organicFraction(0)#fillTypeIndex"] = 2,
            ["soilData.organicFraction(0)#frac"] = 0.35, ["soilData.organicFraction(0)#total"] = 300,
            ["soilData.field(0)#organicState"] = "certified", ["soilData.field(0)#organicCertifiedDay"] = 9,
        }, { 0 })
        T.eq("the standalone decoder returns the real scalar field values", decoded and decoded.fieldData[8].nitrogen, 34)
        T.eq("the detached scalar candidate retains its day", decoded and decoded.lastUpdateMonotonicDay, 45)
        T.eq("the detached scalar candidate retains the independently applied chemical state", decoded and decoded.herbicideAppliedDay[8], 13)
        T.eq("the detached candidate preserves frozen streak state", decoded and decoded.frozenGround.coldDays, 6)
        T.eq("the detached field retains certification without invoking the live loader",
            decoded and decoded.fieldData[8].organic.state, "certified")
        T.eq("the detached field retains certification day", decoded and decoded.fieldData[8].organic.certifiedDay, 9)
        local fieldIntent = decoded and decoded.fieldSentry and decoded.fieldSentry[1]
        T.eq("detached FieldSentry knows its saved field", fieldIntent and fieldIntent.id, 8)
        T.eq("detached FieldSentry knows its meadow intent", fieldIntent and fieldIntent.meadow, true)
        T.eq("detached FieldSentry carries pending catch-up", fieldIntent and fieldIntent.retroSeq, 11)
        T.eq("detached FieldSentry carries the pending volume", fieldIntent and fieldIntent.retroLiters, 212)
        T.eq("detached FieldSentry carries the pending fruit", fieldIntent and fieldIntent.retroFruit, "WHEAT")
        T.eq("detached growth credit carries its farmland day", decoded and decoded.growthCredit
            and decoded.growthCredit.farmlands[2].lastAccruedMonotonicDay, 21)
        T.eq("detached growth block carries its capture generation", decoded and decoded.growthBlock
            and decoded.growthBlock.captureGeneration, 17)
        T.eq("detached growth block preserves the active marker", decoded and decoded.growthBlock
            and decoded.growthBlock.farmlands[3].active, true)
        T.eq("detached zone yield carries its fallback", decoded and decoded.zoneYield
            and decoded.zoneYield.fallbacks.wheat.scalar, 0.85)
        T.eq("detached zone yield carries its receipt attribution", decoded and decoded.zoneYield
            and decoded.zoneYield.farmlands[ZoneYield.receiptKey(3, "parcel", 1)].carrierOwnershipHash, "owner")
        T.eq("detached document keeps its UI preference", decoded and decoded.lastSeenVersion, "2.6.1")
        T.eq("detached disease header holds the saved attempt", decoded and decoded.cd15Disease
            and decoded.cd15Disease.attemptId, 45)
        T.eq("detached disease header holds the reported native image", decoded and decoded.cd15Disease
            and decoded.cd15Disease.images[1], "densityMap_fruits.gdm")
        T.eq("detached disease header never replaces the live header", diseaseOwner.loadedHeader, priorDiseaseHeader)
        T.eq("detached disease header never grants a restore decision", diseaseOwner.loadedSeen, false)
        T.eq("no detached decode flushes pending crop effects", flushes, 0)
        T.ok("detached decode preserves previous FieldSentry intent", FieldSentry_API.isFieldManual(4))
        T.eq("detached decode does not enable the loaded meadow", FieldSentry_API.isFieldMeadow(8), false)
        local candidateFarm = decoded and decoded.organicFractions and decoded.organicFractions[1]
        local candidatePremium = candidateFarm and candidateFarm[2]
        local function livePremium()
            local farm = organic.organicFraction[1]
            return farm and farm[2] or {}
        end
        T.eq("the imported premium fraction belongs to the candidate", candidatePremium and candidatePremium.frac, 0.35)
        T.eq("the imported premium volume belongs to the candidate", candidatePremium and candidatePremium.total, 300)
        T.eq("successful decode preserves live premium ledger identity", organic.organicFraction, originalFractions)
        T.eq("successful decode preserves live premium fraction", livePremium().frac, 0.8)
        T.eq("successful decode preserves live premium volume", livePremium().total, 50)
        T.eq("the actual live field system remains unchanged", xmlSource.fieldData, originalFields)
        T.eq("the actual live day remains unchanged", xmlSource.lastUpdateMonotonicDay, planted)
        T.eq("the actual live herbicide ledger remains unchanged", xmlSource.herbicideAppliedDay, originalDays)
        T.eq("the actual live freeze state remains unchanged", originalFreeze.frozen, false)
        T.eq("the returned candidate carries no live object methods", decoded and getmetatable(decoded), nil)
        T.eq("detached boot did not broadcast a provisional table", broadcast, 0)
        T.eq("one present malformed field plus a later good row holds the whole private candidate", decode({
            ["soilData#fieldCount"] = 2, ["soilData.field(1)#id"] = 9,
        }, { 0, 1 }), nil)
        T.eq("an actual orphan field row cannot hide at a higher element index", decode({
            ["soilData#fieldCount"] = 2, ["soilData.field(0)#id"] = 8, ["soilData.field(2)#id"] = 9,
        }, { 0, 2 }), nil)
        T.eq("a missing declared row holds the paired candidate", decode({
            ["soilData#fieldCount"] = 2, ["soilData.field(0)#id"] = 8,
        }, { 0 }), nil)
        T.eq("valid legacy rows without the paired writer's declared count cannot establish its candidate",
            decode({ ["soilData.field(0)#id"] = 8 }, { 0 }), nil)
        local empty = decode({ ["soilData#fieldCount"] = 0 }, {})
        T.eq("genuine empty paired scalar candidate decodes", type(empty), "table")
        T.eq("the empty scalar roster is explicit", empty and next(empty.fieldData), nil)
        T.eq("the detached empty premium ledger is explicit", empty and empty.organicFractions and next(empty.organicFractions), nil)
        T.eq("an empty or refused candidate preserves the actual premium ledger identity", organic.organicFraction, originalFractions)
        T.eq("an empty or refused candidate preserves the actual premium values", livePremium().frac, 0.8)
        T.eq("no malformed attempt publishes an update either", broadcast, 0)
        T.eq("empty and malformed attempts still defer retro processing", flushes, 0)
        T.ok("empty and malformed attempts preserve live field intent", FieldSentry_API.isFieldManual(4))
        local preApply = { ["soilData.fieldSentry#count"] = 1, ["soilData.fieldSentry.field(0)#id"] = 19 }
        FieldSentry_API.loadFromXMLFile(preApply, "soilData.fieldSentry")
        T.ok("ordinary XML still migrates bare legacy IDs into blacklisted fields", FieldSentry_API.isFieldManual(19))
        T.eq("ordinary XML still runs its pending-retro phase once", flushes, 1)
        FieldSentry_API.flushPendingRetro = oldFlush
        FieldSentry_API.reset()
        CD15Save.current = nil
        FieldSentry_API, CD15Save = nil, nil
        xmlSource:loadFromXMLFile(document, "soilData")
        T.eq("the ordinary live load still replaces its empty premium ledger", next(organic.organicFraction), nil)
        T.eq("the ordinary live load still announces its field table", broadcast, 1)
        g_SoilFertilityManager = previousManager
        getXMLNumOfElements, SoilFertilitySystem.broadcastAllFieldData, mission.missionDynamicInfo =
            previousCount, originalBroadcast, oldDynamic
    end
    xmlManager._readSoilXMLSchemaMarker = function() return false end
    ledger.active, ledger.delivered = true, true
    ledger.pendingState = { soil = { fields = { [4] = { nitrogen = 40 }, [0] = { nitrogen = 80 } } } }
    xmlManager:loadSoilData()
    T.eq("Ledger compatibility read keeps the decoded value of the valid field", xmlSource.fieldData[4].nitrogen, 40)
    T.eq("a Ledger roster containing field zero keeps the write latch", xmlManager.soilLoadState, "UNAVAILABLE")
    T.eq("an invalid Ledger ID cannot grant fine migration",
        SoilFineGridSave.legacyLoadSource(mission, xmlSource, reopened), nil)
    ledger.pendingState.soil.fields[0] = nil
    xmlManager:loadSoilData()
    T.eq("a complete positive Ledger roster still releases the write latch", xmlManager.soilLoadState, "VALID")
    T.eq("a complete positive Ledger roster still grants fine migration",
        SoilFineGridSave.legacyLoadSource(mission, xmlSource, reopened), "LEDGER")
    reopened:close()
end

do
    local savedMission, savedServer, savedExists = g_currentMission, g_server, fileExists
    local active, delivered, pending, empty = ledger.active, ledger.delivered, ledger.pendingState, ledger.emptyReadVerified
    local career = { savegameDirectory = "genesis-career", savegameIndex = 2 }
    g_currentMission, g_server = { missionInfo = career }, {}
    local owner = SoilNativeSave.new(g_currentMission)
    owner:activate()
    local function managerForStart()
        local system = { genesisActive = false, genesisSeed = 0, fieldData = {}, scanFields = function() end }
        local manager = setmetatable({ soilSystem = system, settings = { enabled = true, load = function() end },
            activateSoilSystem = function(self)
                system._fieldScanState = "WAITING_FOR_LOAD"
                local _, firstScan = self:loadSoilData()
                if firstScan ~= nil then
                    system._fieldScanState, system._newFieldScan = "NEW_FIELDS", firstScan
                    if not firstScan.verify(false) then firstScan.retire() end
                end
            end,
        }, { __index = SoilFertilityManager })
        return manager, system
    end
    local function start()
        local manager, system = managerForStart()
        manager:onMissionStarted()
        return system.genesisActive, system.genesisSeed, manager
    end
    ledger.active, ledger.delivered, ledger.pendingState = false, false, nil
    local savedPath
    fileExists = function(path) return path == savedPath end
    local enabled, seed = start()
    T.eq("the real mission start still enables deterministic genesis for a proven empty career", enabled, true)
    T.ok("the genuine new career has a deterministic nonzero seed", type(seed) == "number" and seed > 0)
    for _, name in ipairs({ "soilData.xml", "soilFineGrid.xml", "soilFineGridSeal.xml",
        "soilDisease.xml", "soilGroundConditionCompletion.xml" }) do
        savedPath = "genesis-career/" .. name
        T.eq("a surviving Soil artifact withholds initial terrain seeding " .. name, start(), false)
    end
    fileExists = function() return nil end
    T.eq("unknown file presence withholds initial terrain seeding", start(), false)
    fileExists = function(path)
        if path == "genesis-career/soilFineGridSeal.xml" then error("unreadable presence") end
        return false
    end
    T.eq("a throwing companion reader still allows ordinary startup without genesis", start(), false)
    fileExists = function(path)
        if path == "genesis-career/soilFineGridSeal.xml" then career.savegameIndex = 3 end
        return false
    end
    T.eq("a callback cannot seed genesis using absence observed for another slot", start(), false)
    career.savegameIndex = 2

    fileExists = function() return false end
    ledger.active, ledger.delivered, ledger.pendingState = true, false, nil
    ledger.emptyReadVerified = function() return false end
    T.eq("pending StateLedger delivery cannot establish a new Soil career", start(), false)
    ledger.delivered = true
    T.eq("unverified empty StateLedger cannot authorize terrain genesis", start(), false)
    ledger.emptyReadVerified = function(mission) return mission == g_currentMission end
    T.eq("verified empty StateLedger and absent original files preserve genesis", start(), true)
    ledger.pendingState = { soil = {} }
    T.eq("a present StateLedger Soil block withholds terrain genesis", start(), false)

    ledger.active, ledger.delivered, ledger.pendingState = false, false, nil
    fileExists = function(path)
        if path == "genesis-career/soilFineGridSeal.xml" then g_currentMission.stateLedger = {} end
        return false
    end
    T.eq("a ledger arriving during the final absence check prevents genesis", start(), false)
    g_currentMission.stateLedger = nil
    fileExists = function() return false end
    owner.attempt = {}
    T.eq("an active native save prevents a provisional NEW scan from arming genesis", start(), false)
    owner.attempt = nil
    fileExists = function(path) return path == savedPath end
    savedPath = nil
    local _, _, arming = start()
    T.eq("startup initially verifies empty originals", arming.soilSystem.genesisActive, true)
    savedPath = "genesis-career/soilFineGridSeal.xml"
    arming:loadSoilData()
    T.eq("a late companion keeps the scalar decision unresolved", arming.soilLoadState, "UNAVAILABLE")
    T.eq("an unresolved load retires previously armed genesis for later field scans", arming.soilSystem.genesisActive, false)
    savedPath = nil
    local _, _, genuine = start()
    T.eq("a stable empty career gets the real NEW load winner", genuine.soilLoadWinner, "NEW")
    T.eq("the verified NEW load retains deterministic genesis", genuine.soilSystem.genesisActive, true)

    owner:close()
    g_currentMission, g_server, fileExists = savedMission, savedServer, savedExists
    ledger.active, ledger.delivered, ledger.pendingState, ledger.emptyReadVerified = active, delivered, pending, empty
end

do
local function checkFirstFieldActivation()
    local oldMission, oldServer, oldManager = g_currentMission, g_server, g_SoilFertilityManager
    local oldLand, oldFields = g_farmlandManager, g_fieldManager
    local oldError, oldWarning, oldFruit = SoilLogger.error, SoilLogger.warning, g_fruitTypeManager
    local oldTopographyBridge = SoilTopographyBridge
    g_fruitTypeManager = { getFruitTypes = function() return {} end }
    local oldExists, oldOpen, oldDelete = fileExists, loadXMLFile, delete
    local oldHas, oldInt, oldFloat, oldString, oldBool = hasXMLProperty, getXMLInt, getXMLFloat, getXMLString, getXMLBool
    local oldDensityFilter, oldCoordType, oldTranslation = DensityMapFilter, DensityCoordType, getWorldTranslation
    local active, delivered, pending = ledger.active, ledger.delivered, ledger.pendingState
    ledger.active, ledger.delivered, ledger.pendingState = false, false, nil
    local fieldOne, fieldTwo = { id = 7, areaInHa = 3 }, { id = 8, areaInHa = 4 }
    g_farmlandManager = {
        farmlands = { [7] = fieldOne, [8] = fieldTwo },
        farmlandMapping = { [7] = 1, [8] = 1 },
        getFarmlandOwner = function() return 1 end,
        getFarmlandById = function(self, id) return self.farmlands[id] end,
    }
    local availableFields = { { farmland = fieldOne, areaHa = 2 }, { farmland = fieldTwo, areaHa = 3 } }
    g_fieldManager = {}
    local normalNewSeed, normalNewProfiles
    for _, kind in ipairs({ "late", "new", "deferred-new", "deferred-late", "deferred-owner",
        "deferred-slot", "deferred-path", "deferred-timeout", "reentrant", "successor",
        "successor-teardown", "successor-normal-teardown", "established", "established-withdrawn",
        "established-reentrant-allocation",
        "cold-event", "cold-event-fine", "cold-host", "cold-new-event", "cold-new-host",
        "cold-new-event-wait", "cold-new-host-wait", "cold-new-host-partial", "cold-new-fine",
        "established-topography-no-pending-api", "established-topography-with-pending-api",
        "inactive-ledger", "active-save",
        "close-first-terrain", "close-layer-read", "close-second-layer", "throw-second-layer",
        "stable-layer-write", "replace-row-at-seal", "replace-id-at-seal",
        "layer-missing-ph", "layer-unreadable", "layer-partial", "layer-no-pixels", "layer-filtered",
        "layer-entry-swap", "layer-modifier-swap",
        "layer-zero", "layer-zero-polygon", "layer-populated", "layer-populated-wait",
        "layer-late-empty-swap", "layer-off-lattice-aabb", "layer-off-lattice-polygon",
        "layer-unreadable-extent", "layer-lost-geometry", "layer-occupied-after-first-write",
        "layer-collinear-polygon", "layer-two-node-polygon", "layer-oblique-inside-polygon",
        "layer-oblique-outside-polygon" }) do
        local cold = kind:sub(1, 5) == "cold-"
        local coldNew = kind:sub(1, 9) == "cold-new-"
        local partial = kind == "cold-new-host-partial"
        local closeTerrain = kind == "close-first-terrain"
        local closeRead = kind == "close-layer-read"
        local closeWrite = kind == "close-second-layer"
        local throwWrite = kind == "throw-second-layer"
        local stableWrite = kind == "stable-layer-write"
        local replaceRow = kind == "replace-row-at-seal"
        local replaceId = kind == "replace-id-at-seal"
        local rawLayer = kind:sub(1, 6) == "layer-"
        local polygon = kind:sub(-8) == "-polygon"
        local offLattice = kind:sub(1, 17) == "layer-off-lattice"
        local obliqueInside = kind == "layer-oblique-inside-polygon"
        local obliqueOutside = kind == "layer-oblique-outside-polygon"
        local malformed = kind == "layer-collinear-polygon" or kind == "layer-two-node-polygon"
        local populated = kind == "layer-populated" or kind == "layer-populated-wait"
        local lateOccupied = kind == "layer-occupied-after-first-write"
        local newWait = coldNew and (kind:sub(-5) == "-wait" or partial)
        local established = cold and not coldNew or kind:sub(1, 11) == "established"
        local normalTeardown = kind == "successor-normal-teardown"
        local successorTeardown = kind == "successor-teardown" or normalTeardown
        local deferred = successorTeardown or kind:sub(1, 9) == "deferred-" or newWait or kind == "layer-populated-wait"
        g_fieldManager.fields = deferred and {} or availableFields
        local knownFarmlands = g_farmlandManager.farmlands
        if partial then
            -- FieldManager exists, but neither source can supply a usable parcel yet.
            g_fieldManager.fields = { {} }
            g_farmlandManager.farmlands = {}
        end
        local fields = { ["soilData#fieldCount"] = 1, ["soilData.field(0)#id"] = 7, ["soilData.field(0)#nitrogen"] = 57 }
        local counts = { genesis = 0, writes = 0, broadcasts = 0, seed = 0, layerDeletes = 0, uninstalls = 0 }
        local teardownCounts, finishInput
        local failure, timeoutLogged
        SoilLogger.error = function(pattern, ...) failure = string.format(pattern, ...) end
        SoilLogger.warning = function(pattern, ...)
            local message = string.format(pattern, ...)
            if message:find("Soil saves remain held", 1, true) then timeoutLogged = true end
        end
        local seenCompanion = false
        local directory = "activation-" .. (coldNew and "new" or kind)
        local info = { savegameDirectory = directory, savegameIndex = 5 }
        g_currentMission, g_server = { missionInfo = info, missionDynamicInfo = { isMultiplayer = true } }, {}
        local owner = SoilNativeSave.new(g_currentMission)
        owner:activate()
        local system, manager, attemptedReentry, nestedScan
        local competingRow, scannedRow
        fileExists = function(path)
            if system ~= nil and system._fieldScanState == "NEW_FIELDS" and not attemptedReentry then
                if kind == "reentrant" then
                    attemptedReentry = true
                    nestedScan = system:scanFields()
                elseif kind == "successor" then
                    attemptedReentry = true
                    manager:activateSoilSystem()
                end
            end
            if (replaceRow or replaceId) and competingRow == nil and counts.writes == 2
                and path == directory .. "/soilData.xml" then
                scannedRow = system.fieldData[7]
                competingRow = { nitrogen = 91 }
                system.fieldData[7] = replaceRow and competingRow or nil
                if replaceId then system.fieldData[9] = competingRow end
            end
            return established and path == directory .. "/soilData.xml"
                or seenCompanion and path == directory .. "/soilFineGridSeal.xml"
        end
        loadXMLFile = function(_, path) return path == directory .. "/soilData.xml" and 2 or 0 end
        delete = function() return true end
        hasXMLProperty = function(_, key) return key == "soilData" or key == "soilData.field(0)" or fields[key] ~= nil end
        getXMLInt = function(_, key) return fields[key] end
        getXMLFloat, getXMLString, getXMLBool = getXMLInt, getXMLInt, getXMLInt
        local settings = { enabled = not cold, load = function() end, save = function() end }
        system = setmetatable({
            settings = settings, fieldData = {}, activeFieldIds = {}, genesisActive = false,
            herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
            genesisSeed = 0, hookManager = { installAll = function() end,
                uninstallAll = function() counts.uninstalls = counts.uninstalls + 1 end },
            vmAvailable = function() return true end,
            layerSystem = {
                available = true,
                initialize = function() if kind == "late" then seenCompanion = true end end,
                readFieldFromLayers = function(_, _, _, _, guard) return false, true, guard end,
                writeFieldToLayers = function() counts.writes = counts.writes + 1 end,
                delete = function() counts.layerDeletes = counts.layerDeletes + 1 end,
            },
            _genesisDeviation = function(self, ...)
                counts.genesis = counts.genesis + 1
                if closeTerrain and counts.genesis == 1 then manager:_closeSoilLoad() end
                return SoilFertilitySystem._genesisDeviation(self, ...)
            end,
            broadcastAllFieldData = function() counts.broadcasts = counts.broadcasts + 1 end,
            prePopulateAllZoneData = function() end,
            seedValueMaps = function() counts.seed = counts.seed + 1 end,
        }, { __index = SoilFertilitySystem })
        manager = setmetatable({ mission = g_currentMission, soilSystem = system, settings = settings, disableGUI = true,
            seedGRLEFromFieldData = function() counts.seed = counts.seed + 1 end,
        }, { __index = SoilFertilityManager })
        local pendingCalls = 0
        if kind == "established-topography-no-pending-api" or kind == "established-topography-with-pending-api" then
            SoilTopographyBridge = {}
            if kind == "established-topography-with-pending-api" then
                SoilTopographyBridge.applyPending = function() pendingCalls = pendingCalls + 1 end
            end
            manager.topography = {
                initialize = function() end,
                build = function() return true end,
                installTerrainListener = function() end,
            }
        end
        local function checkFeedback(expected)
            local notices = 0
            g_currentMission.isMissionStarted = true
            g_currentMission.hud = { showBlinkingWarning = function() notices = notices + 1 end }
            manager.disableGUI = false
            manager:updateFieldSetupFeedback()
            manager:updateFieldSetupFeedback()
            T.eq(kind .. " sends the expected number of HUD notices", notices, expected)
            manager.disableGUI = true
            g_currentMission.isMissionStarted, g_currentMission.hud = nil, nil
        end
        local densityCalls, layerReads, fullReads = {}, 0, 0
        local occupiedLayer = (offLattice or populated or obliqueInside) and 201 or 0
        local outsideLayer = obliqueOutside and 207 or 0
        if closeRead or closeWrite or throwWrite or stableWrite or rawLayer then
            if rawLayer then
                manager.seedGRLEFromFieldData = function(self)
                    counts.seed = counts.seed + 1
                    SoilFertilityManager.seedGRLEFromFieldData(self)
                end
            end
            local nodes = {}
            for index, field in ipairs(availableFields) do
                field.posX, field.posZ = index * 150, 150
                if polygon then
                    local first = 4 * (index - 1)
                    local x, z = field.posX, field.posZ
                    field.polygonPoints = { first + 1, first + 2, first + 3, first + 4 }
                    nodes[first + 1], nodes[first + 2] = { x - 20, z - 20 }, { x + 20, z - 20 }
                    nodes[first + 3], nodes[first + 4] = { x + 20, z + 20 }, { x - 20, z + 20 }
                    if kind == "layer-two-node-polygon" then
                        field.polygonPoints = { first + 1, first + 3 }
                    elseif kind == "layer-collinear-polygon" then
                        nodes[first + 2], nodes[first + 4] = { x - 4, z - 4 }, { x + 10, z + 10 }
                    elseif obliqueInside or obliqueOutside then
                        field.polygonPoints = { first + 1, first + 2, first + 3 }
                        nodes[first + 1] = { x - 20, z - 14 }
                        nodes[first + 2] = { x + 20, z - 8 }
                        nodes[first + 3] = { x - 9, z + 20 }
                    end
                end
            end
            if polygon then getWorldTranslation = function(node) return nodes[node][1], 0, nodes[node][2] end end
            DensityCoordType = { POINT_POINT_POINT = 1 }
            DensityMapFilter = { new = function() return {} end }
            local layers = system.layerSystem
            layers.layerHandles = {}
            local displaced, phReads = false, 0
            local function replaceNitrogen(replaceEntry)
                local previous = layers.layerHandles.soilN
                local other = {}
                for key, value in pairs(previous.modifier) do other[key] = value end
                if replaceEntry then
                    layers.layerHandles.soilN = { modifier = other, def = previous.def, handle = previous.handle }
                else
                    previous.modifier = other
                end
                displaced = true
            end
            for _, name in ipairs({ "soilN", "soilP", "soilPH" }) do
                local xMin, zMin, xMax, zMax
                local perimeter
                local function covers(x, z)
                    if x < xMin or x > xMax or z < zMin or z > zMax then return false end
                    if perimeter == nil then return true end
                    local inside = false
                    local previous = perimeter[#perimeter]
                    for _, vertex in ipairs(perimeter) do
                        if (vertex.z > z) ~= (previous.z > z)
                            and x < vertex.x + (previous.x - vertex.x) * (z - vertex.z) / (previous.z - vertex.z) then
                            inside = not inside
                        end
                        previous = vertex
                    end
                    return inside
                end
                local function coversPreseed()
                    return name == ((polygon or lateOccupied) and "soilP" or "soilN") and covers(151, 151)
                end
                layers.layerHandles[name] = { def = {
                    minVal = name == "soilPH" and 5 or 0, maxVal = name == "soilPH" and 7.5 or 100,
                }, modifier = {
                    setParallelogramWorldCoords = function(_, x0, z0, x1, _, _, z2)
                        perimeter = nil
                        xMin, zMin, xMax, zMax = x0, z0, x1, z2
                        if name == "soilP" and #densityCalls == 1 then
                            if closeWrite then manager:_closeSoilLoad() end
                            if throwWrite then error("startup layer geometry fault", 0) end
                        end
                        if kind == "layer-late-empty-swap" and layerReads == 75 and not displaced then
                            replaceNitrogen(true)
                        end
                    end,
                    clearPolygonPoints = function()
                        xMin, zMin, xMax, zMax = math.huge, math.huge, -math.huge, -math.huge
                        perimeter = {}
                    end,
                    addPolygonPointWorldCoords = function(_, x, z)
                        perimeter[#perimeter + 1] = { x = x, z = z }
                        xMin, xMax = math.min(x, xMin), math.max(x, xMax)
                        zMin, zMax = math.min(z, zMin), math.max(z, zMax)
                    end,
                    executeSet = function(_, value)
                        densityCalls[#densityCalls + 1] = name
                        if lateOccupied and name == "soilN" and #densityCalls == 1 then occupiedLayer = 201 end
                        if (offLattice or populated or lateOccupied or obliqueInside) and coversPreseed() then
                            occupiedLayer = value
                        end
                        if obliqueOutside and name == "soilP" and covers(167, 165) then outsideLayer = value end
                    end,
                    executeGet = function()
                        if xMax - xMin > 1 then
                            fullReads = fullReads + 1
                            if kind == "layer-unreadable-extent" then return 0, 0, 0 end
                            local inside = coversPreseed() and occupiedLayer or 0
                            local outside = name == "soilP" and covers(167, 165) and outsideLayer or 0
                            return inside + outside, 350, 350
                        end
                        layerReads = layerReads + 1
                        if name == "soilPH" then
                            phReads = phReads + 1
                            if kind == "layer-unreadable" or kind == "layer-partial" and phReads == 25 then return nil end
                            if kind == "layer-no-pixels" then return 0, 0, 0 end
                            if kind == "layer-filtered" then return 0, 1, 2 end
                            if kind == "layer-lost-geometry" and phReads == 25 then
                                availableFields[1].posX = nil
                            end
                            if not displaced and (kind == "layer-entry-swap" or kind == "layer-modifier-swap") then
                                replaceNitrogen(kind == "layer-entry-swap")
                            end
                        end
                        if offLattice or lateOccupied or malformed or obliqueInside or obliqueOutside
                            or kind:sub(1, 10) == "layer-zero" or kind == "layer-late-empty-swap"
                            or kind == "layer-unreadable-extent" or kind == "layer-lost-geometry" then
                            return coversPreseed() and occupiedLayer or 0, 1, 1
                        end
                        if populated then return 400, 2, 2 end
                        return 200, 1, 1
                    end,
                } }
            end
            if kind == "layer-missing-ph" then layers.layerHandles.soilPH = nil end
            layers.readFieldFromLayers = SoilLayerSystem.readFieldFromLayers
            layers.writeFieldToLayers = SoilLayerSystem.writeFieldToLayers
            layers.readAverageForFarmland = rawLayer and SoilLayerSystem.readAverageForFarmland
                or function(_, name)
                    layerReads = layerReads + 1
                    if closeRead and name == "soilPH" then manager:_closeSoilLoad() end
                    if closeRead then return name == "soilPH" and 7.25 or 99, false end
                    return 0, true
                end
        end
        g_SoilFertilityManager = manager
        if kind == "inactive-ledger" then g_currentMission.stateLedger = {} end
        if kind == "active-save" then owner.attempt = {} end
        if kind == "established-reentrant-allocation" then
            local calculate = system._computeInitialSoil
            local restored
            system._computeInitialSoil = function(self, ...)
                self._computeInitialSoil = calculate
                manager:onMissionStarted()
                restored = self.fieldData[7]
                T.eq("ordinary calculation callback restores the actual XML career", manager.soilLoadWinner, "XML")
                T.eq("the nested XML load restores N57", restored and restored.nitrogen, 57)
                return calculate(self, ...)
            end
            T.eq("displaced outer allocation returns no manufactured row", system:getOrCreateField(7, true), nil)
            T.eq("outer allocation preserves the exact restored identity", system.fieldData[7], restored)
        else
            manager:onMissionStarted()
        end
        if kind == "established-topography-no-pending-api" or kind == "established-topography-with-pending-api" then
            SoilTopographyBridge = oldTopographyBridge
            T.eq("actual manager startup completes XML load without optional pending API", manager.soilLoadWinner, "XML")
            T.eq("actual manager startup publishes loaded state to the owner", manager.soilLoadState, "VALID")
            T.eq("optional topography pending API is called only when supplied", pendingCalls,
                kind == "established-topography-with-pending-api" and 1 or 0)
        end
        if kind == "active-save" then owner.attempt = nil end
        local function enable()
            if kind == "cold-host" or kind:sub(1, 13) == "cold-new-host" then
                SoilNetworkEvents_RequestSettingChange("enabled", true)
            else
                local connection = { getIsServer = function() return false end }
                local level = { getIsMasterUser = function() return true end }
                g_currentMission.userManager = { getUserByConnection = function(_, peer)
                    if peer == connection then return level end
                end }
                local stream = _sfMockStream()
                SoilSettingChangeEvent.new("enabled", true):writeStream(stream, connection)
                SoilSettingChangeEvent.emptyNew():readStream(stream, connection)
                T.eq(kind .. " uses the complete setting event envelope", _sfStreamFaults(stream), 0)
            end
        end
        if cold then
            T.eq(kind .. " starts disabled without manufacturing fields", next(system.fieldData), nil)
            g_server.broadcastEvent = function() end
            seenCompanion = kind == "cold-event-fine" or kind == "cold-new-fine"
            if kind == "cold-event" then
                manager.hasPrecisionFarming = true
                enable()
                T.eq("the stored enable preference does not certify compatibility", settings.enabled, true)
                T.eq("compatibility hold refuses cold activation", system.isInitialized, nil)
                T.eq("compatibility hold retains the unallocated field roster", next(system.fieldData), nil)
                manager.hasPrecisionFarming = false
            end
            enable()
        end
        T.eq(kind .. " reaches the actual initialization body", system.isInitialized, true)
        T.eq(kind .. " reports only the injected callback error", failure,
            throwWrite and "activateSoilSystem failed: startup layer geometry fault" or nil)
        if deferred then
            T.eq(kind .. " has no rows before the field manager is ready", next(system.fieldData), nil)
            T.eq(kind .. " leaves genesis unarmed while the first scan is pending", system.genesisActive, false)
            if kind == "deferred-new" or kind == "deferred-timeout" then checkFeedback(0) end
            if partial then g_farmlandManager.farmlands = knownFarmlands end
            if kind == "deferred-new" or newWait then
                T.eq(kind .. " refuses a lazy field allocation before the verified first scan",
                    system:getOrCreateField(7, true), nil)
                T.eq(kind .. " preserves the empty provisional roster", next(system.fieldData), nil)
                T.eq(kind .. " performs no terrain calculation for the refused allocation", counts.genesis, 0)
            end
            T.eq(kind .. " cannot write before its initial field roster completes", manager:isSoilWriteLatched(), true)
            T.eq(kind .. " cannot grant a migration with an empty provisional roster",
                SoilFineGridSave.legacyLoadSource(g_currentMission, system, owner), nil)
            T.eq(kind .. " does not seed the post-load maps early", counts.seed, 0)
            if successorTeardown then
                local previous = manager
                manager = setmetatable({ soilSystem = system, settings = settings, disableGUI = true,
                    seedGRLEFromFieldData = previous.seedGRLEFromFieldData,
                }, { __index = SoilFertilityManager })
                g_SoilFertilityManager = manager
                manager:onMissionStarted()
                local ticket = system._newFieldScan
                T.eq("the genuine successor has its own pending deferred field scan", type(ticket), "table")
                local flush, raised = SoilLogger.flushDebugLog, {}
                local kit, clearSensor, input = SoilHeldKitNetwork, SoilNetworkEvents_ClearPendingSensorSync, g_inputBinding
                local sensed, removed, panelDeletes, kitCancelled, sensorClears = 0, {}, 0, 0, 0
                if normalTeardown then
                    local sensor = { delete = function() sensed = sensed + 1 end }
                    manager.sensorManager, previous.sensorManager = sensor, sensor
                    previous.variableRatePanel = { delete = function() panelDeletes = panelDeletes + 1 end }
                    previous.rateUpEventId, previous.rateDownEventId, manager.treatmentEventId = 91, 88, 91
                    previous.toggleAutoEventId, manager.toggleAutoEventId = 92, 92
                    previous.scoutEventId, previous.handfulEventId, previous.seeSprayWeedEventId = 88, 93, 94
                    SoilHeldKitNetwork = { cancel = function() kitCancelled = kitCancelled + 1 end }
                    SoilNetworkEvents_ClearPendingSensorSync = function() sensorClears = sensorClears + 1 end
                    local binding = SoilContextInput.record(SoilFertilityManager, "_f201Input")
                    local context, actions, action = "PLAYER", InputAction, "SF_HANDFUL"
                    InputAction = { SF_HANDFUL = action }
                    local inputClass = PlayerInputComponent
                    PlayerInputComponent = { INPUT_CONTEXT_NAME = context }
                    SoilContextInput.activate(binding, previous, g_currentMission, {
                        [context] = { { action = action, handler = "onHandfulInput" } },
                    })
                    local target = binding.targets[context]
                    local events = { { id = 93, actionName = action, targetObject = target,
                        callback = target.__f201Callbacks[action], triggerDown = true } }
                    local nativeBinding = {
                        contexts = { [context] = { actionEvents = { [action] = events } } },
                        nameActions = { [action] = action },
                        removeActionEvent = function(_, id)
                            removed[id] = (removed[id] or 0) + 1
                            if id == 93 then events[1] = nil end
                        end,
                    }
                    g_inputBinding = nativeBinding
                    SoilContextInput.activate(binding, manager, g_currentMission, {})
                    T.eq("the successor adopts the native target before ID reconciliation", target.__f201Owner, manager)
                    T.eq("the adopted native event has no copied ID field yet", manager.handfulEventId, nil)
                    finishInput = function()
                        T.eq("only the old unique action is removed once", removed[88], 1)
                        T.eq("a separately registered old event is removed", removed[94], 1)
                        T.eq("cross-name ID survives old manager teardown", removed[91], nil)
                        T.eq("same-name ID survives old manager teardown", removed[92], nil)
                        T.eq("adopted native ID survives before reconciliation", events[1] and events[1].id, 93)
                        g_inputBinding = nativeBinding
                        manager:delete()
                        g_inputBinding, PlayerInputComponent, InputAction = input, inputClass, actions
                        T.eq("final owner removes the cross-name ID once", removed[91], 1)
                        T.eq("final owner removes the same-name ID once", removed[92], 1)
                        T.eq("final owner removes the unreconciled native ID once", removed[93], 1)
                    end
                    SoilLogger.flushDebugLog = function() end
                    teardownCounts = function()
                        return table.concat({ sensed, panelDeletes, kitCancelled, sensorClears,
                            counts.uninstalls, counts.layerDeletes }, "/")
                    end
                else
                    SoilLogger.flushDebugLog = function() error(raised, 0) end
                end
                local ended, failure = pcall(previous.delete, previous)
                SoilLogger.flushDebugLog = flush
                SoilHeldKitNetwork, SoilNetworkEvents_ClearPendingSensorSync, g_inputBinding = kit, clearSensor, input
                if normalTeardown then
                    T.eq("old manager normal teardown returns successfully", ended, true)
                    T.eq("old teardown disposes only its local panel, preserving the successor's resources",
                        teardownCounts(), "0/1/0/0/0/0")
                    T.eq("shared input forwarding stays on the successor",
                        SoilContextInput.record(SoilFertilityManager, "_f201Input").owner, manager)
                    T.eq("the successor retains its initialized Soil", system.isInitialized, true)
                else
                    T.eq("old manager teardown preserves the original flush failure", not ended and failure, raised)
                end
                T.eq("the retiring manager detaches from the reused Soil system", previous.soilSystem, nil)
                T.eq("old manager teardown keeps the successor's exact scan ticket", system._newFieldScan, ticket)
                T.eq("old manager teardown leaves the successor's scan pending", system.fieldsScanPending, true)
                T.eq("the deleting old manager stays write-latched", previous:isSoilWriteLatched(), true)
                T.eq("the deleting old manager cannot reenter the original load", previous:loadSoilData(), nil)
            end
            seenCompanion = kind == "deferred-late"
            if kind == "deferred-owner" then
                owner:close()
                owner = SoilNativeSave.new(g_currentMission)
                owner:activate()
            end
            if kind == "deferred-slot" then info.savegameIndex = 6 end
            if kind == "deferred-path" then info.savegameDirectory = "redirected-career" end
            if kind == "deferred-timeout" then
                system.scanRetryAttempts = 20
            else
                g_fieldManager.fields = availableFields
            end
            system:_scanRetryTick(1000)
        end
        if rawLayer then
            local zero = kind:sub(1, 10) == "layer-zero" or obliqueOutside
            local usable = zero or populated
            local row = system.fieldData[7]
            T.eq(kind .. " sets the correct save latch", manager:isSoilWriteLatched(), not usable)
            T.eq(kind .. " completes the scan only if its layer reads qualify", system.fieldData[8] ~= nil, usable)
            T.eq(kind .. " reports the expected first-roster publication count", counts.broadcasts, usable and 1 or 0)
            T.eq(kind .. " admits only the expected default effects", table.concat(densityCalls, "/"),
                zero and "soilN/soilP/soilPH/soilN/soilP/soilPH" or lateOccupied and "soilN" or "")
            T.eq(kind .. " applies the buffered nitrogen only from a complete current layer set",
                row ~= nil and row.nitrogen == 200 / 255 * 100, populated)
            local expectedReads = ({
                ["layer-missing-ph"] = 0, ["layer-unreadable"] = 51, ["layer-partial"] = 75,
                ["layer-no-pixels"] = 51, ["layer-filtered"] = 51,
                ["layer-entry-swap"] = 75, ["layer-modifier-swap"] = 75, ["layer-late-empty-swap"] = 75,
                ["layer-zero"] = 150, ["layer-zero-polygon"] = 150, ["layer-populated"] = 150,
                ["layer-populated-wait"] = 150, ["layer-lost-geometry"] = 75,
                ["layer-occupied-after-first-write"] = 75,
                ["layer-collinear-polygon"] = 75, ["layer-two-node-polygon"] = 75,
                ["layer-oblique-inside-polygon"] = 75, ["layer-oblique-outside-polygon"] = 150,
                ["layer-off-lattice-aabb"] = 75, ["layer-off-lattice-polygon"] = 75, ["layer-unreadable-extent"] = 75,
            })[kind]
            T.eq(kind .. " samples the expected number of raw observations", layerReads, expectedReads)
            if offLattice then
                T.eq(kind .. " preserves preseeded raw 201 beyond the sparse samples", occupiedLayer, 201)
                T.eq(kind .. " examines the occupied layer before the first write", fullReads, polygon and 2 or 1)
            end
            if malformed then T.eq(kind .. " rejects malformed geometry before full-area reads", fullReads, 0) end
            if obliqueInside then
                T.eq("an occupied point inside an oblique polygon is preserved", occupiedLayer, 201)
                T.eq("the first field stops after observing the occupied P layer", fullReads, 2)
            end
            if obliqueOutside then
                T.eq("the outside point inside the polygon bounding box stays unchanged", outsideLayer, 207)
            end
            if zero then T.eq(kind .. " proves both fields empty before and at each write", fullReads, 12) end
            if kind == "layer-unreadable-extent" then T.eq("an unreadable extent is checked once", fullReads, 1) end
            if lateOccupied then
                T.eq("the second-layer recheck preserves the newly occupied pixel", occupiedLayer, 201)
                T.eq("the recheck runs after the first successful default write", fullReads, 5)
                T.eq("retry cannot replay the completed layer write", system:scanFields(), false)
                T.eq("the held scan keeps that first effect exactly once", #densityCalls, 1)
            end
            if populated then
                T.eq(kind .. " preserves the nonuniform pixel after post-scan handling", occupiedLayer, 201)
                T.eq(kind .. " still initializes the independent value maps once", counts.seed, 1)
            end
        elseif replaceRow or replaceId then
            T.eq(kind .. " installs a different row during the final original-file check", type(competingRow), "table")
            T.ok(kind .. " replaces a row already sampled and painted", scannedRow ~= nil and scannedRow ~= competingRow)
            T.eq(kind .. " preserves the competing record and its values", system.fieldData[replaceRow and 7 or 9], competingRow)
            T.eq(kind .. " never grants the replaced roster to 2 m migration",
                SoilFineGridSave.legacyLoadSource(g_currentMission, system, owner), nil)
            T.eq(kind .. " preserves already applied density effects", counts.writes, 2)
            T.eq(kind .. " withholds scalar save", manager:isSoilWriteLatched(), true)
            T.eq(kind .. " cannot publish the replaced roster", counts.broadcasts, 0)
            T.eq(kind .. " prevents final map seeding", counts.seed, 0)
            T.eq(kind .. " leaves genesis off after the hold", system.genesisActive, false)
        elseif closeTerrain or closeRead or closeWrite or throwWrite then
            if not throwWrite then
                T.eq(kind .. " reaches the requested interruption callback", manager._soilLoadClosed, true)
            end
            T.eq(kind .. " keeps the first row only if it preceded the interruption",
                system.fieldData[7] ~= nil, not closeTerrain)
            T.eq(kind .. " never allocates the following row", system.fieldData[8], nil)
            T.eq(kind .. " retains only the completed density effect", table.concat(densityCalls, "/"),
                (closeWrite or throwWrite) and "soilN" or "")
            T.eq(kind .. " leaves terrain genesis disarmed", system.genesisActive, false)
            T.eq(kind .. " keeps the scan held", system._fieldScanState, "HELD")
            T.eq(kind .. " never releases the write latch", manager:isSoilWriteLatched(), true)
            T.eq(kind .. " emits no initial roster", counts.broadcasts, 0)
            T.eq(kind .. " skips post-load seeding", counts.seed, 0)
            checkFeedback(throwWrite and 1 or 0)
            if closeRead then
                T.eq("a closed last density read applies none of its buffered averages",
                    system.fieldData[7] and system.fieldData[7].nitrogen == 99, false)
                T.eq("the read boundary is reached only for the first field", layerReads, 3)
            end
            if throwWrite then
                system:_scanRetryTick(1000)
                T.eq("a tick after the throw cannot resume the partially applied scan", table.concat(densityCalls, "/"), "soilN")
                T.eq("a manual retry cannot reopen the interrupted scan", system:scanFields(), false)
                T.eq("a refused retry preserves the first physical effect exactly once", #densityCalls, 1)
            end
        elseif kind == "late" or kind == "cold-new-fine" or kind == "inactive-ledger" or kind == "active-save"
            or deferred and kind ~= "deferred-new" and not newWait and not successorTeardown then
            T.eq(kind .. " refuses lazy allocation after an unresolved first scan",
                system:getOrCreateField(7, true), nil)
            T.eq(kind .. " keeps the scalar load unresolved", manager.soilLoadState, "UNAVAILABLE")
            T.eq("late companion leaves no starting field rows", next(system.fieldData), nil)
            T.eq("late companion prevents terrain genesis samples", counts.genesis, 0)
            T.eq(kind .. " leaves genesis unarmed on a held career", system.genesisActive, false)
            T.eq("late companion leaves the empty density layers untouched", counts.writes, 0)
            T.eq("late companion has no initial field broadcast", counts.broadcasts, 0)
            T.eq("late companion has no post-load seeding", counts.seed, 0)
            T.eq(kind .. " stays write-latched after the provisional scan is retired", manager:isSoilWriteLatched(), true)
            local allocate, allocations = createXMLFile, 0
            createXMLFile = function() allocations = allocations + 1; return 0 end
            local refused = manager:saveSoilData(info)
            createXMLFile = allocate
            T.eq(kind .. " makes zero ordinary scalar allocations", allocations, 0)
            T.eq(kind .. " gives the exact write-latch refusal", refused and refused.reason, "LATCHED")
            if kind == "deferred-slot" or kind == "deferred-path" or kind == "deferred-timeout" then
                if kind == "deferred-timeout" then
                    T.eq("retry exhaustion reports that Soil saves remain held", timeoutLogged, true)
                    checkFeedback(1)
                end
                info.savegameIndex, info.savegameDirectory = 5, directory
                g_fieldManager.fields = availableFields
                T.eq(kind .. " cannot resume by restoring the old values", system:scanFields(), false)
                manager:onMissionStarted()
                T.eq(kind .. " a genuine new load clears the old write latch", manager:isSoilWriteLatched(), false)
                T.eq(kind .. " a genuine new load elects the populated roster",
                    SoilFineGridSave.legacyLoadSource(g_currentMission, system, owner), "NEW")
                T.eq(kind .. " a genuine new load broadcasts once", counts.broadcasts, 1)
            end
        elseif not established then
            if kind == "successor" then T.eq("the original-file probe started a fresh successor load", attemptedReentry, true) end
            if kind == "reentrant" then
                T.eq("the production original-file probe attempted the nested field scan", attemptedReentry, true)
                T.eq("the nested scan cannot consume the initial field roster operation", nestedScan, false)
            end
            T.eq("known new career reaches the NEW loader", manager.soilLoadWinner, "NEW")
            T.ok("known new career seeds the terrain", counts.genesis > 0)
            T.eq("known new career releases its writer latch after scanning", manager:isSoilWriteLatched(), false)
            T.eq("known new career has both initial field rows", type(system.fieldData[7]) .. "/" .. type(system.fieldData[8]), "table/table")
            if stableWrite then
                T.eq("stable NEW seeds both fields on the actual layer writer", table.concat(densityCalls, "/"),
                    "soilN/soilP/soilPH/soilN/soilP/soilPH")
                T.eq("stable NEW samples both fields on the actual layer reader", layerReads, 6)
            else
                T.eq("known new career seeds both empty density layers", counts.writes, 2)
            end
            T.eq("known new career publishes the initial field roster once", counts.broadcasts, 1)
            T.eq("known new career initializes the independent value maps once", counts.seed, 1)
            T.eq("the verified NEW migration roster includes the real initial field scan",
                SoilFineGridSave.legacyLoadSource(g_currentMission, system, owner), "NEW")
            if kind == "new" or coldNew then
                local rows = {}
                for _, id in ipairs({ 7, 8 }) do
                    local row = system.fieldData[id] or {}
                    rows[id] = { row.nitrogen, row.phosphorus, row.potassium, row.pH, row.organicMatter }
                end
                if kind == "new" then
                    normalNewSeed, normalNewProfiles = system.genesisSeed, rows
                    T.ok("normal NEW uses a nonzero seed", normalNewSeed > 0)
                else
                    T.eq(kind .. " uses the same verified career directory seed", system.genesisSeed, normalNewSeed)
                    for _, id in ipairs({ 7, 8 }) do
                        for i = 1, 5 do
                            T.eq(kind .. " matches normal NEW field " .. id .. " nutrient " .. i,
                                rows[id][i], normalNewProfiles[id][i])
                        end
                    end
                    local row, samples = system.fieldData[7], counts.genesis
                    if row ~= nil then row.nitrogen = 61 end
                    enable()
                    T.eq(kind .. " does not re-seed on repeated enable", counts.genesis, samples)
                    T.eq(kind .. " preserves current-session nutrients on repeated enable",
                        system.fieldData[7] and system.fieldData[7].nitrogen, 61)
                end
            end
        else
            T.eq("established career elects the real ordinary XML winner", manager.soilLoadWinner, "XML")
            T.eq("established field nutrient is restored from the original", system.fieldData[7] and system.fieldData[7].nitrogen, 57)
            T.eq("established startup preserves the verified scalar roster", system.fieldData[8], nil)
            T.eq("restored missing fields stay inactive until discovery", system.activeFieldIds[8], nil)
            T.eq("established startup never seeds missing pre-load defaults", counts.writes, 0)
            T.eq("established startup leaves genesis unarmed", system.genesisActive, false)
            T.eq("established startup publishes only the resolved field roster", counts.broadcasts, 1)
            T.eq("established startup runs the real post-load seed callers once", counts.seed, 2)
            T.eq("the restored scan leaves the exact migration roster current",
                SoilFineGridSave.legacyLoadSource(g_currentMission, system, owner), "XML")
            local restored, pHSeeds = system.fieldData[7], 0
            local shouldDiscover = kind ~= "established-withdrawn" and kind ~= "cold-event-fine"
            system._seedPHFootprint = function() pHSeeds = pHSeeds + 1 end
            if kind == "established-withdrawn" then g_farmlandManager.farmlandMapping[8] = 0 end
            system:_resumeDeferredOwnedParcel()
            local rediscovered = system.fieldData[8]
            system:_resumeDeferredOwnedParcel()
            T.eq("cold discovery never replaces the already loaded row", system.fieldData[7], restored)
            T.eq("cold discovery preserves existing nitrogen", system.fieldData[7] and system.fieldData[7].nitrogen, 57)
            T.eq("cold reconstruction creates only the still-owned missing parcel", rediscovered ~= nil,
                shouldDiscover)
            T.eq("cold reconstruction seeds only the still-owned missing parcel once", pHSeeds,
                shouldDiscover and 1 or 0)
            T.eq("cold discovery activates only a verified row", system.activeFieldIds[8],
                shouldDiscover and true or nil)
            T.eq("cold discovery never creates another row on subsequent updates", system.fieldData[8], rediscovered)
            g_farmlandManager.farmlandMapping[8] = 1
            if kind == "established-reentrant-allocation" then
                local stable = system:getOrCreateField(9, true)
                T.eq("a stable ordinary lookup can still create a missing row", type(stable), "table")
                T.eq("the stable field is installed in the verified roster", system.fieldData[9], stable)
            end
            if cold then
                if restored ~= nil then restored.nitrogen = 61 end
                enable()
                T.eq(kind .. " keeps a live row on repeated enable", system.fieldData[7], restored)
                T.eq(kind .. " never reloads over current-session nutrients on repeated enable",
                    system.fieldData[7] and system.fieldData[7].nitrogen, 61)
            end
        end
        if normalTeardown then
            local flush = SoilLogger.flushDebugLog
            SoilLogger.flushDebugLog = function() end
            finishInput()
            SoilLogger.flushDebugLog = flush
            T.eq("true final owner disposes the Soil and shared sensor exactly once",
                teardownCounts(), "1/1/0/0/1/1")
            T.eq("final owner removes the action it owns",
                SoilContextInput.record(SoilFertilityManager, "_f201Input").owner, nil)
        end
        if kind == "deferred-new" then checkFeedback(0) end
        owner:close()
        if closeRead or closeWrite or throwWrite or stableWrite or rawLayer then
            for _, field in ipairs(availableFields) do field.posX, field.posZ, field.polygonPoints = nil, nil, nil end
            DensityMapFilter, DensityCoordType, getWorldTranslation = oldDensityFilter, oldCoordType, oldTranslation
        end
    end
    g_currentMission, g_server, g_SoilFertilityManager = oldMission, oldServer, oldManager
    g_farmlandManager, g_fieldManager = oldLand, oldFields
    SoilLogger.error, SoilLogger.warning, g_fruitTypeManager = oldError, oldWarning, oldFruit
    SoilTopographyBridge = oldTopographyBridge
    fileExists, loadXMLFile, delete = oldExists, oldOpen, oldDelete
    hasXMLProperty, getXMLInt, getXMLFloat, getXMLString, getXMLBool = oldHas, oldInt, oldFloat, oldString, oldBool
    ledger.active, ledger.delivered, ledger.pendingState = active, delivered, pending
end
checkFirstFieldActivation()
end

do
    local oldFine, oldCreate, oldError = SoilFineGridSave, createXMLFile, SoilLogger.error
    local oldMission = g_currentMission
    local info = { savegameDirectory = "latched-scalar-writer" }
    g_currentMission = { missionInfo = info }
    -- The scalar-only route is otherwise available in this fixture so a lost
    -- latch reaches the real writer's map and allocation entry points.
    SoilFineGridSave, SoilLogger.error = nil, function() end
    local allocations, maps = 0, 0
    createXMLFile = function()
        allocations = allocations + 1
        return 0
    end
    for _, state in ipairs({ "closed", "NEW_FIELDS", "HELD", "ordinary", "newCareer" }) do
        local soil = { isInitialized = true, valueMaps = { saveToSavegame = function() maps = maps + 1 end } }
        local manager = setmetatable({ soilSystem = soil, soilLoadState = "VALID" },
            { __index = SoilFertilityManager })
        if state == "closed" then
            manager:_closeSoilLoad()
        elseif state == "newCareer" then
            manager.soilLoadState, manager.soilLoadWinner = "NONE", "NEW"
        elseif state ~= "ordinary" then
            soil._fieldScanState = state
        end
        allocations, maps = 0, 0
        local receipt = manager:saveSoilData(info)
        local shouldTryWrite = state == "ordinary" or state == "newCareer"
        T.eq(state .. " actual writer receipt", receipt and receipt.reason,
            shouldTryWrite and "CREATE_FAILED" or "LATCHED")
        T.eq(state .. " actual scalar allocation attempts", allocations, shouldTryWrite and 1 or 0)
        T.eq(state .. " actual map save attempts", maps, shouldTryWrite and 1 or 0)
    end
    SoilFineGridSave, createXMLFile, SoilLogger.error = oldFine, oldCreate, oldError
    g_currentMission = oldMission
end

do
    -- A dedicated fresh career intentionally has no savegameDirectory until
    -- the first ordinary native save. It is NEW only when FS25 marks it
    -- invalid/new, the bound native owner resolves the exact slot, and every
    -- Soil original at that destination is absent. The next process must then
    -- load the files written by that first save through the ordinary XML path.
    local oldInfoClass, oldMaps, oldExists = FSCareerMissionInfo, SoilValueMaps, fileExists
    local oldNative, oldNativeCurrent = SoilNativeSave, SoilNativeSave.current
    local oldMission, oldServer, oldManager = g_currentMission, g_server, g_SoilFertilityManager
    local oldLedgerActive, oldLedgerDelivered, oldLedgerPending = ledger.active, ledger.delivered, ledger.pendingState
    local dir, files = "dedicated-fresh-slot-8", {}
    local resolver = function(_, index) return "dedicated-fresh-slot-" .. tostring(index) end
    FSCareerMissionInfo = { getSavegameDirectory = resolver }
    SoilValueMaps = { LAYER_DEFS = {
        { file = "sfSoilMap_N.grle" }, { file = "sfSoilMap_P.grle" },
        { file = "sfSoilMap_K.grle" }, { file = "sfSoilMap_PH.grle" },
        { file = "sfSoilMap_OM.grle" }, { file = "sfSoilMap_CP.grle" },
        { key = "organicStatus", ephemeral = true },
    } }
    ledger.active, ledger.delivered, ledger.pendingState = false, false, nil
    local info = { savegameDirectory = nil, savegameIndex = 8, isValid = false, mapId = "mapUS",
        getSavegameDirectory = resolver }
    local mission = { missionInfo = info }
    local server = {}
    g_currentMission, g_server = mission, server
    fileExists = function(path)
        local name = path:match("/([^/]+)$")
        return files[name] == true
    end
    -- FS25 may have emitted its invalid/new career header before the first
    -- ordinary save. The engine-authored info.isValid=false plus the exact
    -- absence of every Soil original must still admit this genuinely fresh slot.
    files["careerSavegame.xml"] = true
    local boundary = SoilNativeSave.new(mission)
    boundary:activate()
    boundary.mode = "OWN"

    local freshSoil = { fieldData = {}, _fieldScanState = "WAITING_FOR_LOAD", scanFields = function() return true, true end,
        loadFromXMLFile = function(self)
        self.fieldData = { [4] = { nitrogen = 40, phosphorus = 50, potassium = 60 } }
        return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData)
    end }
    local fresh = setmetatable({ soilSystem = freshSoil }, { __index = SoilFertilityManager })
    g_SoilFertilityManager = fresh
    local _, freshTicket = fresh:loadSoilData()
    T.eq("dedicated fresh slot with an invalid header and no Soil originals is positively classified NEW",
        fresh.soilLoadState, "NONE")
    T.eq("dedicated fresh slot has the new-career winner", fresh.soilLoadWinner, "NEW")
    T.eq("the fresh classification leaves ordinary Soil saves unlatched", fresh:isSoilWriteLatched(), false)
    -- A real dedicated first load can have StateLedger registered and parsed
    -- before missionInfo.savegameDirectory is bound. The native owner and the
    -- engine resolver already pin the destination; verify the empty master at
    -- that exact destination rather than requiring the not-yet-bound field.
    local freshLedgerSoil = {
        fieldData = {}, _fieldScanState = "WAITING_FOR_LOAD",
        scanFields = function() return true, true end,
    }
    local freshLedgerManager = setmetatable({ soilSystem = freshLedgerSoil },
        { __index = SoilFertilityManager })
    local freshMaster = "RealisticFarming_MasterState.xml"
    local freshLedgerType = {
        SAVE_FILE = freshMaster,
        getSaveFilePath = function()
            local saveDirectory = g_currentMission.missionInfo.savegameDirectory
            if saveDirectory == nil then return nil end
            return saveDirectory .. "/RealisticFarming_MasterState.xml"
        end,
        registerModule = function(_, _, hooks) hooks.deserialize(nil); return true end,
    }
    local freshLedgerOwner = setmetatable({ hasParsed = true, parsedData = {}, loadedVersion = nil },
        { __index = freshLedgerType })
    mission.stateLedger = freshLedgerOwner
    g_SoilFertilityManager = freshLedgerManager
    ledger.register(freshLedgerManager)
    T.eq("the elected Ledger verifier accepts the exact resolved fresh destination before path bind",
        ledger.emptyReadVerified(mission, dir), true)
    T.eq("the production-shaped getter really returns nil before directory binding",
        freshLedgerOwner:getSaveFilePath(), nil)
    local _, freshLedgerTicket = freshLedgerManager:loadSoilData()
    T.eq("fresh career remains NEW with an empty verified Ledger master and unbound path",
        freshLedgerManager.soilLoadState, "NONE")
    T.eq("the Ledger-backed fresh path has no Soil write latch before first save",
        freshLedgerManager:isSoilWriteLatched(), false)
    local freshExists = fileExists
    files[freshMaster] = true
    T.eq("a present unbound fresh master is held even when the parsed roster is empty",
        ledger.emptyReadVerified(mission, dir), false)
    files[freshMaster] = nil
    fileExists = function(path)
        if path == dir .. "/" .. freshMaster then return nil end
        return freshExists(path)
    end
    T.eq("unknown master-file presence cannot qualify the unbound fresh ledger",
        ledger.emptyReadVerified(mission, dir), false)
    fileExists = freshExists
    freshLedgerType.SAVE_FILE = "ContractDrift.xml"
    T.eq("drift in the owning Ledger SAVE_FILE contract holds the fresh path",
        ledger.emptyReadVerified(mission, dir), false)
    freshLedgerType.SAVE_FILE = freshMaster
    local freshGetter = freshLedgerType.getSaveFilePath
    freshLedgerType.getSaveFilePath = function() return dir .. "/conflicting-master.xml" end
    T.eq("a conflicting Ledger getter path holds despite the pinned filename",
        ledger.emptyReadVerified(mission, dir), false)
    freshLedgerType.getSaveFilePath = freshGetter
    local freshLedgerRow = { nitrogen = 40, phosphorus = 50, potassium = 60 }
    freshLedgerSoil.fieldData = { [4] = freshLedgerRow }
    freshLedgerSoil._newFieldScan, freshLedgerSoil._fieldScanState = freshLedgerTicket, "NEW_FIELDS"
    local originalFreshMode = boundary.mode
    boundary.mode = "JOINED"
    T.eq("the actual joined completion publishes NEW after the master stays absent through scan",
        freshLedgerTicket.verify(true, { [4] = freshLedgerRow }), true)
    T.eq("the completed Ledger-backed fresh roster is now a usable native legacy source",
        boot.legacyLoadSource(mission, freshLedgerSoil, boundary), "NEW")
    boundary.mode = originalFreshMode

    local appearedSoil = { fieldData = {}, _fieldScanState = "WAITING_FOR_LOAD", scanFields = function() return true, true end }
    local appearedManager = setmetatable({ soilSystem = appearedSoil }, { __index = SoilFertilityManager })
    g_SoilFertilityManager = appearedManager
    local _, appearedTicket = appearedManager:loadSoilData()
    local appearedRow = { nitrogen = 35, phosphorus = 45, potassium = 55 }
    appearedSoil.fieldData = { [4] = appearedRow }
    appearedSoil._newFieldScan, appearedSoil._fieldScanState = appearedTicket, "NEW_FIELDS"
    files[freshMaster] = true
    T.eq("a master appearing during field enumeration refuses actual joined NEW completion",
        appearedTicket.verify(true, { [4] = appearedRow }), false)
    T.eq("a failed fresh completion permanently retires that scan ticket", appearedManager.soilLoadState, "UNAVAILABLE")
    T.eq("the failed fresh scan publishes no native legacy source", boot.legacyLoadSource(mission, appearedSoil, boundary), nil)
    files[freshMaster] = nil
    boundary.mode = originalFreshMode
    files["sfSoilMap_K.grle"] = true
    local freshLedgerOrphan = setmetatable({ soilSystem = { fieldData = {} } },
        { __index = SoilFertilityManager })
    g_SoilFertilityManager = freshLedgerOrphan
    local oldFreshWarning, freshWarnings = SoilLogger.warning, {}
    SoilLogger.warning = function(format, ...)
        freshWarnings[#freshWarnings + 1] = string.format(format, ...)
    end
    freshLedgerOrphan:loadSoilData()
    freshLedgerOrphan:loadSoilData()
    SoilLogger.warning = oldFreshWarning
    T.eq("an orphan legacy map still refuses Ledger-backed fresh admission",
        freshLedgerOrphan.soilLoadState, "UNAVAILABLE")
    T.eq("fresh refusal reports the first exact Soil-file cause once", table.concat(freshWarnings, "|"),
        "loadSoilData: fresh-career admission held (SOIL_ORIGINAL_PRESENT_OR_UNKNOWN:sfSoilMap_K.grle)")
    files["sfSoilMap_K.grle"] = nil
    mission.stateLedger = nil
    ledger.register(freshLedgerManager)
    T.eq("a fresh career is not a completed fine-grid source before its field scan",
        boot.legacyLoadSource(mission, freshSoil, boundary), nil)
    freshSoil._newFieldScan, freshSoil._fieldScanState = freshTicket, "NEW_FIELDS"
    local firstRow = { nitrogen = 40, phosphorus = 50, potassium = 60 }
    freshSoil.fieldData = { [4] = firstRow }
    T.eq("the ordinary new-field scan seals its native-bound NEW source",
        freshTicket.verify(true, { [4] = firstRow }), true)
    T.eq("the completed fresh field scan is now visible as the legacy source",
        boot.legacyLoadSource(mission, freshSoil, boundary), "NEW")
    T.eq("a scanned fresh career can use the normal legacy parcel discovery route",
        boot.canDiscoverLegacyParcel(mission, freshSoil), true)
    -- The production startup calls onMissionStarted first, then reconsiders
    -- into StockGuard after Soil's load/field scan. Model that owner change
    -- only after the NEW load witness has been completed.
    boundary.mode = "JOINED"

    -- A valid saved career with a nil path, or any surviving Soil original in
    -- a nominally new slot, is not allowed to borrow the fresh classification.
    info.isValid = true
    local oldCareer = setmetatable({ soilSystem = { fieldData = {} } }, { __index = SoilFertilityManager })
    g_SoilFertilityManager = oldCareer
    oldCareer:loadSoilData()
    T.eq("valid old career with an unbound directory stays held", oldCareer.soilLoadState, "UNAVAILABLE")
    info.isValid = false
    files["soilData.xml"] = true
    local hasScalar = setmetatable({ soilSystem = { fieldData = {} } }, { __index = SoilFertilityManager })
    g_SoilFertilityManager = hasScalar
    hasScalar:loadSoilData()
    T.eq("a soilData original in a nominally new slot stays held", hasScalar.soilLoadState, "UNAVAILABLE")
    files["soilData.xml"] = nil
    files["sfSoilMap_N.grle"] = true
    local hasLayer = setmetatable({ soilSystem = { fieldData = {} } }, { __index = SoilFertilityManager })
    g_SoilFertilityManager = hasLayer
    hasLayer:loadSoilData()
    T.eq("an orphan legacy nutrient map in a nominally new slot stays held", hasLayer.soilLoadState, "UNAVAILABLE")
    files["sfSoilMap_N.grle"] = nil

    -- Each negative above intentionally holds its manager. Start a separate
    -- clean manager for the ordinary first-save path.
    local firstSaveSoil = { fieldData = {}, _fieldScanState = "WAITING_FOR_LOAD", scanFields = function() return true, true end,
        loadFromXMLFile = function(self)
        self.fieldData = { [4] = { nitrogen = 40, phosphorus = 50, potassium = 60 } }
        return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData)
    end }
    local firstSave = setmetatable({ soilSystem = firstSaveSoil }, { __index = SoilFertilityManager })
    g_SoilFertilityManager = firstSave
    firstSave:loadSoilData()
    T.eq("separate genuinely new career remains NEW for first save", firstSave.soilLoadState, "NONE")

    -- Model the normal first-save path binding: the original clean new decision
    -- remains usable while FS25 redirects to staging and then binds the final
    -- career directory. A fresh manager cold-loads the resulting scalar data.
    info.savegameDirectory, boundary.attempt = dir .. ".tmp", {}
    T.eq("the normal save redirect does not relatch positively new Soil state", firstSave:isSoilWriteLatched(), false)
    T.eq("the provisional fine-grid source stays unpublished during save staging",
        boot.legacyLoadSource(mission, freshSoil, boundary), nil)
    files["soilData.xml"] = true
    for _, layer in ipairs(SoilValueMaps.LAYER_DEFS) do
        if layer.ephemeral ~= true then files[layer.file] = true end
    end
    info.savegameDirectory, info.isValid, boundary.attempt = dir, true, nil
    T.eq("the completed native directory bind revalidates the scanned NEW source",
        boot.legacyLoadSource(mission, freshSoil, boundary), "NEW")
    local oldLoad, oldRoot, oldInt, oldString, oldProperty = loadXMLFile, root, getXMLInt, getXMLString, hasXMLProperty
    local savedDocument = {
        ["soilData#fieldCount"] = 1,
        ["soilData.field(0)#id"] = 4,
        ["soilData.field(0)#nitrogen"] = 40,
        ["soilData.field(0)#phosphorus"] = 50,
        ["soilData.field(0)#potassium"] = 60,
    }
    loadXMLFile, root = function() return savedDocument end, true
    getXMLInt = function(xml, key) return xml[key] end
    getXMLString = function(xml, key) return xml[key] end
    hasXMLProperty = function(xml, key)
        return key == "soilData" or key == "soilData.field(0)" or xml[key] ~= nil
    end
    local coldSoil = { fieldData = {}, loadFromXMLFile = function(self)
        self.fieldData = { [4] = { nitrogen = 40, phosphorus = 50, potassium = 60 } }
        return 1, self.fieldData, boot.captureLegacyRoster(self.fieldData)
    end }
    local cold = setmetatable({ soilSystem = coldSoil,
        _readSoilXMLSchemaMarker = function() return true end }, { __index = SoilFertilityManager })
    g_SoilFertilityManager = cold
    cold:loadSoilData()
    T.eq("cold process reads the ordinary first-save soilData image", cold.soilLoadState, "VALID")
    T.eq("cold process elects its saved XML source", cold.soilLoadWinner, "XML")
    T.eq("cold source remains available to the fine-grid migration owner",
        boot.legacyLoadSource(mission, coldSoil, boundary), "XML")

    loadXMLFile, root, getXMLInt, getXMLString, hasXMLProperty = oldLoad, oldRoot, oldInt, oldString, oldProperty
    FSCareerMissionInfo, SoilValueMaps, fileExists = oldInfoClass, oldMaps, oldExists
    SoilNativeSave.current = oldNativeCurrent
    SoilNativeSave, g_currentMission, g_server, g_SoilFertilityManager = oldNative, oldMission, oldServer, oldManager
    ledger.active, ledger.delivered, ledger.pendingState = oldLedgerActive, oldLedgerDelivered, oldLedgerPending
end
