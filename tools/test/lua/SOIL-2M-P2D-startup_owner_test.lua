--!load: src/maps/SoilValueMaps.lua, src/grid/SoilFineGridMissionOwner.lua
--!text: src/main.lua

local Owner = SoilFineGridMissionOwner
local original = { server = g_server, mission = g_currentMission, manager = g_SoilFertilityManager,
    native = SoilNativeSave, save = SoilFineGridSave, grid = SoilFineGrid, farmland = g_farmlandManager }
local calls = 0
local registry = { cells = { ["4:4"] = 50 } }
local mission = { missionInfo = { savegameDirectory = "startup-owner-save" } }
local soil = { isInitialized = true }
local manager = { soilSystem = soil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "XML" }
local boundary = { mission = mission, mode = "OWN", closed = false }
g_server, g_currentMission, g_SoilFertilityManager = {}, mission, manager
g_farmlandManager = { numberOfBits = 8 }
SoilNativeSave = { current = boundary }
SoilFineGrid = {}
SoilFineGridSave = {
    prepareForMission = function(candidateMission, candidateSoil, candidateBoundary)
        calls = calls + 1
        if candidateMission == mission and candidateSoil == soil and candidateBoundary == boundary then
            candidateSoil.fineGridRegistry = registry
            return registry
        end
        return nil, "BUNDLE_AUTHORITY_UNAVAILABLE"
    end,
    isLiveRegistry = function(candidateMission, candidateSoil, candidateRegistry)
        return candidateMission == mission and candidateSoil == soil and candidateRegistry == registry
    end,
}

local started, state = Owner.start(mission, manager)
T.eq("server mission startup accepts the current loaded career", started, true)
T.eq("startup immediately prepares through the existing save owner", calls, 1)
T.eq("ready state is reported only after the save owner validates it", state, "READY")
T.eq("startup retains the exact current mission and manager scope", Owner.current(Owner.active), true)
T.eq("startup retains the exact current native boundary", Owner.boundaryCurrent(Owner.active), true)
T.eq("boundary test sees the module native owner", Owner.active.native == SoilNativeSave, true)
T.eq("boundary test sees the exact current boundary", Owner.active.native.current == boundary, true)
T.eq("boundary test sees the exact mission", boundary.mission == mission, true)
T.eq("map reads expose the live registry only", Owner.registry(mission), registry)
-- A normal StockGuard save may temporarily redirect an already loaded career
-- to tempsavegame. The exact native joined-stage witness keeps the map owner
-- current without accepting an arbitrary directory change.
local saveStage = "startup-owner-save/tempsavegame"
local stageLive = false
mission.missionInfo.savegameIndex = 7
boundary.mode = "JOINED"
boundary.careerIdentity = { info = mission.missionInfo, index = 7, directory = "startup-owner-save" }
boundary.isJoinedCareerXMLStageContextCurrent = function(candidate, career)
    if candidate ~= boundary or career ~= mission.missionInfo or not stageLive then return false end
    return true, "startup-owner-save", saveStage, 32, "BEGUN"
end
stageLive = true
mission.missionInfo.savegameDirectory = saveStage
T.eq("active verified StockGuard stage preserves current owner scope", Owner.current(Owner.active), true)
local duringSave, duringSaveState = Owner.update(mission, 16)
T.eq("owner update during normal save remains accepted", duringSave, true)
T.eq("owner remains READY during verified staging redirect", duringSaveState, "READY")
T.eq("map view retains the committed registry during verified save", Owner.registry(mission), registry)
mission.missionInfo.savegameDirectory = "foreign-save-directory"
T.eq("a different path is not covered by the native stage witness", Owner.current(Owner.active), false)
stageLive = false
mission.missionInfo.savegameDirectory = "startup-owner-save"
boundary.mode = "OWN"
boundary.careerIdentity = nil
boundary.isJoinedCareerXMLStageContextCurrent = nil
SoilNativeSave.current = { mission = mission, mode = "OWN", closed = false }
T.eq("a displaced native save owner immediately removes map read authority", Owner.registry(mission), nil)
Owner.update(mission, 0)
T.eq("a displaced owner retires the map startup row", Owner.active, nil)
SoilNativeSave.current = boundary

Owner.close(mission)
local before = calls
g_server = nil
T.eq("remote client cannot create server fine-grid state", Owner.start(mission, manager), false)
T.eq("remote client made no owner call", calls, before)
g_server = original.server or {}

local disabled = { soilSystem = soil, settings = { enabled = false }, soilLoadState = "VALID", soilLoadWinner = "XML" }
T.eq("disabled Soil does not start fine-grid preparation", Owner.start(mission, disabled), false)
T.eq("disabled Soil made no owner call", calls, before)

local unresolved = { soilSystem = soil, settings = { enabled = true },
    soilLoadState = "PENDING_RETRY", soilLoadWinner = nil }
T.eq("unresolved scalar load is not upgraded into map authority", Owner.start(mission, unresolved), false)
T.eq("unresolved load made no owner call", calls, before)

local wrongMission = { missionInfo = { savegameDirectory = "other-save" } }
T.eq("old mission cannot start against a replacement current mission", Owner.start(wrongMission, manager), false)
T.eq("mismatched mission made no owner call", calls, before)

local other = { missionInfo = { savegameDirectory = "other-save" } }
SoilNativeSave.current = { mission = other, mode = "OWN", closed = false }
soil.fineGridRegistry = nil
local waiting, waitingState = Owner.start(mission, manager)
T.eq("mismatched save owner stays waiting without preparing", waiting, true)
T.eq("mismatched save owner reports a wait", waitingState, "WAITING_FOR_SAVE_OWNER")
T.eq("mismatched save owner made no prepare call", calls, before)
Owner.close(mission)

-- A fresh mission can own its own new boundary after exact teardown.
local nextMission = { missionInfo = { savegameDirectory = "restart-save" } }
local nextSoil = { isInitialized = true }
local nextManager = { soilSystem = nextSoil, settings = { enabled = true },
    soilLoadState = "NONE", soilLoadWinner = "NEW" }
local nextBoundary = { mission = nextMission, mode = "OWN", closed = false }
local nextRegistry = { cells = { ["1:1"] = 0 } }
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager = nextBoundary, nextMission, nextManager
SoilFineGridSave.prepareForMission = function(m, s, b)
    calls = calls + 1
    if m == nextMission and s == nextSoil and b == nextBoundary then
        s.fineGridRegistry = nextRegistry
        return nextRegistry
    end
    return nil, "BUNDLE_AUTHORITY_UNAVAILABLE"
end
SoilFineGridSave.isLiveRegistry = function(m, s, r)
    return m == nextMission and s == nextSoil and r == nextRegistry
end
T.eq("fresh mission restart can establish its own registry", Owner.start(nextMission, nextManager), true)
T.eq("old career registry is never exposed to the new mission", Owner.registry(mission), nil)
T.eq("fresh mission has only its own registry", Owner.registry(nextMission), nextRegistry)
Owner.close(nextMission)

-- The terminal reason must survive owner retirement and be consumable once.
local heldSoil = { isInitialized = true }
local heldManager = { soilSystem = heldSoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "LEDGER" }
local heldMission = { missionInfo = { savegameDirectory = "held-save" } }
local heldBoundary = { mission = heldMission, mode = "JOINED", closed = false }
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager = heldBoundary, heldMission, heldManager
SoilFineGridSave.prepareForMission = function() return nil, "BUNDLE_LEDGER_UNVERIFIED" end
local accepted, heldState = Owner.start(heldMission, heldManager)
T.eq("joined owner refusal remains terminal", accepted, false)
T.eq("joined owner refusal state is retained", heldState, "HELD")
T.eq("terminal hold readback returns the actual save-owner reason",
    Owner.takeTerminalHold(heldMission).reason, "BUNDLE_LEDGER_UNVERIFIED")
T.eq("terminal hold reason is reported only once", Owner.takeTerminalHold(heldMission), nil)
Owner.close(heldMission)

-- Fresh dedicated careers can have a valid native resolver identity before
-- FS25 binds missionInfo.savegameDirectory. Admit only the verified NEW load
-- and keep its first-save lease scoped to one pending candidate/attempt.
do
    local oldClass = FSCareerMissionInfo
    local resolver = function(_, slot) return "fresh-dedicated-slot-" .. tostring(slot) end
    FSCareerMissionInfo = { getSavegameDirectory = resolver }
    local freshInfo = { savegameDirectory = nil, isValid = false, savegameIndex = 9,
        getSavegameDirectory = resolver }
    local freshMission = { missionInfo = freshInfo, terrainSize = 2048 }
    local freshSoil = { isInitialized = true }
    local freshManager = { soilSystem = freshSoil, settings = { enabled = true },
        soilLoadState = "NONE", soilLoadWinner = "NEW" }
    local identity = { info = freshInfo, index = 9, directory = resolver(freshInfo, 9) }
    local freshBoundary = { mission = freshMission, mode = "JOINED", closed = false,
        attempt = nil, careerIdentity = identity }
    local pending = { cells = { ["4:4"] = 0 } }
    local sourceLive = true
    local priorCurrent, priorSave = SoilNativeSave.current, SoilFineGridSave
    g_server, g_currentMission, g_SoilFertilityManager = {}, freshMission, freshManager
    g_farmlandManager = { numberOfBits = 8 }
    SoilNativeSave.current = freshBoundary
    SoilFineGridSave = {
        legacyLoadSource = function(m, s, b)
            if m == freshMission and s == freshSoil and b == freshBoundary and sourceLive then
                return "NEW", function(allowSave, context)
                    local validFirstSave = allowSave == true and freshInfo.isValid == true
                        and type(context) == "table" and context.mission == freshMission
                        and context.careerSave == freshInfo and context.ownBoundary ~= true
                        and type(context.controller) == "table"
                        and context.controller.currentSavegame == freshInfo
                        and context.controller.isSavingGame == true
                    return sourceLive and freshInfo.savegameDirectory == nil
                        and (freshInfo.isValid == false or validFirstSave)
                        and freshBoundary.careerIdentity == identity
                end
            end
        end,
        prepareForMission = function() return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE" end,
        pendingFirstMigrationRegistry = function(m, s, b)
            if m == freshMission and s == freshSoil and b == freshBoundary then return pending end
        end,
        isLiveRegistry = function(m, s, r) return m == freshMission and s == freshSoil and r == pending end,
    }
    T.eq("fresh career starts only from a resolver-pinned NEW source", Owner.start(freshMission, freshManager), true)
    T.eq("fresh career waits for its first ordinary save", Owner.active.state, "WAITING_FOR_FIRST_SAVE")
    freshInfo.isValid = true -- FS25 marks the career valid before the first joined save.
    local context = { mission = freshMission, careerSave = freshInfo,
        controller = { currentSavegame = freshInfo, isSavingGame = true }, attemptId = 17,
        stagingDirectory = "fresh-dedicated-slot-9/temp", results = {}, ownBoundary = false }
    local lease, final = Owner.pinFreshFirstSave(freshMission, freshInfo, context)
    T.eq("first-save pin returns only the native resolver's final directory", final, identity.directory)
    T.eq("first-save lease is available for the exact pending candidate", type(lease), "function")
    freshInfo.savegameDirectory = context.stagingDirectory
    T.eq("the matching staged callback keeps its fresh lease", lease(), true)
    freshInfo.savegameDirectory = "foreign-stage"
    T.eq("a displaced staging path permanently retires the fresh lease", lease(), false)
    Owner.close(freshMission)

    local deniedInfo = { savegameDirectory = nil, isValid = false, savegameIndex = 10,
        getSavegameDirectory = resolver }
    local deniedMission = { missionInfo = deniedInfo, terrainSize = 2048 }
    local deniedSoil = { isInitialized = true }
    local deniedManager = { soilSystem = deniedSoil, settings = { enabled = true },
        soilLoadState = "VALID", soilLoadWinner = "LEDGER" }
    local deniedIdentity = { info = deniedInfo, index = 10, directory = resolver(deniedInfo, 10) }
    local deniedBoundary = { mission = deniedMission, mode = "JOINED", closed = false,
        careerIdentity = deniedIdentity }
    g_currentMission, g_SoilFertilityManager = deniedMission, deniedManager
    SoilNativeSave.current = deniedBoundary
    SoilFineGridSave = { legacyLoadSource = function() return "NEW", function() return true end end }
    T.eq("a saved Ledger career cannot use the fresh no-directory route",
        Owner.start(deniedMission, deniedManager), false)
    T.eq("rejected fresh-path candidates never enter map preparation", Owner.active, nil)
    Owner.close(deniedMission)
    SoilNativeSave.current, SoilFineGridSave = priorCurrent, priorSave
    FSCareerMissionInfo = oldClass
end

-- Preparation runs from the normal per-update hook. A small time budget can
-- spend several pages in one frame, with a hard page cap if the clock is coarse.
local savedClock, frameClock, tick = getTimeSec, 0, 0.0001
getTimeSec = function() frameClock = frameClock + tick; return frameClock end
Owner.WORK_BUDGET_SEC, Owner.MAX_STEPS_PER_UPDATE, Owner.INTERVAL_MS = 0.00025, 4, 0
T.eq("migration has no fixed inter-page idle interval", Owner.INTERVAL_MS, 0)
local paceCalls = 0
local paceMission = { missionInfo = { savegameDirectory = "paced-migration-save" } }
local paceSoil = { isInitialized = true }
local paceManager = { soilSystem = paceSoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "XML" }
local paceBoundary = { mission = paceMission, mode = "JOINED", closed = false }
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager = paceBoundary, paceMission, paceManager
SoilFineGridSave.prepareForMission = function() paceCalls = paceCalls + 1; return nil, "LEGACY_MIGRATION_STAGING" end
local paced, pacedState = Owner.start(paceMission, paceManager)
T.eq("paced startup enters sliced preparation", pacedState, "WAITING_FOR_SAVE")
T.eq("initial preparation performs one slice", paceCalls, 1)
local _, pacedAfter = Owner.update(paceMission, 0)
T.eq("the next ordinary frame advances without waiting for 50 ms", pacedAfter, "WAITING_FOR_SAVE")
T.eq("time budget admits only the pages that fit", paceCalls, 4)
T.ok("owner measures complete update time", (Owner.active.worstUpdateSec or 0) > 0)
tick = 0
local beforeCap = paceCalls
Owner.update(paceMission, 1000)
T.eq("a coarse timer still stops at the hard per-update page cap",
    paceCalls - beforeCap, Owner.MAX_STEPS_PER_UPDATE)
Owner.close(paceMission)
getTimeSec = savedClock

-- An observed N/P/K edit during legacy conversion invalidates that candidate,
-- but does not make an ordinary career terminally held. Rebuild only after the
-- source revision has stayed quiet for the bounded debounce window.
local retryCalls, retryOpenCount, migrationRead = 0, 0, nil
local retryRegistry = { cells = { ["8:8"] = 64 } }
local retryMaps = setmetatable({ available = true, terrainSize = 2048, resolution = 1024, layers = {} },
    { __index = SoilValueMaps })
retryMaps.testRaw = { [4] = 128, [5] = 128, [6] = 128 }
for i, key in ipairs({ "nitrogen", "phosphorus", "potassium" }) do
    local handle = i + 3
    retryMaps.layers[key] = { bvm = handle, channels = 8, loaded = true,
        def = SoilValueMaps.LAYER_DEFS[i], modifier = {
            setParallelogramWorldCoords = function() end,
            executeSet = function(_, raw) retryMaps.testRaw[handle] = raw end,
        } }
end
retryMaps._markSyncDirtyZ = function() end
local savedCoordType, savedReadSize, savedReadChannels, savedReadPoint =
    DensityCoordType, getBitVectorMapSize, getBitVectorMapNumChannels, getBitVectorMapPoint
DensityCoordType = { POINT_POINT_POINT = 1 }
getBitVectorMapSize = function() return 1024, 1024 end
getBitVectorMapNumChannels = function() return 8 end
getBitVectorMapPoint = function(handle) return retryMaps.testRaw[handle] end
retryMaps:establishGrowthInputRevisions({ 7 })
local retrySoil = { isInitialized = true, valueMaps = retryMaps }
local retryManager = { soilSystem = retrySoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "XML" }
local retryMission = { missionInfo = { savegameDirectory = "nutrient-retry-save" }, terrainSize = 2048 }
local retryBoundary = { mission = retryMission, mode = "OWN", closed = false }
g_currentMission, g_SoilFertilityManager, g_farmlandManager = retryMission, retryManager, { numberOfBits = 8 }
SoilNativeSave = { current = retryBoundary }
SoilFineGridSave.prepareForMission = function()
    retryCalls = retryCalls + 1
    if retryCalls == 1 then
        migrationRead = retryMaps:openLegacyNutrientRead({ origin = "CENTRED", cellSize = 2,
            terrainSize = 2048, dim = 1024 })
        retryOpenCount = retryOpenCount + 1
        return nil, "LEGACY_MIGRATION_STAGING"
    end
    if retryCalls == 2 then
        if migrationRead == nil or migrationRead.verify() then return nil, "MIGRATION_SOURCE_SHOULD_BE_STALE" end
        return nil, "LEGACY_NUTRIENT_CHANGED"
    end
    migrationRead = retryMaps:openLegacyNutrientRead({ origin = "CENTRED", cellSize = 2,
        terrainSize = 2048, dim = 1024 })
    retryOpenCount = retryOpenCount + 1
    if migrationRead == nil or migrationRead.verify() ~= true then return nil, "FRESH_SOURCE_UNVERIFIED" end
    retryRegistry.cells.nitrogen = migrationRead.read(4, 4).nitrogen
    retrySoil.fineGridRegistry = retryRegistry
    return retryRegistry
end
SoilFineGridSave.isLiveRegistry = function(_, candidateSoil, candidateRegistry)
    return candidateSoil == retrySoil and candidateRegistry == retryRegistry
end
local stableReader = retryMaps:openLegacyNutrientRead({ origin = "CENTRED", cellSize = 2,
    terrainSize = 2048, dim = 1024 })
local initialNutrientRevision = retryMaps:getLegacyNutrientRevision()
retryMaps:_observeGrowthWrite("compaction", SoilValueMaps.GROWTH_WRITE_EXECUTED)
T.eq("unrelated compaction leaves the NPK reader current", stableReader.verify(), true)
retryMaps:_observeGrowthWrite("nitrogen", SoilValueMaps.GROWTH_WRITE_REFUSED)
T.eq("refused N intent does not stale the NPK reader", stableReader.verify(), true)
T.eq("no-op and unrelated changes leave the NPK sequence unchanged",
    retryMaps:getLegacyNutrientRevision(), initialNutrientRevision)
local _, retryState = Owner.start(retryMission, retryManager)
T.eq("ordinary startup stages one coherent NPK reader", retryState, "WAITING_FOR_SAVE")
T.eq("the first staged conversion owns exactly one source snapshot", retryOpenCount, 1)
local stagedRevision = retryMaps:getLegacyNutrientRevision()
retryMaps:writeValueAtWorld("nitrogen", -1015, -1017, 75, 0.5)
T.eq("the real public N writer advances the NPK source generation",
    retryMaps:getLegacyNutrientRevision(), stagedRevision + 1)
T.eq("the staged source becomes stale before the owner retries", migrationRead.verify(), nil)
local _, changedState = Owner.update(retryMission, 500)
T.eq("the interrupted scan is discarded and remains preparing", changedState, "PREPARING")
T.eq("only the first source was opened before invalidation", retryOpenCount, 1)
T.eq("the legitimate write does not create a terminal hold", Owner.takeTerminalHold(retryMission), nil)
Owner.update(retryMission, 500)
retryMaps:writeValueAtWorld("phosphorus", -1015, -1017, 35, 0.5)
for _ = 1, 4 do Owner.update(retryMission, 500) end
T.eq("later activity cannot cause rapid repeated scan attempts", retryCalls, 2)
local _, retryReadyState = Owner.update(retryMission, 500)
T.eq("stable source is retried after the bounded quiet interval", retryReadyState, "READY")
T.eq("only one fresh candidate is built after nutrient activity settles", retryCalls, 3)
T.eq("a single replacement source was opened after the quiet window", retryOpenCount, 2)
T.eq("the fresh ordinary-save candidate is readable", Owner.registry(retryMission), retryRegistry)
T.eq("the fresh candidate records the post-update native source", retryRegistry.cells.nitrogen,
    migrationRead.read(4, 4).nitrogen)
Owner.close(retryMission)

local churnCalls = 0
retrySoil.fineGridRegistry = nil
SoilFineGridSave.prepareForMission = function()
    churnCalls = churnCalls + 1
    return nil, "LEGACY_NUTRIENT_CHANGED"
end
local _, churnState = Owner.start(retryMission, retryManager)
T.eq("repeatedly changing NPK source begins a delayed retry", churnState, "PREPARING")
local function advanceQuietWindow()
    Owner.update(retryMission, Owner.NUTRIENT_RETRY_QUIET_MS)
end
advanceQuietWindow()
T.eq("first fresh-generation restart is attempted after quiet", churnCalls, 2)
advanceQuietWindow()
T.eq("second fresh-generation restart is attempted after quiet", churnCalls, 3)
advanceQuietWindow()
T.eq("continued source churn stops bounded retries", Owner.active, nil)
T.eq("continued source churn fails closed with a specific terminal reason",
    Owner.takeTerminalHold(retryMission).reason, "LEGACY_NUTRIENT_UNSTABLE")
T.eq("a held unstable source is not rescanned automatically", Owner.update(retryMission, 500), nil)

-- Mission00:onStartMission is invoked by MPLoadingScreen:onClickOk before
-- that screen is hidden. The migration can therefore finish before the first
-- in-world update, while still retaining one bounded Owner.update slice per
-- pump and the normal READY/live-owner promotion.
local preCalls, preRegistry = 0, { cells = { ["2:3"] = 17 } }
local preMission = { missionInfo = { savegameDirectory = "pre-game-migration-save" } }
local preSoil = { isInitialized = true }
local preManager = { soilSystem = preSoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "LEDGER" }
local preBoundary = { mission = preMission, mode = "OWN", closed = false }
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager = preBoundary, preMission, preManager
SoilFineGridSave.prepareForMission = function(_, candidateSoil)
    preCalls = preCalls + 1
    if preCalls <= 6 then return nil, "LEGACY_MIGRATION_STAGING" end
    candidateSoil.fineGridRegistry = preRegistry
    return preRegistry
end
SoilFineGridSave.isLiveRegistry = function(_, candidateSoil, candidateRegistry)
    return candidateSoil == preSoil and candidateRegistry == preRegistry
end
local savedWorkBudget, savedPumpLimit = Owner.WORK_BUDGET_SEC, Owner.MAX_PRE_GAME_PUMPS
Owner.WORK_BUDGET_SEC, Owner.MAX_PRE_GAME_PUMPS = 0, 20
local prepared, preparedState = Owner.prepareBeforeGameplay(preMission, preManager)
T.eq("normal loading-screen startup drains migration before gameplay", prepared, true)
T.eq("pre-game preparation exposes only the verified live registry", preparedState, "READY")
T.eq("pre-game preparation reaches the real save-owner positive", preCalls, 7)
T.eq("pre-game preparation retains exact mission/owner binding", Owner.registry(preMission), preRegistry)
local preCallsAtReady = preCalls
T.eq("post-ready mission update does not rescan or restage", Owner.update(preMission, 16), true)
T.eq("no migration work spills into the first gameplay update", preCalls, preCallsAtReady)
Owner.close(preMission)

-- A first migration can be fully prepared and registered while its first
-- ordinary career save is still pending. It is not map authority until the
-- real save owner commits the candidate.
local firstSaveCalls, firstSaveCandidate = 0, { cells = { ["4:5"] = 0 } }
local firstSaveMission = { missionInfo = { savegameDirectory = "first-save-pending", savegameIndex = 9 } }
local firstSaveSoil = { isInitialized = true }
local firstSaveManager = { soilSystem = firstSaveSoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "LEDGER" }
local firstSaveBoundary = { mission = firstSaveMission, mode = "JOINED", closed = false }
firstSaveBoundary.careerIdentity = { info = firstSaveMission.missionInfo,
    index = 9, directory = "first-save-pending" }
local firstSaveRegistered = true
local firstSaveStage, firstSaveAttempt = "first-save-pending/staging", {}
firstSaveBoundary.isJoinedCareerXMLStageContextCurrent = function(candidate, career)
    if candidate ~= firstSaveBoundary or career ~= firstSaveMission.missionInfo
        or firstSaveBoundary.attempt ~= firstSaveAttempt
        or career.savegameDirectory ~= firstSaveStage then return false end
    return true, "first-save-pending", firstSaveStage, 1, "BEGUN"
end
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager =
    firstSaveBoundary, firstSaveMission, firstSaveManager
SoilFineGridSave.prepareForMission = function()
    firstSaveCalls = firstSaveCalls + 1
    return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE"
end
SoilFineGridSave.pendingFirstMigrationRegistry = function(mission, soil, boundary)
    local atFinal = boundary == firstSaveBoundary and boundary.attempt == nil
        and mission.missionInfo.savegameDirectory == "first-save-pending"
    local atStaging = boundary == firstSaveBoundary and boundary.attempt == firstSaveAttempt
        and mission.missionInfo.savegameDirectory == firstSaveStage
    if firstSaveRegistered and mission == firstSaveMission and soil == firstSaveSoil
        and boundary == firstSaveBoundary and soil.fineGridRegistry == nil and not boundary.closed
        and (atFinal or atStaging) then
        return firstSaveCandidate
    end
end
SoilFineGridSave.isLiveRegistry = function(mission, soil, registry)
    return mission == firstSaveMission and soil == firstSaveSoil
        and registry == firstSaveCandidate and soil.fineGridRegistry == registry
end
local pendingPrepared, pendingState = Owner.prepareBeforeGameplay(firstSaveMission, firstSaveManager)
T.eq("a registered first-save candidate completes preparation without claiming readiness", pendingPrepared, true)
T.eq("the pre-game outcome names the normal first-save wait", pendingState, "WAITING_FOR_FIRST_SAVE")
T.eq("the candidate remains private before its ordinary save", Owner.registry(firstSaveMission), nil)
T.eq("the exact pending candidate is pinned to the save owner", Owner.active.pendingRegistry, firstSaveCandidate)
local firstSaveCallsAtPending = firstSaveCalls
local _, stillPending = Owner.update(firstSaveMission, 16)
T.eq("a healthy pending participant waits without restarting migration", stillPending, "WAITING_FOR_FIRST_SAVE")
T.eq("gameplay updates do no migration or save preparation work", firstSaveCalls, firstSaveCallsAtPending)
firstSaveBoundary.attempt = firstSaveAttempt
firstSaveMission.missionInfo.savegameDirectory = firstSaveStage
local _, stagedPending = Owner.update(firstSaveMission, 16)
T.eq("exact active save owner permits its temporary staging path", stagedPending, "WAITING_FOR_FIRST_SAVE")
T.eq("temporary redirection keeps the candidate private", Owner.registry(firstSaveMission), nil)
firstSaveBoundary.attempt = nil
firstSaveMission.missionInfo.savegameDirectory = "first-save-pending"
firstSaveSoil.fineGridRegistry = firstSaveCandidate
local _, committedState = Owner.update(firstSaveMission, 16)
T.eq("the ordinary save publication promotes the live owner", committedState, "READY")
T.eq("only the committed registry becomes visible", Owner.registry(firstSaveMission), firstSaveCandidate)
Owner.close(firstSaveMission)

local lostSaveMission = { missionInfo = { savegameDirectory = "first-save-owner-lost" } }
local lostSaveSoil = { isInitialized = true }
local lostSaveManager = { soilSystem = lostSaveSoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "LEDGER" }
local lostSaveBoundary = { mission = lostSaveMission, mode = "JOINED", closed = false }
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager =
    lostSaveBoundary, lostSaveMission, lostSaveManager
SoilFineGridSave.prepareForMission = function() return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE" end
SoilFineGridSave.pendingFirstMigrationRegistry = function(mission, soil, boundary)
    if mission == lostSaveMission and soil == lostSaveSoil and boundary == lostSaveBoundary then return firstSaveCandidate end
end
local lostPrepared, lostState = Owner.prepareBeforeGameplay(lostSaveMission, lostSaveManager)
T.eq("a stable registered owner also permits the missing first-save state", lostPrepared, true)
T.eq("the pending first-save state remains distinct", lostState, "WAITING_FOR_FIRST_SAVE")
lostSaveBoundary.closed = true
local stillOwned, lostOwnerState = Owner.update(lostSaveMission, 16)
T.eq("lost first-save authority cannot promote or keep waiting", stillOwned, false)
T.eq("loss of the pending owner is held", lostOwnerState, "HELD")
T.eq("lost owner keeps the precise terminal reason",
    Owner.takeTerminalHold(lostSaveMission).reason, "FIRST_MIGRATION_SAVE_OWNER_LOST")
T.eq("lost owner never exposes its candidate", Owner.registry(lostSaveMission), nil)
Owner.close(lostSaveMission)

local driftMission = { missionInfo = { savegameDirectory = "first-save-permanent-scope" } }
local driftSoil = { isInitialized = true }
local driftManager = { soilSystem = driftSoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "LEDGER" }
local driftBoundary = { mission = driftMission, mode = "OWN", closed = false }
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager = driftBoundary, driftMission, driftManager
SoilFineGridSave.prepareForMission = function() return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE" end
SoilFineGridSave.pendingFirstMigrationRegistry = function(mission, soil, boundary)
    if mission == driftMission and soil == driftSoil and boundary == driftBoundary
        and mission.missionInfo.savegameDirectory == "first-save-permanent-scope" and boundary.attempt == nil then
        return firstSaveCandidate
    end
end
local driftPrepared = Owner.prepareBeforeGameplay(driftMission, driftManager)
T.eq("ordinary path is also prepared before the permanent-scope control", driftPrepared, true)
driftMission.missionInfo.savegameDirectory = "foreign-career-directory"
local driftOwned, driftState = Owner.update(driftMission, 16)
T.eq("permanent career-directory drift cannot use the temporary-save exception", driftOwned, false)
T.eq("permanent career-directory drift remains held", driftState, "HELD")
T.eq("permanent drift is recorded as a scope change",
    Owner.takeTerminalHold(driftMission).reason, "STARTUP_SCOPE_CHANGED")
T.eq("permanent drift never reveals its candidate", Owner.registry(driftMission), nil)
Owner.close(driftMission)

-- If the elected writer cannot be established, the load-screen path retires
-- the optional map owner; it must not leave a full conversion queued for play.
local unavailableCalls = 0
local unavailableMission = { missionInfo = { savegameDirectory = "pre-game-owner-unavailable" } }
local unavailableSoil = { isInitialized = true }
local unavailableManager = { soilSystem = unavailableSoil, settings = { enabled = true },
    soilLoadState = "VALID", soilLoadWinner = "XML" }
local unavailableBoundary = { mission = unavailableMission, mode = "JOINED", closed = false }
SoilNativeSave.current, g_currentMission, g_SoilFertilityManager =
    unavailableBoundary, unavailableMission, unavailableManager
SoilFineGridSave.prepareForMission = function()
    unavailableCalls = unavailableCalls + 1
    return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE"
end
SoilFineGridSave.pendingFirstMigrationRegistry = nil
local unavailable, unavailableState = Owner.prepareBeforeGameplay(unavailableMission, unavailableManager)
T.eq("missing save owner refuses pre-game map readiness", unavailable, false)
T.eq("missing save owner returns a held state", unavailableState, "HELD")
T.eq("unready migration is retired before gameplay", Owner.active, nil)
T.ok("the terminal hold retains the exact missing-owner reason",
    Owner.takeTerminalHold(unavailableMission).reason:find("LEGACY_MIGRATION_WAITING_FOR_SAVE", 1, true) ~= nil)
T.eq("the first gameplay update cannot resume the expensive scan", Owner.update(unavailableMission, 16), nil)
T.eq("the refused pre-game scan performed no retry", unavailableCalls, 1)
Owner.MAX_PRE_GAME_PUMPS, Owner.WORK_BUDGET_SEC = savedPumpLimit, savedWorkBudget

DensityCoordType, getBitVectorMapSize, getBitVectorMapNumChannels, getBitVectorMapPoint =
    savedCoordType, savedReadSize, savedReadChannels, savedReadPoint

local source = SOURCE_TEXT["src/main.lua"] or ""
T.ok("normal Mission00 start drains migration before the loading screen exits",
    source:find("sfm:onMissionStarted%(%)[%s%S]-SoilNativeSave%.current%.reconsider[%s%S]-SoilFineGridMissionOwner%.prepareBeforeGameplay", 1) ~= nil)
T.ok("normal start retains backward-compatible fallback for older owner modules",
    source:find("local prepare = SoilFineGridMissionOwner.prepareBeforeGameplay[%s%S]-or SoilFineGridMissionOwner.start", 1) ~= nil)
T.ok("normal mission update advances startup preparation", source:find("SoilFineGridMissionOwner%.update%(mission, dt%)") ~= nil)
T.ok("normal mission teardown closes startup ownership", source:find("SoilFineGridMissionOwner%.close%(mission%)") ~= nil)
T.ok("normal startup logs the one-time terminal hold reason",
    source:find("SoilFineGridMissionOwner%.takeTerminalHold%(mission%)") ~= nil)
T.ok("map startup is not coupled to the gameplay sprayer adapter",
    source:find("pcall(prepare, mission, sfm", 1, true) ~= nil
        and source:find("SoilFineGridMissionOwner%.attachForMission") == nil)

g_server, g_currentMission, g_SoilFertilityManager = original.server, original.mission, original.manager
SoilNativeSave, SoilFineGridSave, SoilFineGrid = original.native, original.save, original.grid
g_farmlandManager = original.farmland
