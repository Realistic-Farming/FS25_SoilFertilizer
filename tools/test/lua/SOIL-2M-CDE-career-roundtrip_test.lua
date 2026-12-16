-- Scoped career and migration controls; spot commissioning remains in the full-tree bar.
--!load: src/utils/Logger.lua, src/config/AuthorityDisposition.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ground/SoilNativeSave.lua, src/ground/GroundConditionSave.lua, src/disease/CD15Grid.lua, src/disease/CD15Save.lua, src/grid/SoilFineGrid.lua
--!text: src/network/SoilFineGridViewOwner.lua, src/grid/SoilFineGridSave.lua, src/save/SoilScalarSnapshot.lua, src/grid/SoilFineGridMissionOwner.lua, src/grid/SoilSpotGeometry.lua, src/maps/SoilValueMaps.lua, src/target/SoilSpotIncidentJournal.lua, src/target/SoilSpotAuthority.lua, src/target/SoilSpotCycleCapture.lua, src/grid/SoilApplicationReceipt.lua, src/network/SoilFineGridViewSync.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/SoilFertilityManager.lua, src/hooks/HookManager.lua, src/integrations/SoilStateLedgerBridge.lua
for _, modulePath in ipairs({ "src/grid/SoilFineGridSave.lua", "src/save/SoilScalarSnapshot.lua", "src/grid/SoilFineGridMissionOwner.lua", "src/grid/SoilSpotGeometry.lua", "src/maps/SoilValueMaps.lua", "src/target/SoilSpotIncidentJournal.lua", "src/target/SoilSpotAuthority.lua", "src/target/SoilSpotCycleCapture.lua", "src/grid/SoilApplicationReceipt.lua", "src/network/SoilFineGridViewSync.lua", "src/SoilFertilitySystem.lua", "src/carry/HostStep.lua", "src/carry/DiseaseCarry.lua", "src/SoilFertilityManager.lua", "src/hooks/HookManager.lua", "src/integrations/SoilStateLedgerBridge.lua" }) do
    assert(load(SOURCE_TEXT[modulePath], "=" .. modulePath, "t", _ENV))()
end

local function runCareerTests()
local nutrient = { "nitrogen", "phosphorus", "potassium" }
local F, S = SoilFineGrid, SoilFineGridSave
local geom = F.resolveGeometry(2048)
local mission = { missionInfo = { savegameDirectory = "previous" } }
mission.terrainSize = 2048
g_server, g_currentMission = {}, mission
Savegame = { ERROR_OK = 0 }
SoilLogger = { info = function() end, warning = function() end, error = function() end, debug = function() end }
local function newRegistry()
    return F.newAuthorityStores(geom, {
        { name = "nitrogen", kind = "layer", disposition = "fine-authority" },
        { name = "phosphorus", kind = "layer", disposition = "fine-authority" },
    })
end
local registry = newRegistry()
for x = 0, 31 do
    for z = 0, 31 do
        F.setMembership(registry.stores.nitrogen, x, z, 7)
        F.set(registry.stores.nitrogen, x, z, (x + z) / 2, 7)
    end
end
F.set(registry.stores.phosphorus, 0, 0, 18.5, 7)
F.commitBundle(registry)

local files, closeCount = {}, 0
local throwAfterWrite = false
fileExists = function(path) return files[path] ~= nil end
local attachMemoryHandle
local function xml(data, isolated)
    local handle = {
        getString = function(_, k) return data[k] end,
        getInt = function(_, k) return data[k] end,
        setString = function(_, k, v) data[k] = v end,
        setInt = function(_, k, v) data[k] = v end,
        delete = function() closeCount = closeCount + 1 end,
        getNumOfChildren = function(_, parent)
            local children, count = {}, 0
            local prefix = parent .. "."
            for key in pairs(data) do
                if key:sub(1, #prefix) == prefix then
                    local name = key:sub(#prefix + 1):match("^([^.#]+)")
                    if name and not children[name] then
                        children[name], count = true, count + 1
                    end
                end
            end
            return count
        end,
        getNumOfElements = function(_, path)
            local found, count = {}, 0
            for key in pairs(data) do
                if key:sub(1, #path + 1) == path .. "#" then return 1 end
                if key:sub(1, #path) == path then
                    local index = key:sub(#path + 1):match("^%((%d+)%)%.")
                    if index and not found[index] then
                        found[index], count = true, count + 1
                    end
                end
            end
            return count
        end,
    }
    if attachMemoryHandle and not isolated then attachMemoryHandle(handle, data) end
    return handle
end
XMLFile = {
    create = function(_, path)
        local data = {}
        local handle = xml(data)
        handle.getFilename = function() return path end
        handle.save = function()
            files[path] = data
            if throwAfterWrite then
                data["soilFineGrid.record(0).chunk(0)#data"] = nil
                error("injected partial save failure")
            end
            return true
        end
        return handle
    end,
    load = function(_, path)
        if files[path] == nil then return nil end
        local handle = xml(files[path])
        handle.getFilename = function() return path end
        return handle
    end,
}
-- A new dedicated career starts with no mutable directory binding. The
-- production map owner consumes the NEW load witness, and the native joined
-- participant pins the first StockGuard staging redirect to that same identity.
do
    local oldClass, oldSave, oldNative, oldManager = FSCareerMissionInfo,
        SoilFineGridSave, SoilNativeSave.current, g_SoilFertilityManager
    local oldMission, oldServer, oldFarmland = g_currentMission, g_server, g_farmlandManager
    local resolver = function(_, slot) return "fresh-stockguard-slot-" .. tostring(slot) end
    FSCareerMissionInfo = { getSavegameDirectory = resolver }
    local info = { savegameDirectory = nil, isValid = false, savegameIndex = 9,
        getSavegameDirectory = resolver }
    local mission = { missionInfo = info, terrainSize = 2048 }
    local soil = { isInitialized = true }
    local manager = { soilSystem = soil, settings = { enabled = true },
        soilLoadState = "NONE", soilLoadWinner = "NEW" }
    local boundary, pending = SoilNativeSave.new(mission), { cells = { ["1:1"] = 0 } }
    local identity = boundary.careerIdentity
    local sourceCurrent = function(allowSave)
        return g_currentMission == mission and g_server ~= nil and mission.missionInfo == info
            and info.savegameDirectory == nil
            and (info.isValid == false or allowSave == true and info.isValid == true)
            and boundary.careerIdentity == identity and resolver(info, 9) == identity.directory
    end
    local prepared = 0
    SoilNativeSave.current = boundary
    boundary.mode = "JOINED"
    boundary:activate()
    local guard = { getCapabilities = function() return { nativeMaterialSave = 1 } end,
        registerNativeSaveParticipant = function() return true end }
    mission.stockGuard = guard
    local id, spec = "soilGroundCondition", { beginAttempt = function() end,
        freezeAfterCareerXML = function() return { state = "READY" } end, finishAttempt = function() end }
    boundary.participants[id], boundary.joined[id] = spec, guard
    local controller = { currentSavegame = info, isSavingGame = true }
    info.saveToXMLFile = function() return true end
    local save = {
        legacyLoadSource = function(m, s, b)
            if m == mission and s == soil and b == boundary and sourceCurrent() then return "NEW", sourceCurrent end
        end,
        prepareForMission = function() prepared = prepared + 1; return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE" end,
        pendingFirstMigrationRegistry = function(m, s, b)
            if m == mission and s == soil and b == boundary then return pending end
        end,
        isLiveRegistry = function(m, s, r) return m == mission and s == soil and r == pending end,
    }
    SoilFineGridSave = save
    g_server, g_currentMission, g_SoilFertilityManager = {}, mission, manager
    g_farmlandManager = { numberOfBits = 8 }
    T.eq("fresh startup prepares from the native NEW identity while path is unbound",
        SoilFineGridMissionOwner.start(mission, manager), true)
    T.eq("fresh startup reaches the normal pending-first-save state",
        SoilFineGridMissionOwner.active.state, "WAITING_FOR_FIRST_SAVE")
    T.eq("fresh startup invoked the existing preparation owner once", prepared, 1)
    local context = { mission = mission, careerSave = info, controller = controller, attemptId = 41,
        stagingDirectory = identity.directory .. "/tempsavegame", ownBoundary = false,
        results = { [id] = {} } }
    -- SavegameController marks a new slot valid before the StockGuard begin hook.
    info.isValid = true
    T.eq("the real native participant accepts the first joined callback before path bind",
        boundary:noteJoinedBegin(id, spec, context), true)
    info.savegameDirectory = context.stagingDirectory
    info.saveToXMLFile = function() return true end
    local lease, attempt, original, staging = boundary:pinJoinedCareerXMLStage(info)
    T.eq("joined lease keeps the resolver-pinned final path", original, identity.directory)
    T.eq("joined lease binds only the actual temporary path", staging, context.stagingDirectory)
    T.eq("joined lease remains live during the matching first-save callback",
        type(lease) == "function" and lease() and attempt == context.attemptId, true)
    T.eq("the actual native freeze callback retains the same attempt",
        boundary:noteJoinedFreeze(id, spec, context), true)
    T.eq("the actual native finish callback retires that attempt",
        boundary:noteJoinedFinish(id, spec, context), true)
    info.savegameDirectory = identity.directory
    soil.fineGridRegistry = pending
    T.eq("first save binds the exact final career directory", info.savegameDirectory, identity.directory)
    local _, ready = SoilFineGridMissionOwner.update(mission, 16)
    T.eq("committed first-save registry becomes visible only after final binding", ready, "READY")
    T.eq("map accessor exposes the exact committed first generation",
        SoilFineGridMissionOwner.registry(mission), pending)
    SoilFineGridMissionOwner.close(mission)
    boundary:close("FRESH_FIRST_SAVE_TEST")
    SoilNativeSave.current, SoilFineGridSave, FSCareerMissionInfo = oldNative, oldSave, oldClass
    g_currentMission, g_server, g_farmlandManager = oldMission, oldServer, oldFarmland
    g_SoilFertilityManager = oldManager
end
-- Exercise the complete production first-use path rather than supplying an
-- already-pending registry: unbound NEW load -> restore/absent -> migration
-- -> real participant registration -> joined scalar/map callbacks -> cold load.
do
    local oldMission, oldServer, oldManager, oldFarmland = g_currentMission, g_server,
        g_SoilFertilityManager, g_farmlandManager
    local oldNative, oldGround, oldBridge, oldStateLedger = SoilNativeSave.current,
        GroundConditionSave.current, SoilStateLedgerBridge, g_stateLedger
    local oldClass = FSCareerMissionInfo
    local oldTerrainNode, oldCreateMap, oldLoadNew, oldPerlin = g_terrainNode,
        createBitVectorMap, loadBitVectorMapNew, PerlinNoiseFilter
    local oldMapEnvironment = { FarmlandManager, g_fieldManager, getWorldTranslation, getTerrainSize,
        getBitVectorMapSize, getBitVectorMapNumChannels, getBitVectorMapPoint }
    g_terrainNode = 1
    local nextFreshHandle = 20
    createBitVectorMap = function() nextFreshHandle = nextFreshHandle + 1; return nextFreshHandle end
    loadBitVectorMapNew = function() return true end
    PerlinNoiseFilter = nil
    local freshParcel = { id = 7 }
    g_farmlandManager = { localMap = 27, numberOfBits = 8, localMapWidth = 1024,
        localMapHeight = 1024, farmlands = { [7] = freshParcel }, farmlandMapping = { [7] = 1 } }
    FarmlandManager = { NO_OWNER_FARM_ID = 0, NOT_BUYABLE_FARM_ID = 255 }
    g_fieldManager = { fields = { { farmland = freshParcel, polygonPoints = { 1, 2, 3, 4 } } } }
    getWorldTranslation = function(node)
        local points = { { -1023.5, -1023.5 }, { -992.5, -1023.5 },
            { -992.5, -992.5 }, { -1023.5, -992.5 } }
        local point = points[node]
        return point[1], 0, point[2]
    end
    getTerrainSize = function() return 2048 end
    getBitVectorMapSize = function() return 1024, 1024 end
    getBitVectorMapNumChannels = function() return 8 end
    getBitVectorMapPoint = function(id, x, z)
        if id == 27 then return x >= 0 and x < 32 and z >= 0 and z < 32 and 7 or 0 end
        return 128
    end
    local freshMaps = SoilValueMaps.new()
    freshMaps:initialize(nil)
    T.eq("real SoilValueMaps initialization marks fresh NPK carriers as created, not loaded",
        tostring(freshMaps.loadedFromSave) .. ":" .. tostring(freshMaps.layers.nitrogen.loaded)
            .. ":" .. tostring(freshMaps.layers.phosphorus.loaded) .. ":" .. tostring(freshMaps.layers.potassium.loaded),
        "false:false:false:false")
    local seedOwner = setmetatable({ valueMaps = freshMaps, fieldData = {}, fieldsScanPending = false },
        { __index = SoilFertilitySystem })
    seedOwner:seedValueMaps()
    T.eq("ordinary fresh field seeding establishes the source mutation revision",
        freshMaps:getLegacyNutrientRevision(), 1)
    local final = "fresh-production-save"
    files[final .. "/soilFineGrid.xml"], files[final .. "/soilFineGridSeal.xml"] = nil, nil
    local resolver = function() return final end
    local careerClass = { getSavegameDirectory = resolver }
    careerClass.saveToXMLFile = function() return true end
    FSCareerMissionInfo = careerClass
    local info = setmetatable({ savegameDirectory = nil, isValid = false, savegameIndex = 9,
        mapId = "riverbendTest" }, { __index = careerClass })
    T.eq("fresh career inherits its native writer from the class", rawget(info, "saveToXMLFile"), nil)
    T.eq("fresh career resolves the inherited native writer", type(info.saveToXMLFile), "function")
    local ledgerCallbacks
    local ledgerType = { SAVE_FILE = "RealisticFarming_MasterState.xml" }
    function ledgerType:getSaveFilePath()
        if info.savegameDirectory == nil then return nil end
        return info.savegameDirectory .. "/" .. ledgerType.SAVE_FILE
    end
    local ledger = setmetatable({ loadedVersion = nil, parsedData = {}, hasParsed = true }, { __index = ledgerType })
    function ledger:registerModule(_, callbacks) ledgerCallbacks = callbacks; return true end
    local guardCallbacks
    local guard = {
        getCapabilities = function() return { nativeMaterialSave = 1 } end,
        registerNativeSaveParticipant = function(id, spec)
            guardCallbacks = guardCallbacks or {}; guardCallbacks[id] = spec; return true
        end,
        unregisterNativeSaveParticipant = function(id, spec)
            if guardCallbacks ~= nil and guardCallbacks[id] == spec then guardCallbacks[id] = nil; return true end
            return false
        end,
    }
    local mission = { missionInfo = info, terrainSize = 2048, stockGuard = guard, stateLedger = ledger }
    local soil = { valueMaps = freshMaps, isInitialized = true, fieldData = nil,
        getSoilStateTable = function() return {} end }
    local manager = { soilSystem = soil, settings = { enabled = true },
        soilLoadState = "NONE", soilLoadWinner = "NEW" }
    g_server, g_currentMission, g_SoilFertilityManager = {}, mission, manager
    local boundary = SoilNativeSave.new(mission)
    boundary:activate()
    local condition = GroundConditionSave.new(mission)
    condition:activate()
    T.eq("fresh production registers the actual ground participant",
        boundary:register("soilGroundCondition", condition.spec), true)
    T.eq("fresh production joins the native save contract", boundary:installForMission({}), "JOINED")
    SoilStateLedgerBridge.register(manager)
    T.ok("production StateLedger bridge registers for the fresh mission", ledgerCallbacks ~= nil)
    ledgerCallbacks.deserialize(nil)
    local identity = boundary.careerIdentity
    local freshAttempt = { mission = mission, info = info, server = g_server, slot = info.savegameIndex,
        path = nil, soil = soil, ledger = SoilStateLedgerBridge, ledgerActive = SoilStateLedgerBridge.active,
        ledgerDelivered = SoilStateLedgerBridge.delivered, ledgerState = SoilStateLedgerBridge.pendingState }
    local freshDirectory, freshCurrent = SoilFertilityManager._freshCareerWithoutDirectory(manager, freshAttempt)
    T.eq("production fresh-career source resolves the native directory", freshDirectory, final)
    T.eq("production fresh-career source remains current before first save",
        type(freshCurrent) == "function" and freshCurrent(), true)
    local emptyOk = SoilStateLedgerBridge.emptyReadVerified(mission, identity.directory)
    T.ok("production empty-master proof accepts the new native-pinned directory", emptyOk)
    local stage = identity.directory .. "/tempsavegame"
    local controller = { currentSavegame = info, isSavingGame = true }
    local context = { mission = mission, careerSave = info, controller = controller, attemptId = 71,
        stagingDirectory = stage, ownBoundary = false, results = {
            soilGroundCondition = { state = "PENDING" }, soilFineGrid = { state = "PENDING" },
        } }
    info.isValid = true
    T.eq("production fresh source rejects validity transition without exact save context",
        freshCurrent(true, { mission = mission }), false)
    T.eq("production fresh source admits its exact JOINED first-save context",
        freshCurrent(true, context), true)
    info.isValid = false
    local complete = S.beginLegacyLoad(mission, soil, freshDirectory, freshCurrent)
    T.ok("production legacy-load owner issues its pinned fresh completion", type(complete) == "function")
    T.eq("production bridge verifies an empty master at the pinned new directory", complete("NEW"), true)
    local savedMapLoadedFromSave, savedLayerLoaded = freshMaps.loadedFromSave, {}
    for _, key in ipairs(nutrient) do
        savedLayerLoaded[key] = freshMaps.layers[key].loaded
        freshMaps.layers[key].loaded = false
    end
    freshMaps.loadedFromSave = false
    local sourceWinner, sourceCurrent = SoilFineGridSave.legacyLoadSource(mission, soil, boundary)
    T.eq("production fresh source publishes the exact NEW winner", sourceWinner, "NEW")
    T.eq("production fresh source witness remains current before first save",
        type(sourceCurrent) == "function" and sourceCurrent(), true)
    local started, startReason = SoilFineGridMissionOwner.start(mission, manager)
    T.eq("normal owner enters real prepareForMission while path is unbound (" .. tostring(startReason)
        .. ":" .. tostring(SoilFineGridMissionOwner.terminal and SoilFineGridMissionOwner.terminal.reason) .. ")",
        started, true)
    local prepared, pendingState = SoilFineGridMissionOwner.prepareBeforeGameplay(mission, manager)
    T.eq("real restore proceeds through absence into migration (" .. tostring(pendingState) .. ")", prepared, true)
    T.eq("real migration remains pending for the ordinary first save", pendingState, "WAITING_FOR_FIRST_SAVE")
    local candidate = SoilFineGridMissionOwner.active ~= nil and SoilFineGridMissionOwner.active.pendingRegistry or nil
    T.ok("private migration candidate is not exposed before save", candidate ~= nil and soil.fineGridRegistry == nil)
    local ownerRow = SoilFineGridMissionOwner.active
    SoilFineGridMissionOwner.active = nil
    local ownerCheck, ownerCheckReason = SoilFineGridMissionOwner.pendingFirstSave(ownerRow, candidate, true)
    SoilFineGridMissionOwner.active = ownerRow
    T.eq("pending first-save diagnostic preserves the owner-scope refusal", ownerCheck, false)
    T.eq("pending first-save diagnostic identifies its first failing owner guard",
        ownerCheckReason, "PENDING_OWNER_SCOPE")

    local refusedLease, _, refusedReason = SoilFineGridMissionOwner.pinFreshFirstSave(mission, info, context)
    T.eq("diagnostic identifies fresh pin's first invalid career-state predicate", refusedLease, nil)
    T.eq("diagnostic returns a bounded refusal code", refusedReason, "FRESH_CAREER_STATE")
    -- FS25 SavegameController:saveSavegame marks a new slot valid before
    -- saveWriteSavegameStart later calls onSaveStartComplete. StockGuard's
    -- beginAttempt therefore sees the native transition already applied.
    info.isValid = true
    local saveOwner = ownerRow.save
    local originalPendingReader = saveOwner.pendingFirstMigrationRegistry
    local priorFailureDiagnostic = ownerRow.freshPendingDiagnosticEmitted
    saveOwner.pendingFirstMigrationRegistry = function() return nil, "SESSION_BEGIN_NOT_ENROLLED" end
    local oldOwnerLogger, ownerFailureDiagnostic = SoilLogger.info, nil
    SoilLogger.info = function(fmt, ...)
        local line = string.format(fmt, ...)
        if line:find("fresh first-save pending check", 1, true) then ownerFailureDiagnostic = line end
    end
    local failedPin, _, failedPinReason = SoilFineGridMissionOwner.pinFreshFirstSave(mission, info, context)
    SoilLogger.info = oldOwnerLogger
    saveOwner.pendingFirstMigrationRegistry = originalPendingReader
    ownerRow.freshPendingDiagnosticEmitted = priorFailureDiagnostic
    T.eq("diagnostic keeps the fresh first-save owner held on a subordinate refusal", failedPin, nil)
    T.eq("subordinate refusal does not alter the public safe refusal", failedPinReason, "FRESH_PENDING_REGISTRY")
    T.ok("owner diagnostic reports the first pendingCurrent refusal and scope flags", ownerFailureDiagnostic ~= nil
        and ownerFailureDiagnostic:find("reason=SESSION_BEGIN_NOT_ENROLLED", 1, true) ~= nil
        and ownerFailureDiagnostic:find("boundaryMatch=true", 1, true) ~= nil
        and ownerFailureDiagnostic:find("identityCareer=true", 1, true) ~= nil)
    T.ok("owner diagnostic contains no career or staging path", ownerFailureDiagnostic ~= nil
        and ownerFailureDiagnostic:find(identity.directory, 1, true) == nil
        and ownerFailureDiagnostic:find(stage, 1, true) == nil)
    local oldLoggerInfo, diagnosticLines = SoilLogger.info, {}
    local fineBeginDiagnostic
    SoilLogger.info = function(fmt, ...)
        local line = string.format(fmt, ...)
        if line:find("StockGuard begin callback", 1, true) then diagnosticLines[#diagnosticLines + 1] = line end
        if line:find("SoilFineGridSave] fresh StockGuard begin callback", 1, true) then fineBeginDiagnostic = line end
    end
    -- Exercise StockGuard's sorted participant order: fine-grid callback first,
    -- followed by GroundCondition's native PINNING witness for the same attempt.
    controller.isSavingGame = true
    guardCallbacks.soilFineGrid.beginAttempt(context)
    guardCallbacks.soilGroundCondition.beginAttempt(context)
    SoilLogger.info = oldLoggerInfo
    local entryDiagnostic, resultDiagnostic
    for _, line in ipairs(diagnosticLines) do
        if line:find("StockGuard begin callback entered", 1, true) then entryDiagnostic = line end
        if line:find("StockGuard begin callback result", 1, true) then resultDiagnostic = line end
    end
    T.ok("real participant emits one safe entry diagnostic", entryDiagnostic ~= nil)
    T.ok("fine-grid begin diagnostic proves callback entry and enrollment", fineBeginDiagnostic ~= nil
        and fineBeginDiagnostic:find("entered=true enrolled=true", 1, true) ~= nil
        and fineBeginDiagnostic:find("idle=", 1, true) ~= nil
        and fineBeginDiagnostic:find("guardIdentityMatch=true", 1, true) ~= nil)
    T.ok("real participant accepts native first-save begin after exact pending registry check", resultDiagnostic ~= nil
        and resultDiagnostic:find("accepted=true reason=BEGIN_ACCEPTED", 1, true) ~= nil)
    T.ok("fresh begin diagnostics omit the career and staging paths", entryDiagnostic ~= nil
        and entryDiagnostic:find(identity.directory, 1, true) == nil
        and entryDiagnostic:find(stage, 1, true) == nil)
    T.ok("begin diagnostics record path and career state without requiring fresh predicate", entryDiagnostic ~= nil
        and entryDiagnostic:find("valid=true", 1, true) ~= nil
        and entryDiagnostic:find("pathBound=false", 1, true) ~= nil)
    info.savegameDirectory = stage
    info.saveToXMLFile = function() return true end -- StockGuard's own-field wrapper over the inherited class writer.
    local mapAttemptState, mapAttemptReason = SoilFineGridSave.status(soil)
    T.eq("unpublished production map candidate remains private during the first attempt", mapAttemptState, "UNAVAILABLE")
    T.eq("unpublished production map candidate has no public session", mapAttemptReason, "BUNDLE_SESSION_UNAVAILABLE")
    local contextLive, contextOriginal, contextStage, _, contextPhase = boundary:isJoinedCareerXMLStageContextCurrent(info)
    T.ok("fresh first-save context remains pinned after staging", contextLive)
    T.eq("fresh PINNING witness refuses a different context object",
        boundary:isJoinedCareerXMLStageContextCurrent(info, {}), false)
    local savedRawWriter = rawget(info, "saveToXMLFile")
    local savedClassWriter = careerClass.saveToXMLFile
    rawset(info, "saveToXMLFile", nil)
    careerClass.saveToXMLFile = nil
    local missingWriterLive, missingWriterReason = boundary:isJoinedCareerXMLStageContextCurrent(info, context)
    careerClass.saveToXMLFile = savedClassWriter
    rawset(info, "saveToXMLFile", savedRawWriter)
    T.eq("fresh PINNING diagnostic preserves its first joined-witness failure", missingWriterLive, false)
    T.eq("fresh PINNING diagnostic identifies the missing native writer function",
        missingWriterReason, "CAREER_WRITER_NOT_FUNCTION")
    T.eq("fresh first-save context retains original career", contextOriginal, identity.directory)
    T.eq("fresh first-save context retains staging directory", contextStage, stage)
    T.eq("fresh first-save context remains in pinning phase until scalar writer", contextPhase, "PINNING")
    local pendingCandidate, pendingReason = SoilFineGridSave.pendingFirstMigrationRegistry(mission, soil, boundary)
    T.eq("fresh pending migration remains registered in the staged callback", pendingCandidate, candidate)
    T.eq("pending first-save reader exposes the same qualified candidate", pendingCandidate, candidate)
    T.eq("pending first-save reader reports its qualified decision", pendingReason, "PENDING_CURRENT")
    local joinedLease, joinedAttempt, joinedOriginal, joinedPath = boundary:pinJoinedCareerXMLStage(info)
    T.ok("fresh first-save native scalar stage can be leased", type(joinedLease) == "function")
    T.eq("fresh first-save native scalar stage lease is live", type(joinedLease) == "function" and joinedLease(), true)
    T.eq("fresh first-save scalar lease carries the attempt", joinedAttempt, context.attemptId)
    T.eq("fresh first-save scalar lease carries original", joinedOriginal, identity.directory)
    T.eq("fresh first-save scalar lease carries stage", joinedPath, stage)
    local requirement, requirementDetail = SoilFineGridSave.standaloneRequirement(mission, soil)
    local loadOwner = SoilStateLedgerBridge.pinLoadOwner(mission)
    T.ok("fresh joined candidate retains elected Ledger owner", type(loadOwner) == "function")
    T.ok("fresh joined candidate Ledger owner remains current", type(loadOwner) == "function" and loadOwner())
    T.eq("fresh joined source is classified without legacy ledger fallback", requirement, "NONE")
    T.eq("fresh joined source classification detail", requirementDetail, "LEDGER_JOINED")
    local savePlan, savePlanReason, savePlanDetail = SoilFertilityManager.planSnapshotWrite(manager)
    T.ok("ordinary manager scalar-save classifier accepts only the pinned joined first-save stage",
        type(savePlan) == "table" and savePlan.combined == false
            and savePlanReason == nil and savePlanDetail == nil)
    T.eq("ordinary manager scalar classifier failure detail", savePlanDetail, nil)
    local _, stagedOwnerState = SoilFineGridMissionOwner.update(mission, 16)
    T.eq("scheduled map owner remains pending during its exact StockGuard staging window",
        stagedOwnerState, "WAITING_FOR_FIRST_SAVE")
    T.eq("the unpublished candidate stays private during the staged save",
        soil.fineGridRegistry, nil)
    local scalarXML = {}
    T.eq("actual joined scalar stamp records the ordinary save attempt",
        condition:stampSoilData(scalarXML, true, false), true)
    T.eq("joined scalar stamp writes its schema and attempt", scalarXML["soilData.nativeSave#attemptId"], 71)
    context.results.soilGroundCondition = guardCallbacks.soilGroundCondition.freezeAfterCareerXML(context)
    context.results.soilFineGrid = guardCallbacks.soilFineGrid.freezeAfterCareerXML(context)
    T.eq("actual scalar participant completes", context.results.soilGroundCondition.state, "READY")
    T.eq("actual production map participant refusal reason", context.results.soilFineGrid.reason, nil)
    T.eq("actual production map participant freezes the grid", context.results.soilFineGrid.state, "READY")
    -- StockGuard can restore the inherited career writer after the freeze
    -- callback but before its native save attempt finishes. The write witness
    -- remains strict; only the read-only owner witness can span that interval.
    savedRawWriter = rawget(info, "saveToXMLFile")
    rawset(info, "saveToXMLFile", nil)
    contextLive, contextOriginal = boundary:isJoinedCareerXMLStageContextCurrent(info)
    T.eq("ordinary write-scope witness refuses the restored career writer", contextLive, false)
    T.eq("write refusal identifies the changed writer chain", contextOriginal, "CAREER_WRITER_CHANGED")
    T.eq("native boundary exposes the separate read-only owner witness",
        type(boundary.isJoinedCareerXMLStageOwnerContextCurrent), "function")
    if type(boundary.isJoinedCareerXMLStageOwnerContextCurrent) == "function" then
        contextLive, contextOriginal, contextStage, _, contextPhase =
            boundary:isJoinedCareerXMLStageOwnerContextCurrent(info)
    else
        contextLive, contextOriginal, contextStage, contextPhase = false, "OWNER_WITNESS_UNAVAILABLE", nil, nil
    end
    T.eq("read-only owner witness accepts only the frozen restored-writer window", contextLive, true)
    T.eq("read-only witness retains original career identity", contextOriginal, identity.directory)
    T.eq("read-only witness retains exact staging directory", contextStage, stage)
    T.eq("read-only witness requires a verified frozen phase", contextPhase, "FROZEN")
    ownerRow.fresh = false
    started, stagedOwnerState = SoilFineGridMissionOwner.update(mission, 16)
    ownerRow.fresh = true
    T.eq("active owner update remains accepted after verified writer restoration", started, true)
    T.eq("owner remains pending rather than publishing before normal save finish",
        stagedOwnerState, "WAITING_FOR_FIRST_SAVE")
    rawset(info, "saveToXMLFile", savedRawWriter)
    local state = ledgerCallbacks.serialize()
    T.ok("actual bridge scalar snapshot remains serializable alongside the map image", type(state) == "table")
    T.ok("actual bridge emits the Soil scalar block", type(state.soil) == "table")
    for _, name in ipairs({ "soilFineGrid.xml", "soilFineGridSeal.xml" }) do
        files[identity.directory .. "/" .. name] = files[stage .. "/" .. name]
    end
    info.savegameDirectory = identity.directory
    guardCallbacks.soilFineGrid.finishAttempt(context, Savegame.ERROR_OK, identity.directory)
    guardCallbacks.soilGroundCondition.finishAttempt(context, Savegame.ERROR_OK, identity.directory)
    local _, afterSave = SoilFineGridMissionOwner.update(mission, 16)
    T.eq("verified joined final readback publishes the first grid", afterSave, "READY")
    T.eq("live owner exposes the exact written candidate", SoilFineGridMissionOwner.registry(mission), candidate)
    for _, key in ipairs(nutrient) do freshMaps.layers[key].loaded = true end
    freshMaps.loadedFromSave = true -- only the cold process sees restored carrier flags

    local coldMission = { missionInfo = { savegameDirectory = final, isValid = true, savegameIndex = 9,
        mapId = "riverbendTest", getSavegameDirectory = resolver }, terrainSize = 2048,
        stockGuard = guard, stateLedger = ledger }
    local coldSoil = { valueMaps = freshMaps, isInitialized = true, fieldData = nil }
    local coldManager = { soilSystem = coldSoil, settings = { enabled = true },
        soilLoadState = "VALID", soilLoadWinner = "LEDGER" }
    g_SoilFertilityManager = coldManager
    local coldBoundary = SoilNativeSave.new(coldMission)
    coldBoundary:activate()
    g_currentMission = coldMission
    local coldRegistry, coldWhy = S.restoreForMission(coldMission, coldSoil, coldBoundary)
    T.eq("cold restore returns the committed ordinary generation",
        tostring(coldRegistry ~= nil) .. ":" .. tostring(coldWhy), "true:CURRENT")
    T.ok("new mission cold-reads the committed first-save generation", coldRegistry ~= nil)
    T.eq("cold readback restores the exact owned cell count",
        coldRegistry and coldRegistry.sc.ownedCount, candidate and candidate.sc.ownedCount)
    T.eq("cold readback preserves a measured nutrient cell",
        coldRegistry and F.isMeasured(coldRegistry.stores.nitrogen, 4, 3), true)
    -- A later ordinary StockGuard save temporarily puts an already-published
    -- registry's save session into PENDING/STAGED while the career points at
    -- the exact native staging path. The map owner must remain readable, while
    -- the stricter effect/planner predicate stays closed until finish.
    local coldInfo = coldMission.missionInfo
    local coldGround = GroundConditionSave.new(coldMission)
    coldGround:activate()
    T.eq("cold career registers the normal ground save participant",
        coldBoundary:register("soilGroundCondition", coldGround.spec), true)
    T.eq("cold career joins the installed StockGuard owner", coldBoundary:installForMission({}), "JOINED")
    T.eq("normal cold career starts with its committed map owner ready",
        SoilFineGridMissionOwner.start(coldMission, coldManager), true)
    local ownerRow = SoilFineGridMissionOwner.active
    T.eq("the restored owner begins ready", ownerRow.state, "READY")
    local careerWriter = function() return true end
    local stockGuardWriter = function() return true end
    coldInfo.saveToXMLFile = careerWriter
    local saveController = { currentSavegame = coldInfo, isSavingGame = true }
    local stage2 = final .. "/tempsavegame-owner-regression"
    local context2 = { mission = coldMission, careerSave = coldInfo, controller = saveController,
        attemptId = 72, stagingDirectory = stage2, ownBoundary = false,
        results = { soilGroundCondition = { state = "PENDING" }, soilFineGrid = { state = "PENDING" } } }
    local fineSpec = coldBoundary.participants.soilFineGrid
    local groundSpec = coldBoundary.participants.soilGroundCondition
    T.eq("native StockGuard begins the ordinary saved-career window",
        coldBoundary:noteJoinedBegin("soilFineGrid", fineSpec, context2), true)
    fineSpec.beginAttempt(context2)
    groundSpec.beginAttempt(context2)
    coldInfo.savegameDirectory = stage2
    coldInfo.saveToXMLFile = stockGuardWriter
    T.eq("strict live/effect registry refuses the staging interval",
        S.isLiveRegistry(coldMission, coldSoil, coldRegistry), false)
    local ownerOk, ownerState = SoilFineGridMissionOwner.update(coldMission, 16)
    T.eq("map owner remains active during an accepted ordinary save", ownerOk, true)
    T.eq("map owner retains READY instead of retiring the published registry", ownerState, "READY")
    T.eq("map accessor returns the same committed registry during staging",
        SoilFineGridMissionOwner.registry(coldMission), coldRegistry)
    local beginWitness, beginWitnessReason = coldBoundary:isJoinedCareerXMLStageContextCurrent(coldInfo, context2)
    T.eq("native begin witness remains current before freeze (" .. tostring(beginWitnessReason) .. ")",
        beginWitness, true)
    local savedAttempt = context2.attemptId
    context2.attemptId = savedAttempt + 1
    T.eq("wrong attempt cannot extend read-only map ownership",
        SoilFineGridMissionOwner.live(ownerRow, coldRegistry), false)
    context2.attemptId = savedAttempt
    T.eq("ordinary save writes the native scalar receipt", coldGround:stampSoilData({}, true, false), true)
    local groundFreeze = groundSpec.freezeAfterCareerXML(context2)
    T.eq("ordinary save grounds its joined freeze receipt", groundFreeze.state, "READY")
    context2.results.soilGroundCondition = groundFreeze
    local fineFreeze = fineSpec.freezeAfterCareerXML(context2)
    T.eq("real fine-grid callback stages the committed registry", fineFreeze.state, "READY")
    context2.results.soilFineGrid = fineFreeze
    ownerOk, ownerState = SoilFineGridMissionOwner.update(coldMission, 16)
    T.eq("map owner stays ready after the committed image is staged", ownerOk, true)
    T.eq("staged save does not retire the map owner", ownerState, "READY")
    coldInfo.saveToXMLFile = careerWriter -- StockGuard restores it after the participant freeze.
    local ownerWitness, ownerOriginal, ownerStage, ownerAttempt, ownerPhase =
        coldBoundary:isJoinedCareerXMLStageOwnerContextCurrent(coldInfo)
    T.eq("native read-only witness accepts the exact restored-writer save window", ownerWitness, true)
    T.eq("restored-writer witness retains career path", ownerOriginal, final)
    T.eq("restored-writer witness retains staging path", ownerStage, stage2)
    T.eq("restored-writer witness retains attempt identity", ownerAttempt, savedAttempt)
    T.eq("restored-writer witness is limited to verified freeze", ownerPhase, "FROZEN")
    ownerOk, ownerState = SoilFineGridMissionOwner.update(coldMission, 16)
    T.eq("map owner survives the verified StockGuard writer restoration", ownerOk, true)
    T.eq("map owner remains READY after writer restoration", ownerState, "READY")
    T.eq("effect authority remains closed after writer restoration",
        S.isLiveRegistry(coldMission, coldSoil, coldRegistry), false)
    coldInfo.savegameDirectory = final
    for _, name in ipairs({ "soilFineGrid.xml", "soilFineGridSeal.xml" }) do
        files[final .. "/" .. name] = files[stage2 .. "/" .. name]
    end
    fineSpec.finishAttempt(context2, Savegame.ERROR_OK, final)
    groundSpec.finishAttempt(context2, Savegame.ERROR_OK, final)
    T.eq("completed save retires the read-only joined-window witness",
        coldBoundary:isJoinedCareerXMLStageOwnerContextCurrent(coldInfo), false)
    ownerOk, ownerState = SoilFineGridMissionOwner.update(coldMission, 16)
    T.eq("map owner resumes strict committed authority after normal save", ownerOk, true)
    T.eq("map owner returns READY after normal save", ownerState, "READY")
    T.eq("the ordinary save preserves the same committed registry", coldSoil.fineGridRegistry, coldRegistry)
    T.eq("strict effect registry reopens only after the save completes",
        S.isLiveRegistry(coldMission, coldSoil, coldRegistry), true)
    local mismatchedInfo = { savegameDirectory = final .. "/foreign", isValid = true,
        savegameIndex = 9, mapId = "riverbendTest", getSavegameDirectory = resolver }
    local mismatchedMission = { missionInfo = mismatchedInfo, terrainSize = 2048, stockGuard = guard }
    local mismatchedSoil = { valueMaps = freshMaps, isInitialized = true }
    local mismatchedBoundary = SoilNativeSave.new(mismatchedMission)
    mismatchedBoundary:activate()
    g_currentMission = mismatchedMission
    local mismatched, mismatchWhy = S.restoreForMission(mismatchedMission, mismatchedSoil, mismatchedBoundary)
    T.eq("a saved career with a path outside its pinned native identity stays held",
        tostring(mismatched) .. ":" .. tostring(mismatchWhy), "nil:BUNDLE_AUTHORITY_CHANGED")
    mismatchedBoundary:close("FRESH_SCOPE_NEGATIVE_DONE")
    SoilFineGridMissionOwner.close(mission)
    SoilFineGridMissionOwner.close(coldMission)
    boundary:close("FRESH_PRODUCTION_TEST_DONE")
    coldBoundary:close("FRESH_COLD_TEST_DONE")
    condition:close()
    if SoilStateLedgerBridge ~= nil and type(SoilStateLedgerBridge.register) == "function" then
        SoilStateLedgerBridge.register(nil)
    end
    SoilStateLedgerBridge = oldBridge
    g_currentMission, g_server, g_SoilFertilityManager, g_farmlandManager = oldMission, oldServer, oldManager, oldFarmland
    SoilNativeSave.current, GroundConditionSave.current, g_stateLedger = oldNative, oldGround, oldStateLedger
    FSCareerMissionInfo = oldClass
    freshMaps.loadedFromSave = savedMapLoadedFromSave
    for _, key in ipairs(nutrient) do freshMaps.layers[key].loaded = savedLayerLoaded[key] end
    g_terrainNode, createBitVectorMap, loadBitVectorMapNew, PerlinNoiseFilter =
        oldTerrainNode, oldCreateMap, oldLoadNew, oldPerlin
    FarmlandManager, g_fieldManager, getWorldTranslation, getTerrainSize =
        oldMapEnvironment[1], oldMapEnvironment[2], oldMapEnvironment[3], oldMapEnvironment[4]
    getBitVectorMapSize, getBitVectorMapNumChannels, getBitVectorMapPoint =
        oldMapEnvironment[5], oldMapEnvironment[6], oldMapEnvironment[7]
end

end
runCareerTests()
