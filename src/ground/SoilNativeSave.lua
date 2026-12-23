-- =========================================================
-- FS25_SoilFertilizer - Soil's own native save boundary (GROUND-CONDITION-CONTRACT 6)
-- =========================================================
-- GROUND-CONDITION-CONTRACT v1.5 section 6 (:96) and the single preparation owner (:112);
-- SG-2 v2.3 :818-836 ("Soil-alone uses one Soil-owned equivalent for its two participants,
-- not one wrapper per domain"), with the SG-2 source and binding contract used as the
-- build specification, not an install dependency (:96). It is StockGuard's
-- SG_NATIVE_MATERIAL_SAVE_V1 (SG2-4a, FS25_StockGuard src/native/SGNativeMaterialSave.lua)
-- carried into Soil for the case where StockGuard does not own the boundary.
--
-- THE GAP. Soil writes its condition layers (materialAge, materialWetness and the ground
-- membership index, GRLE bit vector maps) inside the career XML chain, through
-- saveSoilData from the FSCareerMissionInfo.saveToXMLFile append. The terrain height image
-- those layers describe is written later: in a nonblocking save the controller only QUEUES
-- the height preparation (SavegameController.lua:556-568) and the game keeps running until
-- that task comes round. This boundary prepares the height image at the end of the same
-- chain, so the layers and the image describe one moment.
--
-- ONE OWNER AT A TIME (GCC :112, SG-2 :818). "Soil joins the attemptId through StockGuard's
-- boundary callback without installing a second wrap. Soil installs its own narrow boundary
-- only when StockGuard is absent at install, and releases it if StockGuard later appears
-- with that capability." So, per mission (installForMission):
--   * StockGuard present with nativeMaterialSave = 1 (getCapabilities on its mission handle):
--     Soil's participants register through registerNativeSaveParticipant and Soil installs
--     NOTHING on the controller. A refused registration leaves Soil's enhancement
--     unavailable; it never authorizes a second wrapper (:818).
--   * otherwise Soil installs its own boundary;
--   * StockGuard gaining the capability later (checked at mission start and at the start of
--     every save Soil's own boundary sees) releases Soil's: each wrapper still on top of the
--     controller method is unlinked, and one a later wrapper sits above becomes a pure
--     pass-through. That state lives in this module, never as a marker on SavegameController,
--     an engine class that outlives a mods reload (the GroundTipGate stacking form,
--     src/hooks/GroundTipGate.lua:19-28).
--
--   THE ATTEMPT. SavegameController:onSaveStartComplete (:373) is wrapped on the class; the
--   engine reaches it by name (saveWriteSavegameStart(..., "onSaveStartComplete", self),
--   :726). On a successful start (ERROR_OK with a staging directory) one attempt is
--   allocated from Soil's own counter, every registered participant's beginAttempt runs
--   BEFORE the original controller, and the controller is called exactly once.
--
--   THE FREEZE. For the length of the attempt an instance field on the controller's
--   career save (savegame:saveToXMLFile, :384) wraps the whole chain as it resolved then,
--   and at its END each participant's freezeAfterCareerXML runs: before the controller's
--   direct density-map writes in a blocking save (:400, :415, :560).
--
--   THE IMAGES. A READY answer names its payload file and its exact images. Each must be a
--   file the controller saves itself, under that map id, in its own order (fruit planes
--   and haulms, :392-423, then the height map, :556). An image or a payload file named by
--   two participants invalidates every participant naming it (SG-2 :831).
--
--   THE SAME-CALL PREPARE (nonblocking only). Each distinct image of a READY participant
--   is prepared at the freeze through the engine global, and when the controller's queued
--   closure later asks for that exact map and path, the guard skips that one call; the
--   closure still adds its ordinary SAVE_TASK_DENSITY_MAP (:564-566). A blocking save
--   prepares nothing: its direct writes follow in the same call.
--
--   THE ENGINE GLOBAL. The guard is written into the table that holds the callable,
--   getmetatable(_G).__index (mods.lua:489-495: a mod's _G is its own environment), only
--   while an attempt holds an association, and removed only while it is still ours.
--
--   THE RESULT. SavegameController:onSaveComplete (:672) is observed once per attempt:
--   every participant that began receives finishAttempt(context, errorCode,
--   finalSavegameDirectory), and context.results[id] says what the boundary decided for it.
--
-- NOT HERE: StockGuard's four same-call deferrals (SG-2 :565) are StockGuard's; Soil has no
-- material writer that re-enters the chain, and CD-15's admitted disease mutations
-- invalidate their attempt on re-entry rather than wait (:834). The blocking branch's
-- direct height write stays native.
-- =========================================================

SoilNativeSave = SoilNativeSave or {}
local M = SoilNativeSave
local M_mt = { __index = M }

M.PROFILE = "SOIL_NATIVE_SAVE_V1"
M.READY = "READY"
M.UNAVAILABLE = "UNAVAILABLE"
M.PENDING = "PENDING"
M.GUARDED_GLOBAL = "prepareSaveDensityMapToFile"
M.SUPPORTED_IMAGES = { FRUIT = true, HAULM = true, HEIGHT = true }

M.current = M.current
M.guard = M.guard
M.associations = M.associations or {}
M.logged = M.logged or {}

-- Soil's own wrappers on the controller (module state, never a marker on the engine class):
-- { class, entries = { name -> { original, wrapper, linked } } } while any exists, and whether
-- they run the boundary (false: pure pass-through).
local _wraps = nil
local _active = false
local checkpointAttempts = setmetatable({}, { __mode = "k" })
local coldCareerIdentities = setmetatable({}, { __mode = "k" })
local checkpointWindow
local careerXMLWindow

local function packn(...) return select("#", ...), { ... } end
local function log(fmt, ...) SoilLogger.info("[NativeSave] " .. fmt, ...) end
local function logOnce(key, fmt, ...)
    if M.logged[key] then return end
    M.logged[key] = true
    log(fmt, ...)
end
local function errorOk()
    return Savegame ~= nil and Savegame.ERROR_OK ~= nil and Savegame.ERROR_OK or nil
end

local function checkpointDirectory(path)
    if type(path) == "string" and path ~= "" then
        return path:gsub("\\", "/"):gsub("/+$", "")
    end
end

local function callCheckpointParticipant(attempt, member, phase, directory, callback, ...)
    local previous = checkpointWindow
    local pin = checkpointAttempts[attempt]
    checkpointWindow = phase ~= nil and pin ~= nil and { attempt = attempt, pin = pin,
        id = member.id, spec = member.spec, phase = phase, directory = checkpointDirectory(directory),
        result = pin.results[member.id] } or nil
    local ok, result = pcall(callback, ...)
    checkpointWindow = previous
    return ok, result
end

-- Verify the actual OWN callback window. Participant-supplied context and a
-- READY result by themselves cannot establish that staging or finish ran.
function M:ownsCheckpointCallback(id, spec, context, phase, directory)
    local window = checkpointWindow
    if window == nil or window.id ~= id or not rawequal(window.spec, spec) then return false end
    local pin, attempt = window.pin, window.attempt
    if checkpointAttempts[attempt] ~= pin or pin.owner ~= self or not rawequal(context, pin.context) then return false end
    -- Cleanup may be necessary precisely because live authority changed. Only a
    -- successful FINAL window can validate promotion, even during this dispatch.
    if phase == "FINISH" then
        return attempt.finished and (window.phase == "FINAL" or window.phase == "ABORT")
    end
    if window.phase ~= phase or M.current ~= self or not _active
        or self.closed or self.mode ~= "OWN" or g_currentMission ~= pin.mission or g_server ~= pin.server
        or self.mission ~= pin.mission or rawget(pin.mission, "stockGuard") ~= pin.stockGuard
        or not rawequal(pin.mission.missionInfo, pin.career)
        or not rawequal(self.participants, pin.participants) or not rawequal(pin.participants[id], spec)
        or not rawequal(context, pin.context) or not rawequal(attempt.context, context) or context.attemptId ~= pin.id
        or self.nextAttemptId ~= pin.id or context.mission ~= pin.mission or not rawequal(context.controller, pin.controller)
        or context.careerSave ~= pin.career or pin.career.savegameIndex ~= pin.slot
        or context.stagingDirectory ~= pin.staging or context.results ~= pin.results or context.ownBoundary ~= true
        or not rawequal(pin.results[id], window.result)
        or window.directory == nil or checkpointDirectory(directory) ~= window.directory then return false end
    local staging, current = checkpointDirectory(pin.staging), checkpointDirectory(pin.career.savegameDirectory)
    if phase == "BEGIN" then
        return not attempt.frozen and not attempt.finished and self.attempt == nil
            and window.directory == staging and current == pin.originalDirectory
            and pin.controller.currentSavegame == pin.career
    end
    if phase == "STAGING" then
        return self.attempt == attempt and attempt.frozen and not attempt.finished
            and window.directory == staging and current == staging
    end
    -- The native completion chain may still have the staging redirect on
    -- the career object. A successful callback must return the original slot
    -- directory, including its independently resolved identity when known.
    local original = coldCareerIdentities[self]
    if original ~= nil then
        local identity = original.identity
        if self.careerIdentity ~= identity or pin.careerIdentity ~= identity
            or original.info ~= pin.career or original.index ~= pin.slot
            or identity.info ~= pin.career or identity.index ~= pin.slot
            or pin.career.getSavegameDirectory ~= original.resolver
            or checkpointDirectory(identity.directory) ~= original.directory
            or pin.originalDirectory ~= original.directory then return false end
    end
    return phase == "FINAL" and self.attempt == nil and attempt.finished
        and type(window.result) == "table" and window.result.state == M.READY
        and window.directory == pin.originalDirectory and window.directory ~= staging
        and (current == staging or current == window.directory)
end

-- The scalar writer runs inside the career XML chain, before the fine
-- participant's staging window. A lease expires as soon as that chain returns.
function M:pinCareerXMLStage(career)
    local window = careerXMLWindow
    if window == nil then return nil end
    local pin, attempt = window.pin, window.attempt
    local staging = checkpointDirectory(pin.staging)
    if pin.career ~= career or not pin.originalDirectory or not staging or staging == pin.originalDirectory then return nil end
    local identity = pin.careerIdentity
    local wrapper = attempt.careerWrap
    local retired
    local function current()
        if retired then return false end
        retired = not (careerXMLWindow == window and checkpointAttempts[attempt] == pin
            and _active and M.current == self and pin.owner == self and self.mode == "OWN" and not self.closed
            and self.attempt == attempt and self.nextAttemptId == pin.id and not attempt.frozen and not attempt.finished
            and g_currentMission == pin.mission and g_server == pin.server and self.mission == pin.mission
            and pin.mission.missionInfo == career and rawget(pin.mission, "stockGuard") == pin.stockGuard
            and rawget(pin.controller, "currentSavegame") == career
            and self.careerIdentity == identity and rawget(career, "savegameIndex") == pin.slot
            and (identity == nil or type(identity) == "table" and rawget(identity, "info") == career
                and rawget(identity, "index") == pin.slot
                and checkpointDirectory(rawget(identity, "directory")) == pin.originalDirectory)
            and wrapper ~= nil and attempt.careerWrap == wrapper and wrapper.object == career
            and rawget(career, "saveToXMLFile") == wrapper.wrapper
            and checkpointDirectory(rawget(career, "savegameDirectory")) == staging
            and attempt.context == pin.context and pin.context.careerSave == career
            and pin.context.controller == pin.controller and pin.context.mission == pin.mission
            and pin.context.attemptId == pin.id and pin.context.stagingDirectory == pin.staging
            and pin.context.ownBoundary == true and pin.context.results == pin.results)
        return not retired
    end
    if current() then return current, pin.id, pin.originalDirectory, pin.staging end
end

-- A carry-forward of an existing document additionally needs the original
-- independently resolved by the actual career class before any redirection.
local pinOwnedCareerXMLStage = M.pinCareerXMLStage
function M:pinOriginalCareerXMLStage(career)
    local pin = coldCareerIdentities[self]
    if pin == nil or pin.info ~= career then return nil end
    local lease, id, original, staging = pinOwnedCareerXMLStage(self, career)
    if type(lease) ~= "function" or original ~= pin.directory then return nil end
    local function current()
        return coldCareerIdentities[self] == pin and self.careerIdentity == pin.identity
            and career.getSavegameDirectory == pin.resolver and lease()
    end
    if current() then return current, id, original, staging end
end

-- ---------------------------------------------------------
-- A JOINED save attempt. StockGuard owns the boundary and runs the engine's
-- staged save, so Soil holds no checkpoint attempt of its own there. The
-- ground participant reports the begin, freeze and finish callbacks that
-- StockGuard really made, and this owner keeps one record of that attempt.
-- The lease is that record re-verified against live engine, career,
-- controller and StockGuard state on every use. A caller StockGuard never
-- reported finds no record, so an unknown owner or attempt stays refused.
-- ---------------------------------------------------------
-- Scoped: the offline harness joins several sources into one chunk at Lua's 200-local limit.
do
    local joinedStage = { windows = setmetatable({}, { __mode = "k" }) }

    function joinedStage.find(self, id, spec, context)
        local window = joinedStage.windows[self]
        if window ~= nil and window.id == id and rawequal(window.spec, spec) and rawequal(window.context, context) then
            return window
        end
    end

    function joinedStage.live(self, window, allowFrozen, skipFreshLease, allowFrozenWriterRestore)
        if joinedStage.windows[self] ~= window
            or window.phase ~= "PINNING" and window.phase ~= "BEGUN"
                and not (allowFrozen == true and window.phase == "FROZEN") then return false, "WINDOW_PHASE" end
        local context, career, controller, mission = window.context, window.career, window.controller, window.mission
        local identity, id = window.identity, window.id
        local guard = self:stockGuardHandle()
        -- Resolve the engine method through the career object's class metatable. FS25
        -- defines FSCareerMissionInfo:saveToXMLFile on the class, not as an instance
        -- field; StockGuard adds the own-field wrapper only after all begin callbacks.
        local chain = career.saveToXMLFile
        local freshCurrent = skipFreshLease == true or window.freshLease == nil or window.freshLease() == true
        local careerPath = checkpointDirectory(rawget(career, "savegameDirectory"))
        local pinningUnbound = window.phase == "PINNING"
            and rawget(career, "isValid") == true and careerPath == nil and chain == window.chainBefore
        local pinningStaged = window.phase == "PINNING" and careerPath == window.staging and chain ~= window.chainBefore
        local pathCurrent = pinningUnbound or pinningStaged
            or window.phase ~= "PINNING" and careerPath == window.staging
        local restoredFrozenWriter = allowFrozenWriterRestore == true and window.phase == "FROZEN"
            and window.freezeWriterVerified == true and chain == window.chainBefore
        local chainCurrent = pinningUnbound or pinningStaged
            or window.phase ~= "PINNING" and (chain ~= window.chainBefore or restoredFrozenWriter)
        if M.current ~= self or self.closed or self.mode ~= "JOINED" or self.mission ~= mission then
            return false, "BOUNDARY_OWNER"
        end
        if g_currentMission ~= mission or g_server ~= window.server then return false, "MISSION_SERVER" end
        if guard == nil or guard ~= window.stockGuard or rawget(mission, "stockGuard") ~= guard then
            return false, "GUARD_IDENTITY"
        end
        if not self:stockGuardCapable() then return false, "GUARD_CAPABILITY" end
        if self.participants ~= window.participants or self.joined ~= window.joined then
            return false, "PARTICIPANT_TABLES"
        end
        if rawget(window.participants, id) ~= window.spec or rawget(window.joined, id) ~= guard then
            return false, "PARTICIPANT_IDENTITY"
        end
        if mission.missionInfo ~= career then return false, "CAREER_MISSION" end
        if rawget(controller, "currentSavegame") ~= career or rawget(controller, "isSavingGame") ~= true then
            return false, "CONTROLLER_STATE"
        end
        if context.mission ~= mission or context.controller ~= controller or context.careerSave ~= career
            or context.attemptId ~= window.attemptId or context.stagingDirectory ~= window.stagingDirectory
            or context.results ~= window.results or context.ownBoundary == true then return false, "CONTEXT_IDENTITY" end
        if type(chain) ~= "function" then return false, "CAREER_WRITER_NOT_FUNCTION" end
        if not chainCurrent then return false, "CAREER_WRITER_CHANGED" end
        if rawget(career, "savegameIndex") ~= window.slot then return false, "CAREER_SLOT" end
        if not pathCurrent then return false, "CAREER_PATH" end
        if self.careerIdentity ~= identity then return false, "CAREER_IDENTITY_CHANGED" end
        if identity ~= nil and not (type(identity) == "table" and rawget(identity, "info") == career
            and rawget(identity, "index") == window.slot
            and checkpointDirectory(rawget(identity, "directory")) == window.original) then
            return false, "CAREER_IDENTITY_SCOPE"
        end
        if not freshCurrent then return false, "FRESH_LEASE" end
        return true
    end

    --- StockGuard called the ground participant's beginAttempt for this attempt. The record
    --- is made only while the career still holds its original directory, the controller is
    --- saving this career, and the participant is the exact one StockGuard accepted.
    function M:noteJoinedBegin(id, spec, context)
        joinedStage.windows[self] = nil
        local mission, guard = self.mission, self:stockGuardHandle()
        if M.current ~= self or self.closed or self.mode ~= "JOINED" or g_server == nil or type(mission) ~= "table"
            or g_currentMission ~= mission or guard == nil or not self:stockGuardCapable()
            then return false, "BEGIN_BOUNDARY_SCOPE" end
        if type(id) ~= "string" or type(spec) ~= "table" or type(context) ~= "table" or context.ownBoundary == true
            or rawget(self.participants, id) ~= spec or rawget(self.joined, id) ~= guard then
            return false, "BEGIN_PARTICIPANT_SCOPE"
        end
        local attemptId, results, controller, career = context.attemptId, context.results, context.controller, context.careerSave
        if type(attemptId) ~= "number" or attemptId < 1 or attemptId % 1 ~= 0 or type(results) ~= "table"
            or type(controller) ~= "table" or type(career) ~= "table" or context.mission ~= mission
            or mission.missionInfo ~= career or rawget(controller, "currentSavegame") ~= career
            or rawget(controller, "isSavingGame") ~= true then return false, "BEGIN_SAVE_CONTEXT" end
        local staging = checkpointDirectory(context.stagingDirectory)
        local original = checkpointDirectory(rawget(career, "savegameDirectory"))
        local slot, identity = rawget(career, "savegameIndex"), self.careerIdentity
        local freshLease
        if original == nil then
            original = checkpointDirectory(identity and rawget(identity, "directory"))
            if staging == nil or original == nil or staging == original or identity == nil
                or rawget(identity, "info") ~= career or rawget(identity, "index") ~= slot
                or rawget(career, "isValid") ~= true then return false, "BEGIN_FRESH_IDENTITY" end
            local provisional = {
                phase = "PINNING", id = id, spec = spec, context = context, attemptId = attemptId,
                results = results, controller = controller, career = career, mission = mission,
                server = g_server, stockGuard = guard, participants = self.participants, joined = self.joined,
                identity = identity, slot = slot, stagingDirectory = context.stagingDirectory,
                staging = staging, original = original, chainBefore = career.saveToXMLFile,
            }
            joinedStage.windows[self] = provisional
            local owner = SoilFineGridMissionOwner
            if type(owner) ~= "table" or type(owner.pinFreshFirstSave) ~= "function" then
                if joinedStage.windows[self] == provisional then joinedStage.windows[self] = nil end
                return false, "BEGIN_FRESH_OWNER_UNAVAILABLE"
            end
            local pinReason
            freshLease, original, pinReason = owner.pinFreshFirstSave(mission, career, context)
            if type(freshLease) ~= "function" then
                if joinedStage.windows[self] == provisional then joinedStage.windows[self] = nil end
                if type(pinReason) ~= "string" or not pinReason:match("^FRESH_[A-Z_]+$") then
                    pinReason = "FRESH_PIN_REFUSED"
                end
                return false, "BEGIN_" .. pinReason
            end
            original = checkpointDirectory(original)
            if original ~= provisional.original or not joinedStage.live(self, provisional, false, true) then
                if joinedStage.windows[self] == provisional then joinedStage.windows[self] = nil end
                return false, "BEGIN_FRESH_RECHECK"
            end
            provisional.freshLease = freshLease
            log("attempt %s: StockGuard's staged save of this fresh career is pinned for the scalar writer", tostring(attemptId))
            return true
        end
        if staging == nil or original == nil or staging == original then return false, "BEGIN_STAGING_SCOPE" end
        if identity ~= nil and not (type(identity) == "table" and rawget(identity, "info") == career
            and rawget(identity, "index") == slot and checkpointDirectory(rawget(identity, "directory")) == original) then
            return false, "BEGIN_CAREER_IDENTITY"
        end
        joinedStage.windows[self] = {
            phase = "BEGUN", id = id, spec = spec, context = context, attemptId = attemptId, results = results,
            controller = controller, career = career, mission = mission, server = g_server, stockGuard = guard,
            participants = self.participants, joined = self.joined, identity = identity, slot = slot,
            stagingDirectory = context.stagingDirectory, staging = staging, original = original,
            freshLease = freshLease,
            chainBefore = career.saveToXMLFile,
        }
        log("attempt %s: StockGuard's staged save of this career is recognised for the scalar writer", tostring(attemptId))
        return true
    end

    --- StockGuard froze this attempt's participants: the career XML chain has returned.
    function M:noteJoinedFreeze(id, spec, context)
        local window = joinedStage.find(self, id, spec, context)
        if window == nil or window.phase ~= "BEGUN" then return false end
        local live = joinedStage.live(self, window)
        if not live then return false end
        -- The live check proves StockGuard's writer wrapper is still installed
        -- for the active attempt at this freeze point.
        window.freezeWriterVerified = true
        window.phase = "FROZEN"
        return true
    end

    --- StockGuard finished this attempt, whatever its outcome.
    function M:noteJoinedFinish(id, spec, context)
        local window = joinedStage.find(self, id, spec, context)
        if window == nil then return false end
        joinedStage.windows[self] = nil
        return true
    end

    --- The scalar writer inside the career XML chain of a JOINED attempt. Mirrors
    --- pinCareerXMLStage: a lease that is false from its first failed check on, and the
    --- attempt id, original directory and staging directory it covers.
    function M:pinJoinedCareerXMLStage(career)
        local window = joinedStage.windows[self]
        if window == nil or window.career ~= career or not joinedStage.live(self, window) then return nil end
        if window.phase == "PINNING" then window.phase = "BEGUN" end
        local retired
        local function current()
            if retired then return false end
            retired = not joinedStage.live(self, window)
            return not retired
        end
        return current, window.attemptId, window.original, window.staging
    end

    -- A later Soil participant may need to verify the same joined attempt
    -- after an earlier participant has reported its freeze callback. This is
    -- a read-only scope witness; it does not grant a writer lease.
    function M:isJoinedCareerXMLStageCurrent(career)
        local window = joinedStage.windows[self]
        if window == nil or window.career ~= career or not joinedStage.live(self, window, true) then return false end
        return true, window.original, window.staging, window.attemptId, window.phase
    end

    -- Proves the exact active StockGuard context without querying its attached
    -- fresh-first-save lease. The lease itself uses this lower-level witness
    -- to avoid a validation cycle; callers must not treat it as a save grant.
    function M:isJoinedCareerXMLStageContextCurrent(career, expectedContext)
        local window = joinedStage.windows[self]
        if window == nil or window.career ~= career
            or expectedContext ~= nil and window.context ~= expectedContext
            then return false, "WINDOW_SCOPE" end
        local live, reason = joinedStage.live(self, window, true, true)
        if not live then return false, reason or "WINDOW_NOT_LIVE" end
        return true, window.original, window.staging, window.attemptId, window.phase
    end

    -- Read-only owner lifetime witness. After freeze, StockGuard may restore
    -- the inherited career writer before finishing its surrounding save. The
    -- already verified freeze records that the staged writer really ran; this
    -- witness never grants a scalar or file write lease.
    function M:isJoinedCareerXMLStageOwnerContextCurrent(career)
        local window = joinedStage.windows[self]
        if window == nil or window.career ~= career or window.phase ~= "FROZEN" then
            return false, "WINDOW_PHASE"
        end
        local live, reason = joinedStage.live(self, window, true, true, true)
        if not live then return false, reason or "WINDOW_NOT_LIVE" end
        return true, window.original, window.staging, window.attemptId, window.phase
    end
end

-- ---------------------------------------------------------
-- The per-mission boundary and its participants
-- ---------------------------------------------------------
function M.new(mission)
    local self = setmetatable({}, M_mt)
    self.mission = mission
    local info = mission and mission.missionInfo
    local declared = type(FSCareerMissionInfo) == "table" and FSCareerMissionInfo.getSavegameDirectory
    local index = type(info) == "table" and info.savegameIndex
    if type(index) == "number" and index >= 0 and index < math.huge and index % 1 == 0
        and type(declared) == "function" and info.getSavegameDirectory == declared then
        local read, directory = pcall(declared, info, index)
        if read and type(directory) == "string" and directory ~= "" then
            self.careerIdentity = { info = info, index = index, directory = directory }
            local final = checkpointDirectory(directory)
            if final ~= nil and final ~= "" then
                coldCareerIdentities[self] = {
                    info = info, index = index, directory = final, identity = self.careerIdentity, resolver = declared,
                }
            end
        end
    end
    self.participants = {}      -- participantId -> spec (the owner's own table)
    self.order = {}             -- registration order of ids
    self.joined = {}            -- participantId -> exact accepting StockGuard handle
    self.nextAttemptId = 0
    self.attempt = nil
    self.lastAttempt = nil
    self.closed = false
    return self
end

-- Cold authority starts at the final directory independently resolved for
-- this native owner. A redirected missionInfo cannot redefine that path.
function M:pinColdCareer()
    local pin, mission, server = coldCareerIdentities[self], self.mission, g_server
    if pin == nil or mission == nil or server == nil then return nil end
    local info, identity, attemptId = pin.info, pin.identity, self.nextAttemptId
    local retired = false
    local function current()
        if retired then return false end
        retired = not (_active and M.current == self and not self.closed and self.mode == "OWN"
            and self.attempt == nil and self.nextAttemptId == attemptId
            and g_currentMission == mission and g_server == server and self.mission == mission
            and mission.missionInfo == info and info.getSavegameDirectory == pin.resolver
            and info.savegameIndex == pin.index and checkpointDirectory(info.savegameDirectory) == pin.directory
            and self.careerIdentity == identity and identity.info == info and identity.index == pin.index
            and checkpointDirectory(identity.directory) == pin.directory)
        return not retired
    end
    if current() then return current, info, pin.index, pin.directory end
end

--- Register a Soil participant: { beginAttempt, freezeAfterCareerXML, finishAttempt }.
function M:register(participantId, spec)
    if type(participantId) ~= "string" or participantId == "" or #participantId > 64 then return false, "INVALID_ID" end
    if type(spec) ~= "table" or type(spec.beginAttempt) ~= "function" or type(spec.freezeAfterCareerXML) ~= "function"
       or type(spec.finishAttempt) ~= "function" then
        return false, "INVALID_SPEC"
    end
    if self.closed then return false, "MISSION_ENDED" end
    local live = self.participants[participantId]
    if live ~= nil then
        if live == spec then return true end
        return false, "CONFLICT"
    end
    self.participants[participantId] = spec
    self.order[#self.order + 1] = participantId
    self:joinStockGuard()
    return true
end

function M:isParticipantActive(participantId, spec)
    if self.closed or M.current ~= self or self.participants[participantId] ~= spec then
        return false
    end
    if self:stockGuardCapable() then
        return self.joined[participantId] == self:stockGuardHandle()
    end
    return self.mode == "OWN" and _active
end

-- A physical effect requires a direct check after the last extensible
-- callback. A foreign save owner needs its own direct authority contract.
function M:pinDirectParticipant(participantId, spec)
    local mission, server, participants = self.mission, g_server, self.participants
    local attemptId = self.nextAttemptId
    if type(mission) ~= "table" or server == nil or type(participants) ~= "table" then return nil end
    local function current()
        return _active and M.current == self and g_currentMission == mission and g_server == server
            and not self.closed and self.mode == "OWN" and self.attempt == nil and self.nextAttemptId == attemptId
            and rawget(mission, "stockGuard") == nil and self.participants == participants
            and participants[participantId] == spec
    end
    if current() then return current end
end

-- The engine marks a save busy before onSaveStartComplete opens our attempt.
-- Run its reader once, then retain a direct witness through the caller's IO.
function M:pinIdleSpotJournalWindow()
    local mission, server, wraps = self.mission, g_server, _wraps
    local controller = g_savegameController
    if type(mission) ~= "table" or server == nil or wraps == nil or type(controller) ~= "table" then return nil end
    local currentCareer = M.pinColdCareer(self)
    if currentCareer == nil then return nil end
    local instanceRead = rawget(controller, "getIsSaving")
    local classRead = rawget(wraps.class, "getIsSaving")
    local read = instanceRead or classRead
    if type(read) ~= "function" then return nil end
    local start, finish = wraps.entries.onSaveStartComplete, wraps.entries.onSaveComplete
    if start == nil or finish == nil then return nil end
    local startWrapper, finishWrapper = start.wrapper, finish.wrapper
    local instanceStart = rawget(controller, "onSaveStartComplete")
    local instanceFinish = rawget(controller, "onSaveComplete")
    local counter = self.nextAttemptId
    local function ownsWindow()
        return _active and _wraps == wraps and M.current == self and g_currentMission == mission and g_server == server
            and not self.closed and self.mode == "OWN" and self.attempt == nil and self.nextAttemptId == counter
            and rawget(mission, "stockGuard") == nil and g_savegameController == controller
            and rawget(controller, "getIsSaving") == instanceRead and rawget(wraps.class, "getIsSaving") == classRead
            and rawget(wraps.class, "onSaveStartComplete") == startWrapper
            and rawget(wraps.class, "onSaveComplete") == finishWrapper
            and rawget(controller, "onSaveStartComplete") == instanceStart
            and rawget(controller, "onSaveComplete") == instanceFinish and currentCareer()
    end
    local function current()
        return ownsWindow() and rawget(controller, "isSavingGame") == false
    end
    if controller.getIsSaving ~= read or controller.onSaveStartComplete ~= startWrapper
        or controller.onSaveComplete ~= finishWrapper or not ownsWindow() then return nil end
    if rawget(controller, "isSavingGame") == true then return nil, "NATIVE_SAVE_BUSY" end
    if not current() then return nil end
    local readOk, busy = pcall(read, controller)
    if readOk and busy == false and current() then return current end
    if readOk and ownsWindow() and rawget(controller, "isSavingGame") == true then
        return nil, "NATIVE_SAVE_BUSY"
    end
end

function M:unregister(participantId, spec)
    if self.participants[participantId] ~= spec or spec == nil then return false end
    local joined = self.joined[participantId]
    if joined ~= nil then
        if type(joined.unregisterNativeSaveParticipant) ~= "function" then return false end
        local ok, removed = pcall(joined.unregisterNativeSaveParticipant, participantId, spec)
        if not ok or removed ~= true then return false end
    end
    self.joined[participantId], self.participants[participantId] = nil, nil
    for i, id in ipairs(self.order) do
        if id == participantId then table.remove(self.order, i); break end
    end
    return true
end

-- A participant that publishes live authority must be able to save it.
-- Older best-effort participants keep their existing registration behavior.
function M:registerActive(participantId, spec)
    if self.closed or M.current ~= self or self.attempt ~= nil then
        return false, "SAVE_BOUNDARY_INACTIVE"
    end
    local previous = self.participants[participantId]
    local registered, reason = self:register(participantId, spec)
    if registered ~= true then return false, reason end
    if self:isParticipantActive(participantId, spec) then return true end
    if previous == nil and not self:unregister(participantId, spec) then
        return false, "SAVE_PARTICIPANT_CLEANUP_FAILED"
    end
    return false, "SAVE_PARTICIPANT_INACTIVE"
end

--- The attempt ids continue after the highest one a load found, so a save never reuses one.
function M:seedAttempt(n)
    if type(n) == "number" and n == math.floor(n) and n > self.nextAttemptId then self.nextAttemptId = n end
end

function M:activate()
    if self.closed then return false end
    M.current = self
    return true
end

function M:close(reason)
    if self.attempt ~= nil then
        local ok, err = pcall(self.finish, self, self.attempt, reason or "SOIL_TEARDOWN", nil)
        if not ok then log("teardown finish failed (%s)", tostring(err)) end
    end
    for id, sg in pairs(self.joined) do
        if type(sg.unregisterNativeSaveParticipant) == "function" then
            pcall(sg.unregisterNativeSaveParticipant, id, self.participants[id])
        end
    end
    self.participants, self.order, self.joined = {}, {}, {}
    self.closed = true
    if M.current == self then M.current = nil end
    M.releaseOwn()
    M.clearAssociations(nil)
    M.removeGuard()
end

-- ---------------------------------------------------------
-- StockGuard owns the boundary when it is present with the capability
-- ---------------------------------------------------------
function M:stockGuardHandle()
    local mission = self.mission or g_currentMission
    local sg = mission ~= nil and mission.stockGuard or nil
    if type(sg) ~= "table" then return nil end
    return sg
end

--- Does StockGuard's SG_NATIVE_MATERIAL_SAVE_V1 boundary own this mission's saves?
function M:stockGuardCapable()
    local sg = self:stockGuardHandle()
    if sg == nil or type(sg.getCapabilities) ~= "function" or type(sg.registerNativeSaveParticipant) ~= "function" then return false end
    local ok, caps = pcall(sg.getCapabilities)
    return ok and type(caps) == "table" and caps.nativeMaterialSave == 1
end

--- Join every registered participant to StockGuard's boundary. True when StockGuard owns
--- the boundary and every participant is registered on it.
function M:joinStockGuard()
    if self.closed or not self:stockGuardCapable() then return false end
    local sg = self:stockGuardHandle()
    local all = true
    for _, id in ipairs(self.order) do
        local previous = self.joined[id]
        if previous ~= sg then
            local released = previous == nil
            if not released and type(previous.unregisterNativeSaveParticipant) == "function" then
                local ok, removed = pcall(previous.unregisterNativeSaveParticipant,
                    id, self.participants[id])
                released = ok and removed == true
            end
            if released then
                self.joined[id] = nil
                local ok, registered, why = pcall(sg.registerNativeSaveParticipant, id, self.participants[id])
                if ok and registered == true then
                    self.joined[id] = sg
                    log("participant %s joined StockGuard's native save boundary", id)
                else
                    all = false
                    logOnce("join:" .. id, "participant %s could not join StockGuard's boundary (%s); its enhanced save is unavailable while StockGuard owns the boundary",
                        id, tostring(ok and why or registered))
                end
            else
                all = false
                logOnce("release:" .. id, "participant %s is held until the prior StockGuard boundary acknowledges removal", id)
            end
        end
    end
    return all
end

--- The install decision for this mission (GCC :112). Returns the mode: JOINED (StockGuard
--- owns the boundary; Soil installed nothing), JOIN_REFUSED (StockGuard owns it and refused a
--- participant; still nothing installed), or OWN (Soil's own boundary).
function M:installForMission(classes)
    self.classes = classes or self.classes or {}
    if self:stockGuardCapable() then
        self.mode = self:joinStockGuard() and "JOINED" or "JOIN_REFUSED"
        M.releaseOwn()
    else
        self.mode = M.installOwn(self.classes.SavegameController) and "OWN" or "NOT_INSTALLED"
    end
    log("native save boundary for this mission: %s", tostring(self.mode))
    return self.mode
end

--- StockGuard appeared with the capability after Soil installed its own: join it and
--- release Soil's. Called at mission start and at the start of each save Soil's own sees.
function M:reconsider()
    if self.closed or self.mode ~= "OWN" or not self:stockGuardCapable() then return false end
    self.mode = self:joinStockGuard() and "JOINED" or "JOIN_REFUSED"
    M.releaseOwn()
    log("StockGuard took the native save boundary; Soil's own is released (%s)", tostring(self.mode))
    return true
end

-- ---------------------------------------------------------
-- The attempt
-- ---------------------------------------------------------
function M.openAttempt(controller, errorCode, savegameDirectory)
    local self = M.current
    if self == nil or self.closed then return nil end
    local ok = errorOk()
    if ok == nil or errorCode ~= ok or savegameDirectory == nil then return nil end
    if type(controller) ~= "table" or type(controller.currentSavegame) ~= "table" then return nil end
    if self.attempt ~= nil then self:finish(self.attempt, "SOIL_ATTEMPT_SUPERSEDED", nil) end
    self.nextAttemptId = self.nextAttemptId + 1
    local context = {
        attemptId = self.nextAttemptId,
        mission = self.mission or g_currentMission,
        controller = controller,
        careerSave = controller.currentSavegame,
        stagingDirectory = savegameDirectory,
        isBlocking = controller.isSavingBlocking == true,
        ownBoundary = true,       -- Soil's own boundary: the participant names its images
        results = {},
    }
    local attempt = { context = context, controller = controller, members = {}, frozen = false, finished = false }
    if self.mode == "OWN" and g_server ~= nil and type(context.mission) == "table" then
        checkpointAttempts[attempt] = {
            owner = self, server = g_server, mission = context.mission, stockGuard = rawget(context.mission, "stockGuard"),
            participants = self.participants, context = context, id = context.attemptId, results = context.results,
            controller = controller, career = context.careerSave, slot = context.careerSave.savegameIndex,
            staging = context.stagingDirectory,
            originalDirectory = checkpointDirectory(context.careerSave.savegameDirectory),
            careerIdentity = self.careerIdentity,
        }
    end
    for _, id in ipairs(self.order) do
        local spec = self.participants[id]
        local member = { id = id, spec = spec }
        attempt.members[#attempt.members + 1] = member
        local okBegin, err = callCheckpointParticipant(attempt, member, "BEGIN", savegameDirectory,
            spec.beginAttempt, context)
        if okBegin then
            context.results[id] = { state = M.PENDING }
        else
            context.results[id] = { state = M.UNAVAILABLE, reason = "BEGIN_FAILED" }
            log("participant %s failed at begin (%s); only it is unavailable for attempt %s", id, tostring(err), tostring(context.attemptId))
        end
    end
    self.attempt = attempt
    return attempt
end

function M.invalidatePending(attempt, reason)
    for _, m in ipairs(attempt.members) do
        local r = attempt.context.results[m.id]
        if r == nil or r.state == M.PENDING then attempt.context.results[m.id] = { state = M.UNAVAILABLE, reason = reason } end
    end
end

local function callCareerXMLChain(window, chain, ...)
    local previous = careerXMLWindow
    careerXMLWindow = window
    local n, values = packn(pcall(chain, ...))
    careerXMLWindow = previous
    return n, values
end

function M.wrapCareerSave(attempt)
    local careerSave = attempt.context.careerSave
    local chain = careerSave.saveToXMLFile
    if type(chain) ~= "function" then return false end
    local ownField = rawget(careerSave, "saveToXMLFile")
    local pin = checkpointAttempts[attempt]
    local window = pin ~= nil and { attempt = attempt, pin = pin } or nil
    local wrapper
    wrapper = function(obj, ...)
        if obj ~= careerSave or attempt.chainEntered then
            if careerXMLWindow == nil then return chain(obj, ...) end
            local n, r = callCareerXMLChain(nil, chain, obj, ...)
            if not r[1] then error(r[2], 0) end
            return unpack(r, 2, n)
        end
        attempt.chainEntered = true
        local n, r = callCareerXMLChain(window, chain, obj, ...)
        if r[1] then
            local okFreeze, err = pcall(M.freeze, attempt)
            if not okFreeze then
                M.invalidatePending(attempt, "FREEZE_FAILED")
                log("freeze failed (%s); the native save continues, Soil's enhanced sections of attempt %s are unavailable", tostring(err), tostring(attempt.context.attemptId))
            end
        else
            M.invalidatePending(attempt, "CAREER_XML_FAILED")
        end
        if not r[1] then error(r[2], 0) end
        return unpack(r, 2, n)
    end
    rawset(careerSave, "saveToXMLFile", wrapper)
    attempt.careerWrap = { object = careerSave, wrapper = wrapper, ownField = ownField }
    return true
end

function M.unwrapCareerSave(attempt)
    local w = attempt.careerWrap
    if w == nil then return end
    attempt.careerWrap = nil
    if rawget(w.object, "saveToXMLFile") == w.wrapper then rawset(w.object, "saveToXMLFile", w.ownField) end
end

-- ---------------------------------------------------------
-- The native image set, in the controller's own order
-- ---------------------------------------------------------
function M.nativeImageSet(mission)
    local set = {}
    if getDensityMapFilename == nil then return set end
    local function claim(id, kind)
        if id == nil then return end
        local ok, filename = pcall(getDensityMapFilename, id)
        if ok and type(filename) == "string" and filename ~= "" and set[filename] == nil then set[filename] = { mapId = id, kind = kind } end
    end
    if g_fruitTypeManager ~= nil and type(g_fruitTypeManager.getFruitTypes) == "function" then
        for _, desc in pairs(g_fruitTypeManager:getFruitTypes()) do
            claim(desc.terrainDataPlaneId, "FRUIT")
            claim(desc.terrainDataPlaneIdHaulm, "HAULM")
        end
    end
    if mission ~= nil then claim(mission.terrainDetailHeightId, "HEIGHT") end
    return set
end

function M.validateFreeze(out)
    if type(out) ~= "table" then return nil, "FREEZE_ANSWER" end
    if out.state == M.UNAVAILABLE then return { state = M.UNAVAILABLE, reason = tostring(out.reason or "UNAVAILABLE") } end
    if out.state ~= M.READY then return nil, "FREEZE_STATE" end
    local file = out.payloadFile
    if type(file) ~= "string" or file == "" or #file > 128 or file:find("..", 1, true) ~= nil or file:find("[/\\:]") ~= nil then
        return nil, "PAYLOAD_FILE"
    end
    if type(out.images) ~= "table" then return nil, "IMAGES" end
    local images = {}
    for i, img in ipairs(out.images) do
        if type(img) ~= "table" or img.mapId == nil or type(img.nativeFilename) ~= "string" or img.nativeFilename == "" then return nil, "IMAGE:" .. i end
        images[i] = { mapId = img.mapId, nativeFilename = img.nativeFilename }
    end
    return { state = M.READY, payloadFile = file, images = images }
end

function M.freeze(attempt)
    if attempt.frozen then return end
    attempt.frozen = true
    local checkpoint = checkpointAttempts[attempt]
    local context = attempt.context
    local results = context.results
    for _, m in ipairs(attempt.members) do
        if results[m.id].state == M.PENDING then
            local ok, out = callCheckpointParticipant(attempt, m, "STAGING", context.stagingDirectory,
                m.spec.freezeAfterCareerXML, context)
            local answer, why
            if ok then answer, why = M.validateFreeze(out) else why = "FREEZE_THREW" end
            if answer == nil then
                results[m.id] = { state = M.UNAVAILABLE, reason = why }
                if not ok then log("participant %s threw at freeze (%s); only it is unavailable", m.id, tostring(out)) end
            else
                results[m.id] = answer
            end
        end
    end
    local native = M.nativeImageSet(context.mission)
    local claims, payloads = {}, {}
    for _, m in ipairs(attempt.members) do
        local r = results[m.id]
        if r.state == M.READY then
            payloads[r.payloadFile] = payloads[r.payloadFile] or {}
            table.insert(payloads[r.payloadFile], m.id)
            for _, img in ipairs(r.images) do
                local n = native[img.nativeFilename]
                if n == nil or n.mapId ~= img.mapId or not M.SUPPORTED_IMAGES[n.kind] then
                    results[m.id] = { state = M.UNAVAILABLE, reason = "IMAGE_NOT_NATIVE" }
                    break
                end
            end
            if results[m.id].state == M.READY then
                for _, img in ipairs(r.images) do
                    claims[img.nativeFilename] = claims[img.nativeFilename] or {}
                    claims[img.nativeFilename][m.id] = true
                end
            end
        end
    end
    local function invalidate(ids, reason)
        for _, id in ipairs(ids) do results[id] = { state = M.UNAVAILABLE, reason = reason } end
    end
    for _, set in pairs(claims) do
        local ids = {}
        for id in pairs(set) do ids[#ids + 1] = id end
        if #ids > 1 then invalidate(ids, "DUPLICATE_MAP_PATH") end
    end
    for _, ids in pairs(payloads) do
        if #ids > 1 then invalidate(ids, "PAYLOAD_FILE_CONFLICT") end
    end
    if context.isBlocking then
        if checkpoint ~= nil then checkpoint.stageComplete = true end
        return
    end
    local dir = context.careerSave.savegameDirectory or context.stagingDirectory
    local prepared = {}
    for _, m in ipairs(attempt.members) do
        local r = results[m.id]
        if r.state == M.READY then
            for _, img in ipairs(r.images) do
                if prepared[img.nativeFilename] == nil then
                    local path = dir .. "/" .. img.nativeFilename
                    local okPrep = M.prepareNow(img.mapId, path)
                    prepared[img.nativeFilename] = okPrep
                    if okPrep then
                        M.associations[#M.associations + 1] = { attemptId = context.attemptId, mapId = img.mapId, path = path, consumed = false }
                    end
                end
                if prepared[img.nativeFilename] == false then
                    results[m.id] = { state = M.UNAVAILABLE, reason = "PREPARE_FAILED" }
                end
            end
        end
    end
    if #M.associations > 0 then
        local okGuard, why = M.ensureGuard()
        if not okGuard then
            for _, m in ipairs(attempt.members) do
                local r = results[m.id]
                if r.state == M.READY and #r.images > 0 then results[m.id] = { state = M.UNAVAILABLE, reason = "GUARD_UNAVAILABLE:" .. tostring(why) } end
            end
            M.clearAssociations(context.attemptId)
        end
    end
    if checkpoint ~= nil then checkpoint.stageComplete = true end
end

-- ---------------------------------------------------------
-- The prepare guard on the engine global
-- ---------------------------------------------------------
function M.resolveEngineTable(name)
    local mt = getmetatable(_G)
    local base = mt ~= nil and type(mt.__index) == "table" and mt.__index or nil
    if base ~= nil then
        if type(rawget(base, name)) == "function" then return base, "ENGINE" end
        return nil, "ENGINE_GLOBAL_ABSENT"
    end
    if type(rawget(_G, name)) == "function" then return _G, "ROOT" end
    return nil, "ENGINE_GLOBAL_ABSENT"
end

function M.prepareNow(mapId, path)
    local t = M.resolveEngineTable(M.GUARDED_GLOBAL)
    if t == nil then return false end
    local ok, err = pcall(rawget(t, M.GUARDED_GLOBAL), mapId, path)
    if not ok then log("same-call prepare of %s failed (%s)", tostring(path), tostring(err)) end
    return ok
end

function M.matchAssociation(mapId, path)
    for _, a in ipairs(M.associations) do
        if not a.consumed and a.mapId == mapId and a.path == path then return a end
    end
    return nil
end

function M.clearAssociations(attemptId)
    if attemptId == nil then M.associations = {} return end
    local keep = {}
    for _, a in ipairs(M.associations) do
        if a.attemptId ~= attemptId then keep[#keep + 1] = a
        elseif not a.consumed then
            log("the controller never asked to prepare %s for attempt %s; the image prepared at the freeze was not written by it", tostring(a.path), tostring(attemptId))
        end
    end
    M.associations = keep
end

function M.ensureGuard()
    if M.guard ~= nil then return true end
    local t, where = M.resolveEngineTable(M.GUARDED_GLOBAL)
    if t == nil then return false, where end
    local original = rawget(t, M.GUARDED_GLOBAL)
    local wrapper = function(mapId, path, ...)
        local a = M.matchAssociation(mapId, path)
        if a ~= nil then
            a.consumed = true
            return
        end
        return original(mapId, path, ...)
    end
    rawset(t, M.GUARDED_GLOBAL, wrapper)
    M.guard = { table = t, original = original, wrapper = wrapper }
    logOnce("guardTable", "prepare guard installed on the engine global %s (%s table)", M.GUARDED_GLOBAL, tostring(where))
    return true
end

function M.removeGuard()
    local g = M.guard
    if g == nil then return true end
    if rawget(g.table, M.GUARDED_GLOBAL) == g.wrapper then
        rawset(g.table, M.GUARDED_GLOBAL, g.original)
        M.guard = nil
        return true
    end
    logOnce("guardUnder", "prepare guard left in place under a later wrapper of %s; it passes every call through", M.GUARDED_GLOBAL)
    return false
end

-- ---------------------------------------------------------
-- The result
-- ---------------------------------------------------------
function M:finish(attempt, errorCode, finalSavegameDirectory)
    if attempt == nil or attempt.finished then return end
    local okCode = errorOk()
    local checkpoint = checkpointAttempts[attempt]
    local phase = self.attempt == attempt and checkpoint ~= nil and checkpoint.stageComplete
        and okCode ~= nil and errorCode == okCode and "FINAL" or "ABORT"
    attempt.finished = true
    if self.attempt == attempt then self.attempt = nil end
    local context = attempt.context
    M.invalidatePending(attempt, "NO_FREEZE")
    for _, m in ipairs(attempt.members) do
        local ok, err = callCheckpointParticipant(attempt, m, phase, finalSavegameDirectory,
            m.spec.finishAttempt, context, errorCode, finalSavegameDirectory)
        if not ok then log("participant %s failed at finish (%s)", m.id, tostring(err)) end
    end
    checkpointAttempts[attempt] = nil
    M.clearAssociations(context.attemptId)
    M.removeGuard()
    local results = {}
    for id, r in pairs(context.results) do results[id] = { state = r.state, reason = r.reason } end
    self.lastAttempt = { attemptId = context.attemptId, errorCode = errorCode, results = results }
end

-- ---------------------------------------------------------
-- Soil's own wrappers on the controller (the class table read at call time)
-- ---------------------------------------------------------
local function aroundSaveStart(original, controller, errorCode, savegameDirectory, ...)
    -- StockGuard took the boundary since the install: release ours and pass this one through.
    local boundary = M.current
    if boundary ~= nil and boundary:reconsider() then return original(controller, errorCode, savegameDirectory, ...) end
    local attempt = nil
    local okOpen, result = pcall(M.openAttempt, controller, errorCode, savegameDirectory)
    if okOpen then attempt = result else log("attempt open failed (%s); the native save runs unchanged", tostring(result)) end
    if attempt ~= nil then
        local okWrap, wrapped = pcall(M.wrapCareerSave, attempt)
        if not okWrap or not wrapped then M.invalidatePending(attempt, "NO_CAREER_CHAIN") end
    end
    local n, r = packn(pcall(original, controller, errorCode, savegameDirectory, ...))
    if attempt ~= nil then
        M.unwrapCareerSave(attempt)
        if not attempt.chainEntered then M.invalidatePending(attempt, "NO_FREEZE") end
    end
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2, n)
end

local function aroundSaveComplete(original, controller, errorCode, finalSavegameDirectory, ...)
    local boundary = M.current
    if boundary ~= nil and boundary.attempt ~= nil and boundary.attempt.controller == controller then
        local ok, err = pcall(boundary.finish, boundary, boundary.attempt, errorCode, finalSavegameDirectory)
        if not ok then log("attempt finish failed (%s)", tostring(err)) end
    end
    return original(controller, errorCode, finalSavegameDirectory, ...)
end

M.AROUND = { onSaveStartComplete = aroundSaveStart, onSaveComplete = aroundSaveComplete }

--- Install Soil's own boundary on the controller class, or make the wrappers already in
--- place active again. Server only. Returns true when Soil's boundary is live.
function M.installOwn(SC)
    if g_server == nil then return false end
    if type(SC) ~= "table" or type(SC.onSaveStartComplete) ~= "function" or type(SC.onSaveComplete) ~= "function" then return false end
    if _wraps ~= nil and _wraps.class ~= SC then _wraps = nil end
    _wraps = _wraps or { class = SC, entries = {} }
    for name, around in pairs(M.AROUND) do
        local e = _wraps.entries[name]
        if e == nil or not e.linked then
            local original = SC[name]
            local wrapper
            wrapper = function(self, ...)
                if not _active then return original(self, ...) end
                return around(original, self, ...)
            end
            SC[name] = wrapper
            _wraps.entries[name] = { original = original, wrapper = wrapper, linked = true }
        end
    end
    _active = true
    return true
end

--- Release Soil's own boundary: each wrapper still on top of its method is unlinked; one a
--- later wrapper sits above stays in place as a pure pass-through (module state).
function M.releaseOwn()
    _active = false
    if _wraps == nil then return end
    local remaining = false
    for name, e in pairs(_wraps.entries) do
        if e.linked and _wraps.class[name] == e.wrapper then
            _wraps.class[name] = e.original
            e.linked = false
        elseif e.linked then
            remaining = true
        end
    end
    if not remaining then _wraps = nil end
end

--- Diagnostics and bench: is Soil's own boundary live, and are its wrappers in the chain?
function M.ownState()
    local linked = 0
    if _wraps ~= nil then for _, e in pairs(_wraps.entries) do if e.linked then linked = linked + 1 end end end
    return { active = _active, linked = linked }
end
