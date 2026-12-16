SoilFineGridMissionOwner = SoilFineGridMissionOwner or {}

-- This owner prepares the read-only map registry after the ordinary career
-- load and native save boundary exist. It does not install a gameplay writer.
local Owner = SoilFineGridMissionOwner
Owner.active = Owner.active or nil
Owner.terminal = Owner.terminal or nil
-- The owner is called from FSBaseMission.update. Time-budget migration slices
-- in the same update rather than inserting a fixed idle interval between pages.
-- One in-flight page may exceed the budget; the page-count cap remains hard.
Owner.INTERVAL_MS = 0
Owner.WORK_BUDGET_SEC = 0.002
Owner.MAX_STEPS_PER_UPDATE = 4
-- Mission00.onStartMission is called by MPLoadingScreen:onClickOk while the
-- loading screen is still visible. Drain only the legacy migration there so
-- its full scan does not continue as an in-world frame workload. This cap is
-- a fail-closed bound for a broken/stalled preparation, not a larger frame
-- budget; ordinary FSBaseMission.update still uses the small per-frame slice.
Owner.MAX_PRE_GAME_PUMPS = 8192
-- A stale source scan is discarded. Wait for a brief quiet interval before
-- taking a new N/P/K source generation, so normal work remains available and
-- active nutrient updates cannot force a tight full-scan restart loop.
Owner.NUTRIENT_RETRY_QUIET_MS = 2000
-- Permit two fresh generations after invalidation. Repeated live edits must
-- not make this optional startup conversion rescan the field indefinitely.
Owner.NUTRIENT_MAX_RESTARTS = 2

function Owner.clock()
    local clock = getTimeSec
    if type(clock) ~= "function" then return nil end
    local ok, value = pcall(clock)
    if ok and type(value) == "number" and value >= 0 and value < math.huge then return value end
end

function Owner.hold(row, reason)
    local detail = tostring(reason or "STARTUP_UNAVAILABLE")
    if #detail > 192 then detail = detail:sub(1, 192) end
    row.state, row.reason = "HELD", detail
    Owner.terminal = { mission = row.mission, state = row.state, reason = row.reason, reported = false }
    Owner.active = nil
    return false, row.state
end

function Owner.takeTerminalHold(mission)
    local row = Owner.terminal
    if row == nil or row.mission ~= mission or row.reported then return nil end
    row.reported = true
    return { state = row.state, reason = row.reason }
end

function Owner.validLoad(manager, soil)
    if type(manager) ~= "table" or manager.soilSystem ~= soil or type(soil) ~= "table"
        or manager.settings == nil or manager.settings.enabled ~= true or soil.isInitialized ~= true then
        return false
    end
    if manager.soilLoadState == "VALID" then
        return manager.soilLoadWinner == "XML" or manager.soilLoadWinner == "LEDGER"
    end
    return manager.soilLoadState == "NONE" and manager.soilLoadWinner == "NEW"
end

-- StockGuard temporarily redirects an existing career to its staging path.
-- Keep the map owner alive during that exact joined save only; the native
-- save boundary validates the career, controller, participant and attempt.
local function joinedSaveRedirectCurrent(row)
    local boundary, info = row.boundary, row.info
    local identity = type(boundary) == "table" and boundary.careerIdentity or nil
    if row.native ~= SoilNativeSave or type(boundary) ~= "table"
        or row.native.current ~= boundary or boundary.mission ~= row.mission
        or boundary.closed or boundary.mode ~= "JOINED"
        or type(info.savegameDirectory) ~= "string" or info.savegameDirectory == row.directory
        or type(identity) ~= "table" or identity.info ~= info
        or identity.index ~= info.savegameIndex or identity.directory ~= row.directory
        or type(boundary.isJoinedCareerXMLStageContextCurrent) ~= "function" then
        return false
    end
    local ok, live, original, staging, _, phase = pcall(
        boundary.isJoinedCareerXMLStageContextCurrent, boundary, info)
    if not ok then return false, "WITNESS_ERROR" end
    if live ~= true and original == "CAREER_WRITER_CHANGED"
        and type(boundary.isJoinedCareerXMLStageOwnerContextCurrent) == "function" then
        ok, live, original, staging, _, phase = pcall(
            boundary.isJoinedCareerXMLStageOwnerContextCurrent, boundary, info)
        if not ok then return false, "OWNER_WITNESS_ERROR" end
    end
    if live ~= true then
        local reason = type(original) == "string" and original:match("^[A-Z_]+$") and original or "WITNESS_REFUSED"
        return false, reason, type(phase) == "string" and phase:match("^[A-Z_]+$") and phase or nil
    end
    if original ~= row.directory then return false, "ORIGINAL_MISMATCH", phase end
    if staging ~= info.savegameDirectory then return false, "STAGING_MISMATCH", phase end
    if phase ~= "PINNING" and phase ~= "BEGUN" and phase ~= "FROZEN" then
        return false, "PHASE_REFUSED", type(phase) == "string" and phase:match("^[A-Z_]+$") and phase or nil
    end
    return true, nil, phase
end
end

function Owner.current(row, allowVerifiedSaveRedirect)
    local mission, manager, soil = row.mission, row.manager, row.soil
    local freshStillCurrent = false
    if row.fresh == true and row.info.savegameDirectory == nil and allowVerifiedSaveRedirect ~= true
        and type(row.freshCurrent) == "function" then
        local ok, value = pcall(row.freshCurrent)
        freshStillCurrent = ok and value == true
    end
    local pathCurrent
    if row.fresh == true then
        local identity = row.boundary and row.boundary.careerIdentity
        local resolved, directory = false, nil
        local resolver = type(FSCareerMissionInfo) == "table" and FSCareerMissionInfo.getSavegameDirectory
        if type(resolver) == "function" and row.info.getSavegameDirectory == resolver
            and type(identity) == "table" and identity.info == row.info
            and identity.index == row.info.savegameIndex and type(identity.directory) == "string" then
            local ok, value = pcall(resolver, row.info, identity.index)
            resolved, directory = ok and type(value) == "string" and value ~= "", value
        end
        pathCurrent = resolved and directory == row.directory and identity.directory == row.directory
            and (row.info.savegameDirectory == row.directory
                or row.info.savegameDirectory == nil and row.info.isValid == false
                    and freshStillCurrent
                or allowVerifiedSaveRedirect == true)
    else
        pathCurrent = row.info.savegameDirectory == row.directory or joinedSaveRedirectCurrent(row)
    end
    return Owner.active == row and not row.closed and g_server ~= nil
        and g_currentMission == mission and g_SoilFertilityManager == manager
        and manager.soilSystem == soil and Owner.validLoad(manager, soil)
        and mission.missionInfo == row.info
        and pathCurrent
        and mission.terrainSize == row.terrain and g_farmlandManager == row.farmland
        and row.farmland ~= nil and row.farmland.numberOfBits == row.membershipChannels
end

function Owner.boundaryCurrent(row)
    if not Owner.current(row) or SoilNativeSave ~= row.native then return false end
    local boundary = row.native.current
    if boundary ~= row.boundary then
        -- A native owner may be installed/reconsidered after this map owner is
        -- first scheduled. Rebind only before a registry has been published,
        -- and only to a boundary for this exact mission.
        if row.soil.fineGridRegistry ~= nil or type(boundary) ~= "table"
            or boundary.mission ~= row.mission or boundary.closed then return false end
        row.boundary = boundary
    end
    return type(boundary) == "table" and boundary.mission == row.mission
        and not boundary.closed and boundary.attempt == nil
end

function Owner.live(row, registry)
    if registry == nil or not Owner.boundaryCurrent(row) or SoilFineGridSave ~= row.save
        or SoilFineGrid ~= row.grid or row.soil.fineGridRegistry ~= registry then return false end
    local checker = type(row.save.isOwnerReadableRegistry) == "function"
        and row.save.isOwnerReadableRegistry or row.save.isLiveRegistry
    if type(checker) ~= "function" then return false end
    local ok, live = pcall(checker, row.mission, row.soil, registry)
    return ok and live == true and Owner.boundaryCurrent(row)
        and SoilFineGridSave == row.save and SoilFineGrid == row.grid
        and row.soil.fineGridRegistry == registry
end

function Owner.pendingFirstSave(row, expected, allowVerifiedSaveRedirect)
    if expected == nil then return false, "PENDING_EXPECTED_MISSING" end
    if not Owner.current(row, allowVerifiedSaveRedirect) then return false, "PENDING_OWNER_SCOPE" end
    if SoilFineGridSave ~= row.save then return false, "PENDING_SAVE_OWNER_CHANGED" end
    if SoilFineGrid ~= row.grid then return false, "PENDING_GRID_OWNER_CHANGED" end
    if row.native ~= SoilNativeSave or row.native.current ~= row.boundary then
        return false, "PENDING_NATIVE_BOUNDARY_CHANGED"
    end
    if row.boundary.mission ~= row.mission or row.boundary.closed then return false, "PENDING_BOUNDARY_SCOPE" end
    if row.soil.fineGridRegistry ~= nil then return false, "PENDING_ALREADY_PUBLISHED" end
    if type(row.save.pendingFirstMigrationRegistry) ~= "function" then
        return false, "PENDING_READER_UNAVAILABLE"
    end
    local ok, registry, reason = pcall(row.save.pendingFirstMigrationRegistry,
        row.mission, row.soil, row.boundary)
    if not ok then return false, "PENDING_READER_ERROR" end
    if registry == nil then return false, type(reason) == "string" and reason or "PENDING_CANDIDATE_MISSING" end
    if registry ~= expected then return false, "PENDING_CANDIDATE_MISMATCH" end
    if not Owner.current(row, allowVerifiedSaveRedirect) then return false, "PENDING_OWNER_CHANGED_AFTER_READ" end
    if SoilFineGridSave ~= row.save or SoilFineGrid ~= row.grid then return false, "PENDING_MODULE_CHANGED_AFTER_READ" end
    if row.native ~= SoilNativeSave or row.native.current ~= row.boundary then
        return false, "PENDING_BOUNDARY_CHANGED_AFTER_READ"
    end
    if row.soil.fineGridRegistry ~= nil then return false, "PENDING_PUBLISHED_AFTER_READ" end
    return true, "PENDING_CURRENT"
end

-- The first StockGuard save may begin before FS25 binds savegameDirectory.
-- Issue a narrow lease only for the pending NEW migration and the exact
-- resolver-pinned career/staging context; the native participant still proves
-- the actual accepted StockGuard callback and final readback.
function Owner.pinFreshFirstSave(mission, career, context)
    local row = Owner.active
    local freshOk, freshLive = false, false
    if row ~= nil and type(row.freshCurrent) == "function" then
        -- GIANTS marks the career valid before StockGuard opens the first
        -- save attempt. The pinned fresh-scope reader supports this transition
        -- when called with allowSave=true.
        freshOk, freshLive = pcall(row.freshCurrent, true, context)
    end
    if row == nil then return nil, nil, "FRESH_OWNER_MISSING" end
    if row.mission ~= mission or row.fresh ~= true or row.info ~= career then
        return nil, nil, "FRESH_OWNER_IDENTITY"
    end
    if type(context) ~= "table" or context.mission ~= mission or context.careerSave ~= career
        or context.ownBoundary == true or type(context.attemptId) ~= "number"
        or type(context.stagingDirectory) ~= "string" then
        return nil, nil, "FRESH_CONTEXT"
    end
    if career.savegameDirectory ~= nil or career.isValid ~= true then
        return nil, nil, "FRESH_CAREER_STATE"
    end
    if not freshOk or freshLive ~= true then return nil, nil, "FRESH_SOURCE_WITNESS" end
    local pendingCurrent, pendingReason = Owner.pendingFirstSave(row, row.pendingRegistry, true)
    if not pendingCurrent then
        local logger = SoilLogger
        if type(logger) == "table" and type(logger.info) == "function"
            and not row.freshPendingDiagnosticEmitted then
            row.freshPendingDiagnosticEmitted = true
            local safeReason = type(pendingReason) == "string" and pendingReason:match("^[A-Z_]+$")
                and pendingReason or "PENDING_REASON_UNAVAILABLE"
            local boundary = type(row.boundary) == "table" and row.boundary or {}
            local info = type(row.info) == "table" and row.info or {}
            local identity = type(boundary.careerIdentity) == "table" and boundary.careerIdentity or nil
            local nativeBoundaryMatch = type(row.native) == "table" and row.native.current == boundary
            pcall(logger.info, "[SoilFineGrid] fresh first-save pending check (result=REFUSED reason=%s expectedRegistry=%s ownerActive=%s ownerState=%s boundaryMode=%s boundaryMatch=%s boundaryClosed=%s participantActiveType=%s careerValid=%s pathBound=%s identityPresent=%s identityCareer=%s identitySlot=%s)",
                safeReason, tostring(type(row.pendingRegistry) == "table"),
                tostring(Owner.active == row), tostring(row.state), tostring(boundary.mode),
                tostring(nativeBoundaryMatch), tostring(boundary.closed == true), type(boundary.isParticipantActive),
                tostring(info.isValid == true), tostring(info.savegameDirectory ~= nil),
                tostring(identity ~= nil), tostring(identity ~= nil and identity.info == info),
                tostring(identity ~= nil and identity.index == info.savegameIndex))
        end
        return nil, nil, "FRESH_PENDING_REGISTRY"
    end
    local stage, attempt, controller, results = context.stagingDirectory, context.attemptId,
        context.controller, context.results
    local retired = false
    local function current()
        if retired then return false end
        local identity = row.boundary and row.boundary.careerIdentity
        local live = Owner.active == row and not row.closed and Owner.current(row, true)
            and row.fresh == true and row.info == career and row.directory == identity.directory
            and row.boundary.careerIdentity == identity and identity.info == career
            and identity.index == career.savegameIndex and context.mission == mission
            and context.careerSave == career and context.attemptId == attempt
            and context.stagingDirectory == stage and context.controller == controller
            and context.results == results and context.ownBoundary ~= true
            and (career.savegameDirectory == nil or career.savegameDirectory == stage)
            and Owner.pendingFirstSave(row, row.pendingRegistry, true)
        if not live then retired = true end
        return live == true
    end
    if not current() then return nil, nil, "FRESH_LEASE_RECHECK" end
    return current, row.directory
end

function Owner.advance(row)
    local verifiedPendingSave = row.pendingRegistry ~= nil
        and Owner.pendingFirstSave(row, row.pendingRegistry, true)
    if not Owner.current(row) and not verifiedPendingSave then
        return Owner.hold(row, "STARTUP_SCOPE_CHANGED")
    end
    if SoilFineGridSave ~= row.save or SoilFineGrid ~= row.grid then
        return Owner.hold(row, "STARTUP_OWNER_REPLACED")
    end
    if row.soil.fineGridRegistry ~= nil then
        if Owner.live(row, row.soil.fineGridRegistry) then
            row.registry, row.state = row.soil.fineGridRegistry, "READY"
            return true, row.state
        end
        return Owner.hold(row, "BUNDLE_OR_SAVE_OWNER_HELD")
    end
    if row.pendingRegistry ~= nil then
        if verifiedPendingSave or Owner.pendingFirstSave(row, row.pendingRegistry) then
            row.state, row.reason = "WAITING_FOR_FIRST_SAVE", "LEGACY_MIGRATION_WAITING_FOR_SAVE"
            return true, row.state
        end
        return Owner.hold(row, "FIRST_MIGRATION_SAVE_OWNER_LOST")
    end
    if not Owner.boundaryCurrent(row) then
        row.state = "WAITING_FOR_SAVE_OWNER"
        return true, row.state
    end
    local retry = row.nutrientRetry
    if retry ~= nil then
        local maps = row.soil.valueMaps
        local readOk, revision
        if type(maps) == "table" and type(maps.getLegacyNutrientRevision) == "function" then
            readOk, revision = pcall(maps.getLegacyNutrientRevision, maps)
        end
        if not readOk or type(revision) ~= "number" then
            return Owner.hold(row, "LEGACY_NUTRIENT_RETRY_REVISION_UNAVAILABLE")
        end
        if revision ~= retry.revision then
            retry.revision, retry.quietMs = revision, 0
        else
            retry.quietMs = retry.quietMs + (row.advanceDt or 0)
        end
        row.advanceDt = 0
        if retry.quietMs < Owner.NUTRIENT_RETRY_QUIET_MS then
            row.state, row.reason = "PREPARING", "LEGACY_NUTRIENT_CHANGED"
            return true, row.state
        end
        row.nutrientRetry, row.reason = nil, nil
    end
    local ok, registry, reason = pcall(row.save.prepareForMission, row.mission, row.soil, row.boundary)
    if not ok then
        return Owner.hold(row, "PREPARE_FAILED:" .. tostring(registry))
    end
    if not Owner.current(row) or not Owner.boundaryCurrent(row) then
        return Owner.hold(row, "STARTUP_SCOPE_CHANGED_DURING_PREPARE")
    end
    if Owner.live(row, registry) then
        row.registry, row.state, row.reason = registry, "READY", nil
        return true, row.state
    end
    row.reason = reason
    if reason == "LEGACY_NUTRIENT_CHANGED" then
        local restarts = row.nutrientRestartCount or 0
        if restarts >= Owner.NUTRIENT_MAX_RESTARTS then
            return Owner.hold(row, "LEGACY_NUTRIENT_UNSTABLE")
        end
        local maps = row.soil.valueMaps
        local readOk, revision
        if type(maps) == "table" and type(maps.getLegacyNutrientRevision) == "function" then
            readOk, revision = pcall(maps.getLegacyNutrientRevision, maps)
        end
        if readOk and type(revision) == "number" then
            row.nutrientRestartCount = restarts + 1
            row.nutrientRetry = { revision = revision, quietMs = 0 }
            row.state = "PREPARING"
            return true, row.state
        end
    end
    if reason == "LEGACY_MIGRATION_WAITING_FOR_SAVE" then
        local pendingOk, pendingRegistry = pcall(row.save.pendingFirstMigrationRegistry,
            row.mission, row.soil, row.boundary)
        if pendingOk and pendingRegistry ~= nil and Owner.pendingFirstSave(row, pendingRegistry) then
            row.pendingRegistry = pendingRegistry
            row.state, row.reason = "WAITING_FOR_FIRST_SAVE", reason
            return true, row.state
        end
        return Owner.hold(row, "FIRST_MIGRATION_SAVE_OWNER_UNVERIFIED:" .. tostring(reason))
    end
    if reason == "BUNDLE_AUTHORITY_UNAVAILABLE"
        or reason == "LEGACY_MIGRATION_STAGING" or reason == "BUNDLE_ABSENT" then
        row.state = "WAITING_FOR_SAVE"
        return true, row.state
    end
    if type(reason) == "string" and reason:find("^LEGACY_MIGRATION_") then
        row.state = "PREPARING"
        return true, row.state
    end
    return Owner.hold(row, reason or "PREPARE_REFUSED")
end

function Owner.start(mission, manager)
    if mission == nil or g_server == nil or g_currentMission ~= mission then
        return false, "STARTUP_SCOPE_UNAVAILABLE"
    end
    local soil = type(manager) == "table" and manager.soilSystem or nil
    if not Owner.validLoad(manager, soil) then return false, "STARTUP_LOAD_UNVERIFIED" end
    local info, farmland = mission.missionInfo, g_farmlandManager
    if type(info) ~= "table" or type(farmland) ~= "table"
        or type(farmland.numberOfBits) ~= "number" then
        return false, "STARTUP_SCOPE_UNAVAILABLE"
    end
    Owner.terminal = nil
    if Owner.active ~= nil and Owner.active.mission == mission and Owner.active.manager == manager
        and Owner.active.soil == soil then
        return Owner.advance(Owner.active)
    end
    if Owner.active ~= nil then Owner.close(Owner.active.mission) end
    local native, save, grid = SoilNativeSave, SoilFineGridSave, SoilFineGrid
    if type(native) ~= "table" or type(save) ~= "table" or type(grid) ~= "table" then
        return false, "STARTUP_OWNER_UNAVAILABLE"
    end
    local directory, freshCurrent, fresh = info.savegameDirectory, nil, false
    if type(directory) ~= "string" or directory == "" then
        local boundary = native.current
        local winner, current
        if type(save.legacyLoadSource) == "function" then
            local sourceOk
            sourceOk, winner, current = pcall(save.legacyLoadSource, mission, soil, boundary)
            if not sourceOk then winner, current = nil, nil end
        end
        local identity = type(boundary) == "table" and boundary.careerIdentity or nil
        local resolver = type(FSCareerMissionInfo) == "table" and FSCareerMissionInfo.getSavegameDirectory
        if info.isValid ~= false or manager.soilLoadState ~= "NONE" or manager.soilLoadWinner ~= "NEW"
            or type(current) ~= "function" or winner ~= "NEW"
            or type(identity) ~= "table" or identity.info ~= info or identity.index ~= info.savegameIndex
            or type(identity.directory) ~= "string" or identity.directory == ""
            or type(resolver) ~= "function" or info.getSavegameDirectory ~= resolver then
            return false, "STARTUP_SCOPE_UNAVAILABLE"
        end
        local ok, resolved = pcall(resolver, info, identity.index)
        local currentOk, currentLive = pcall(current)
        if not ok or resolved ~= identity.directory or not currentOk or currentLive ~= true then
            return false, "STARTUP_SCOPE_UNAVAILABLE"
        end
        directory, freshCurrent, fresh = identity.directory, current, true
    end
    local row = { mission = mission, manager = manager, soil = soil, info = info,
        directory = directory, fresh = fresh, freshCurrent = freshCurrent,
        terrain = mission.terrainSize, farmland = farmland,
        membershipChannels = farmland.numberOfBits, native = native, boundary = native.current,
        save = save, grid = grid,
        state = "STARTING", elapsed = 0 }
    Owner.active = row
    return Owner.advance(row)
end

function Owner.update(mission, dt)
    local row = Owner.active
    if row == nil or row.mission ~= mission or row.closed then return nil end
    row.advanceDt = type(dt) == "number" and math.max(0, dt) or 0
    local startedAt = Owner.clock()
    row.updateStartedAt = startedAt
    local result, state, steps = nil, nil, 0
    repeat
        result, state = Owner.advance(row)
        steps = steps + 1
        if result ~= true
            or row.reason ~= "LEGACY_MIGRATION_STAGING" and row.reason ~= "LEGACY_MIGRATION_VERIFYING"
            or steps >= Owner.MAX_STEPS_PER_UPDATE then break end
        local now = Owner.clock()
        if startedAt == nil or now == nil or now - startedAt >= Owner.WORK_BUDGET_SEC then break end
    until false
    local finishedAt = Owner.clock()
    if startedAt ~= nil and finishedAt ~= nil and finishedAt >= startedAt then
        local elapsed = finishedAt - startedAt
        row.worstUpdateSec = math.max(row.worstUpdateSec or 0, elapsed)
    end
    row.updateStartedAt = nil
    return result, state
end

function Owner.prepareBeforeGameplay(mission, manager)
    local startedAt = Owner.clock()
    local accepted, state = Owner.start(mission, manager)
    local pumps = 0
    local function finish(ok, result)
        local endedAt = Owner.clock()
        local elapsed = startedAt ~= nil and endedAt ~= nil and endedAt >= startedAt
            and endedAt - startedAt or 0
        if SoilLogger ~= nil and type(SoilLogger.info) == "function" then
            SoilLogger.info("[SoilFineGrid] pre-game preparation outcome=%s state=%s wait=%.3fs pumps=%d",
                not ok and "NOT_READY" or result == "READY" and "READY" or "PREPARED",
                tostring(result), elapsed, pumps)
        end
        return ok, result
    end
    if not accepted then return finish(false, state) end
    if state == "READY" then return finish(true, state) end
    if state == "WAITING_FOR_FIRST_SAVE" then return finish(true, state) end

    while pumps < Owner.MAX_PRE_GAME_PUMPS do
        local row = Owner.active
        if row == nil or row.mission ~= mission then
            return finish(false, state or "OWNER_RETIRED")
        end
        if (row.state == "PREPARING" or row.state == "WAITING_FOR_SAVE")
            and (row.reason == "LEGACY_MIGRATION_STAGING"
                or row.reason == "LEGACY_MIGRATION_VERIFYING") then
            pumps = pumps + 1
            accepted, state = Owner.update(mission, 0)
            if accepted == false then return finish(false, state) end
            if state == "READY" then return finish(true, state) end
            if state == "WAITING_FOR_FIRST_SAVE" then return finish(true, state) end
        elseif row.state == "WAITING_FOR_SAVE" and row.soil.fineGridRegistry ~= nil
            and Owner.live(row, row.soil.fineGridRegistry) then
            -- Registration completed during the preceding bounded step. Let
            -- the normal owner path promote the verified live registry.
            pumps = pumps + 1
            accepted, state = Owner.update(mission, 0)
            if accepted == false then return finish(false, state) end
            if state == "READY" then return finish(true, state) end
        else
            local reason = row.reason or row.state or "PREPARATION_NOT_READY"
            Owner.hold(row, "PRE_GAME_" .. tostring(reason))
            return finish(false, "HELD")
        end
    end

    local row = Owner.active
    if row ~= nil and row.mission == mission then Owner.hold(row, "PRE_GAME_BUDGET_EXCEEDED") end
    return finish(false, "HELD")
end

function Owner.registry(mission)
    local row = Owner.active
    if row == nil or row.mission ~= mission or row.state ~= "READY"
        or not Owner.live(row, row.registry) then return nil end
    return row.registry
end

function Owner.close(mission)
    local row = Owner.active
    if row == nil or row.mission ~= mission then
        if Owner.terminal ~= nil and Owner.terminal.mission == mission then Owner.terminal = nil end
        return true
    end
    row.closed, row.state, row.registry = true, "CLOSED", nil
    Owner.active = nil
    if Owner.terminal ~= nil and Owner.terminal.mission == mission then Owner.terminal = nil end
    return true
end
