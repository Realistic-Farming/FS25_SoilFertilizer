-- =========================================================
-- FS25_SoilFertilizer - the ground-condition save participant (GROUND-CONDITION-CONTRACT 6)
-- =========================================================
-- GCC v1.5 section 6 (:96): "All condition/membership/availability saves participate in the
-- same Soil save boundary and the coordinated native physical snapshot ... Failure to pair
-- condition with the relevant physical snapshot is unavailable, not a fresh profile or
-- evidence that material disappeared." This is the participant that pairs Soil's condition
-- layers (materialAge, materialWetness and the ground membership index, written by
-- saveSoilData inside the career XML chain) with the terrain height image of the same save,
-- on whichever native save boundary owns the save: Soil's own (SoilNativeSave) or
-- StockGuard's SG_NATIVE_MATERIAL_SAVE_V1, which Soil joins (SG-2 :818-830).
--
-- THE STAMP. Every soilData.xml this build writes carries soilData.nativeSave#schema = 1,
-- whatever happens; an attempt that began also writes #attemptId. At the attempt's result,
-- on success, #completeAttemptId is written into soilData.xml in the FINAL directory, never
-- the staging one. A save before this build has no stamp and loads as it always has
-- (legacy). A stamped save is PAIRED only when its attempt and its completion agree;
-- otherwise it is UNPAIRED, including a save no boundary ran for (the review condition on B5: a
-- boundary whose hooks are dead must not make a save read as legacy).
-- A standalone combined writer can opt into schema 2. Its authenticated OWN
-- attempt records completion in a ground-owned sidecar and never rewrites
-- soilData.xml. Schema 1 originals retain their in-document completion rule.
--
-- THE IMAGES. On Soil's own boundary the participant names the height image, and the
-- boundary prepares it in the same call. Joined to StockGuard it names none: Soil condition
-- "shares SG2's height association ... it does not request another height prepare" (SG-2
-- :824), and a second claim on the same file would invalidate both (StockGuard
-- SGNativeMaterialSave.lua:382). So, joined, the completion also requires StockGuard's own
-- ground participant (sg2Ground) READY in that attempt: otherwise nothing paired the height
-- image with this attempt.
--
-- ON RELOAD the verdict is read at install (loadMission00Finished), from the directory
-- MaterialDown's sidecar is read from at the same point, before the store decides at mission
-- start (YardLadder.lua:246, GroundConditionCoordinator.lua:692). Since MAINTENANCE row 195
-- that decision runs at the end of activateSoilSystem, after loadSoilData; reading at install
-- keeps the verdict ahead of it whatever the order inside activation. An UNPAIRED save
-- marks every condition cell unavailable through the coordinator's availability overlay
-- (GCC :31) when the store decides: the bytes are kept, never cleared (:96, :62).
--
-- OUT-OF-BAND SAVES. saveSoilData also runs outside any native save, from five console
-- commands (SoilSettingsGUI.lua:70-77: SoilSaveData, soilSetState, soilRecoverField,
-- SoilRerollFields, SoilRerollUnownedFields): it rewrites the layers in the live savegame
-- directory at a moment no height image describes. (The version dialog's "don't show again"
-- writes lastSeenVersion alone, in place: SoilFertilityManager:persistLastSeenVersion.) Such a soilData.xml carries the
-- stamp and no attempt, and loads UNPAIRED: the layers on disk no longer pair with the
-- height image (:96). A normal save afterwards pairs them again.
-- =========================================================

GroundConditionSave = GroundConditionSave or {}
local S = GroundConditionSave
local S_mt = { __index = S }

S.PARTICIPANT_ID = "soilGroundCondition"
S.SG2_GROUND = "sg2Ground"          -- StockGuard's ground participant (GR.PARTICIPANT_ID, SGGround.lua:66)
S.SCHEMA = 1
S.PAIRED_SCHEMA = 2
S.COMPLETION_FILE = "soilGroundConditionCompletion.xml"
S.KEY = "soilData.nativeSave"
S.PAYLOAD_FILE = "soilData.xml"
S.LEGACY, S.PAIRED, S.UNPAIRED = "LEGACY", "PAIRED", "UNPAIRED"
S.READY, S.UNAVAILABLE = "READY", "UNAVAILABLE"
S.UNPAIRED_REASON = "NATIVE_SAVE_UNPAIRED"

S.current = S.current
S.lastVerdict = S.lastVerdict

local snapshotKey = "soilData.snapshot"
local completionKey = "groundConditionCompletion"
local completedStandalone = setmetatable({}, { __mode = "k" })

local function sameGeneration(left, right)
    return left ~= nil and right ~= nil and left.attemptId == right.attemptId
        and left.generation == right.generation and left.label == right.label
end

local function readGeneration(xmlFile, key)
    local attempt, generation = getXMLInt(xmlFile, key .. "#attemptId"), getXMLInt(xmlFile, key .. "#generation")
    local label = getXMLString(xmlFile, key .. "#label")
    if type(attempt) ~= "number" or not (attempt > 0) or attempt % 1 ~= 0
        or type(generation) ~= "number" or not (generation > 0) or generation % 1 ~= 0
        or type(label) ~= "string" or #label > 128 or label:find("%c") then return nil end
    local labelledGeneration, labelledAttempt = label:match("^sg2:[A-Z]+:(%d+):(%d+):[^:]+:%d+$")
    if tonumber(labelledGeneration) ~= generation or tonumber(labelledAttempt) ~= attempt then return nil end
    return { attemptId = attempt, generation = generation, label = label }
end

local function readCurrentGeneration(xmlFile)
    if getXMLInt(xmlFile, S.KEY .. "#schema") ~= S.PAIRED_SCHEMA then return nil end
    local generation = readGeneration(xmlFile, snapshotKey)
    if generation ~= nil and generation.attemptId == getXMLInt(xmlFile, S.KEY .. "#attemptId") then return generation end
end

local function readCompletion(xmlFile)
    if getXMLInt(xmlFile, completionKey .. "#schema") == S.PAIRED_SCHEMA then
        return readGeneration(xmlFile, completionKey)
    end
end

local function inspect(path, reader)
    if type(loadXMLFile) ~= "function" or type(delete) ~= "function" then return nil end
    local opened, handle = pcall(loadXMLFile, completionKey, path)
    if not opened or type(handle) ~= "number" or not (handle > 0) or handle % 1 ~= 0 then return nil end
    local read, value = pcall(reader, handle)
    local closed, result = pcall(delete, handle)
    if read and closed and result ~= false then return value end
end

local function writePairedCompletion(directory, expected, current)
    local payload = directory .. "/" .. S.PAYLOAD_FILE
    local record = directory .. "/" .. S.COMPLETION_FILE
    if not sameGeneration(inspect(payload, readCurrentGeneration), expected) or not current() then
        return false, "PROMOTED_GENERATION_MISMATCH"
    end
    local created, handle = pcall(createXMLFile, completionKey, record, completionKey)
    if not created or type(handle) ~= "number" or not (handle > 0) or handle % 1 ~= 0 then return false, "CREATE" end
    local saved, result = pcall(function()
        setXMLInt(handle, completionKey .. "#schema", S.PAIRED_SCHEMA)
        setXMLInt(handle, completionKey .. "#attemptId", expected.attemptId)
        setXMLInt(handle, completionKey .. "#generation", expected.generation)
        setXMLString(handle, completionKey .. "#label", expected.label)
        if current() then return saveXMLFile(handle) end
    end)
    local closed, disposed = pcall(delete, handle)
    if not saved or result ~= true or not closed or disposed == false then return false, "SAVE" end
    if not sameGeneration(inspect(record, readCompletion), expected) or not current() then
        return false, "COMPLETION_READBACK"
    end
    return true
end

local function log(fmt, ...) SoilLogger.info("[NativeSave] " .. fmt, ...) end
local function diagnostic(fmt, ...) pcall(log, fmt, ...) end

-- A JOINED boundary has no checkpoint attempt of Soil's own. Report StockGuard's real
-- begin, freeze and finish callbacks to the native owner, which keeps the one record of
-- the joined attempt. The owner refuses anything StockGuard did not really run.
function S:reportJoined(name, context)
    if type(context) ~= "table" or context.ownBoundary == true then return false, "JOINED_CONTEXT_UNAVAILABLE" end
    local owner = SoilNativeSave ~= nil and SoilNativeSave.current or nil
    local report = owner ~= nil and owner[name] or nil
    if type(report) ~= "function" then return false, "JOINED_OWNER_UNAVAILABLE" end
    local ok, result, reason = pcall(report, owner, S.PARTICIPANT_ID, self.spec, context)
    if not ok then
        diagnostic("could not report %s of the joined save attempt (errorType=%s)", name, type(result))
        return false, "JOINED_REPORT_ERROR"
    end
    return result, reason
end

function S.new(mission)
    local self = setmetatable({}, S_mt)
    self.mission = mission
    self.pending = nil      -- { attemptId, own, wrote, layers }
    self.spec = {
        beginAttempt = function(context) self:beginAttempt(context) end,
        freezeAfterCareerXML = function(context) return self:freezeAfterCareerXML(context) end,
        finishAttempt = function(context, errorCode, finalDir) self:finishAttempt(context, errorCode, finalDir) end,
    }
    return self
end

--- The install main.lua runs at loadMission00Finished, server only: the boundary for this
--- mission with this participant on it, decided by SoilNativeSave:installForMission (Soil's
--- own, or StockGuard's when it has the capability). Returns the boundary and participant.
function S.installForMission(mission)
    S.lastVerdict = nil     -- module state outlives a mission: never apply another load's verdict
    if g_server == nil or SoilNativeSave == nil then return nil end
    local boundary = SoilNativeSave.new(mission)
    boundary:activate()
    local condition = S.new(mission)
    condition:activate()
    boundary:register(S.PARTICIPANT_ID, condition.spec)
    boundary:installForMission({ SavegameController = SavegameController })
    S.noteSavedVerdict(mission)
    return boundary, condition
end

function S:activate() S.current = self end
function S:close()
    completedStandalone[self] = nil
    if S.current == self then S.current = nil end
    S.lastVerdict = nil
end

-- ---------------------------------------------------------
-- The participant
-- ---------------------------------------------------------
function S:beginAttempt(context)
    completedStandalone[self] = nil
    self.pending = { attemptId = context.attemptId, context = context, own = context.ownBoundary == true,
        wrote = false, layers = false }
    local career = type(context) == "table" and context.careerSave or nil
    if not self.joinedBeginDiagnosticEmitted then
        self.joinedBeginDiagnosticEmitted = true
        local mission = type(context) == "table" and context.mission or nil
        local controller = type(context) == "table" and context.controller or nil
        local identity = type(SoilNativeSave) == "table" and SoilNativeSave.current
            and SoilNativeSave.current.careerIdentity or nil
        local resolver = type(FSCareerMissionInfo) == "table" and FSCareerMissionInfo.getSavegameDirectory
        diagnostic("StockGuard begin callback entered (ownBoundary=%s contextType=%s missionMatch=%s careerMatch=%s controllerMatch=%s saving=%s validType=%s valid=%s pathBound=%s identityPresent=%s identityCareer=%s identitySlot=%s resolverBound=%s attemptType=%s resultsType=%s)",
            tostring(type(context) == "table" and context.ownBoundary == true), type(context),
            tostring(mission == self.mission and g_currentMission == mission),
            tostring(mission ~= nil and type(career) == "table" and mission.missionInfo == career),
            tostring(type(controller) == "table" and rawget(controller, "currentSavegame") == career),
            tostring(type(controller) == "table" and rawget(controller, "isSavingGame") == true),
            type(career) == "table" and type(career.isValid) or "missing",
            tostring(type(career) == "table" and career.isValid == true),
            tostring(type(career) == "table" and career.savegameDirectory ~= nil),
            tostring(type(identity) == "table"), tostring(type(identity) == "table" and identity.info == career),
            tostring(type(identity) == "table" and type(career) == "table" and identity.index == career.savegameIndex),
            tostring(type(resolver) == "function" and type(career) == "table" and career.getSavegameDirectory == resolver),
            type(context) == "table" and type(context.attemptId) or "missing",
            type(context) == "table" and type(context.results) or "missing")
        local accepted, reason = self:reportJoined("noteJoinedBegin", context)
        local safeReason = type(reason) == "string"
            and ((reason:sub(1, 6) == "BEGIN_" and reason:match("^BEGIN_[A-Z_]+$") ~= nil)
                or (reason:sub(1, 7) == "JOINED_" and reason:match("^JOINED_[A-Z_]+$") ~= nil))
        if not safeReason then
            reason = accepted == true and "BEGIN_ACCEPTED" or accepted == false and "BEGIN_REFUSED_UNSPECIFIED" or "BEGIN_NO_REPORT"
        end
        diagnostic("StockGuard begin callback result (accepted=%s reason=%s)", tostring(accepted == true), reason)
        return accepted, reason
    end
    self:reportJoined("noteJoinedBegin", context)
end

--- Called by saveSoilData inside the chain, before soilData.xml is written: the stamp, and
--- this attempt's id on the first soilData.xml of the attempt. `layersSaved` is whether the
--- membership, age and wetness layers all saved this call.
function S:stampSoilData(xmlFile, layersSaved, paired)
    local p = self.pending
    if paired == true then
        local native = SoilNativeSave
        local owner = native and native.current
        local lease, attempt, original, staging
        if owner ~= nil and type(owner.pinCareerXMLStage) == "function" and p ~= nil and p.own and not p.wrote then
            lease, attempt, original, staging = owner:pinCareerXMLStage(p.context.careerSave)
        end
        if type(lease) ~= "function" or attempt ~= p.attemptId or not lease()
            or S.current ~= self or owner.participants[S.PARTICIPANT_ID] ~= self.spec then return false end
        p.paired = { owner = owner, original = original, staging = staging }
    elseif p ~= nil and p.paired ~= nil then
        return false
    end
    setXMLInt(xmlFile, S.KEY .. "#schema", paired == true and S.PAIRED_SCHEMA or S.SCHEMA)
    if p ~= nil and not p.wrote then
        setXMLInt(xmlFile, S.KEY .. "#attemptId", p.attemptId)
        p.wrote = true
        p.layers = layersSaved == true
    end
    return true
end

function S:freezeAfterCareerXML(context)
    self:reportJoined("noteJoinedFreeze", context)
    local p = self.pending
    if p == nil or p.attemptId ~= context.attemptId then return { state = S.UNAVAILABLE, reason = "NO_ATTEMPT" } end
    if not p.wrote then return { state = S.UNAVAILABLE, reason = "NO_SOIL_DATA" } end
    if not p.layers then return { state = S.UNAVAILABLE, reason = "LAYERS_NOT_SAVED" } end
    local paired = p.paired
    if paired ~= nil then
        local function current()
            return p == self.pending and p.context == context and S.current == self
                and paired.owner:ownsCheckpointCallback(S.PARTICIPANT_ID, self.spec, context, "STAGING", paired.staging)
        end
        if not current() then return { state = S.UNAVAILABLE, reason = "GROUND_STAGE_UNVERIFIED" } end
        local generation = inspect(paired.staging .. "/" .. S.PAYLOAD_FILE, readCurrentGeneration)
        if generation == nil or generation.attemptId ~= p.attemptId or not current() then
            return { state = S.UNAVAILABLE, reason = "GROUND_GENERATION_UNVERIFIED" }
        end
        paired.generation = generation
    end
    local images = {}
    if p.own then
        local mission = context.mission or self.mission or g_currentMission
        local id = mission ~= nil and mission.terrainDetailHeightId or nil
        local file = id ~= nil and getDensityMapFilename ~= nil and getDensityMapFilename(id) or nil
        if id == nil or type(file) ~= "string" or file == "" then return { state = S.UNAVAILABLE, reason = "NO_HEIGHT_IMAGE" } end
        images[1] = { mapId = id, nativeFilename = file }
    end
    return { state = S.READY, payloadFile = S.PAYLOAD_FILE, images = images }
end

function S:finishAttempt(context, errorCode, finalDir)
    self:reportJoined("noteJoinedFinish", context)
    local p = self.pending
    if p == nil or p.attemptId ~= context.attemptId then return end
    self.pending = nil
    local results = context.results or {}
    local mine = results[S.PARTICIPANT_ID]
    local reason = nil
    if Savegame == nil or errorCode ~= Savegame.ERROR_OK then reason = "SAVE_FAILED:" .. tostring(errorCode)
    elseif type(finalDir) ~= "string" or finalDir == "" then reason = "NO_FINAL_DIRECTORY"
    elseif mine == nil or mine.state ~= S.READY then reason = "NOT_READY:" .. tostring(mine and mine.reason)
    elseif not p.own then
        local g = results[S.SG2_GROUND]
        if g == nil or g.state ~= S.READY then reason = "STOCKGUARD_GROUND_NOT_READY:" .. tostring(g and (g.reason or g.state)) end
    end
    if reason == nil then
        local ok, why
        local paired = p.paired
        if paired ~= nil then
            local function current()
                return p.context == context and S.current == self
                    and paired.owner:ownsCheckpointCallback(S.PARTICIPANT_ID, self.spec, context, "FINAL", paired.original)
            end
            if paired.generation == nil or not current() then
                ok, why = false, "GROUND_FINAL_UNVERIFIED"
            else
                -- The window authenticates paired.original. Use the callback's
                -- real path for IO only after it agrees with the pinned final.
                local actual = finalDir:gsub("\\", "/"):gsub("/+$", "")
                if actual ~= paired.original then
                    ok, why = false, "GROUND_FINAL_UNVERIFIED"
                else
                    ok, why = writePairedCompletion(finalDir, paired.generation, current)
                    if ok then completedStandalone[self] = paired.generation end
                end
            end
        else
            ok, why = S.writeCompletion(finalDir .. "/" .. S.PAYLOAD_FILE, p.attemptId)
        end
        if not ok then reason = "MARKER:" .. tostring(why) end
    end
    self.lastFinish = { attemptId = p.attemptId, written = reason == nil, reason = reason }
    if reason ~= nil then
        log("attempt %s: no ground-condition completion (%s); the condition of this save is unavailable on load", tostring(p.attemptId), reason)
    end
end

-- For the fine participant's later OWN final callback only. Cold reopen must
-- read the independent record again, even if this process finished the save.
function S.completedStandaloneAttempt(mission, participant, attemptId, label)
    local owner = S.current
    local completed = owner and completedStandalone[owner]
    return completed ~= nil and g_currentMission == mission and owner.mission == mission
        and owner.spec == participant and owner.pending == nil
        and completed.attemptId == attemptId and completed.label == label
end

--- The completion, in soilData.xml in the FINAL directory.
function S.writeCompletion(path, attemptId)
    if loadXMLFile == nil then return false, "NO_XML" end
    if fileExists ~= nil and not fileExists(path) then return false, "SOIL_DATA_NOT_IN_FINAL_DIRECTORY" end
    local xmlFile = loadXMLFile("sfNativeSave", path)
    if xmlFile == nil or xmlFile == 0 then return false, "LOAD" end
    if getXMLInt(xmlFile, S.KEY .. "#schema") == S.PAIRED_SCHEMA then
        delete(xmlFile)
        return false, "PAIRED_COMPLETION_REQUIRES_OWNED_FINAL"
    end
    if getXMLInt(xmlFile, S.KEY .. "#attemptId") ~= attemptId then
        delete(xmlFile)
        return false, "ATTEMPT_MISMATCH"
    end
    setXMLInt(xmlFile, S.KEY .. "#completeAttemptId", attemptId)
    local saved = saveXMLFile(xmlFile)
    delete(xmlFile)
    if saved ~= true then return false, "SAVE" end
    return true
end

-- ---------------------------------------------------------
-- The load verdict
-- ---------------------------------------------------------
--- Read the stamp of a loaded soilData.xml. Returns { state, reason, attemptId, completeAttemptId }.
function S.readVerdict(xmlFile, directory, current)
    local schema = getXMLInt(xmlFile, S.KEY .. "#schema")
    if schema == nil then
        if type(hasXMLProperty) == "function" and hasXMLProperty(xmlFile, S.KEY .. "#schema") == false then
            return { state = S.LEGACY }
        end
        return { state = S.UNPAIRED, reason = "SCHEMA_UNREADABLE" }
    end
    if schema == S.PAIRED_SCHEMA then
        if type(current) ~= "function" or not current() then
            return { state = S.UNPAIRED, reason = "GROUND_CAREER_UNVERIFIED" }
        end
        local generation = readCurrentGeneration(xmlFile)
        local completed
        if type(directory) == "string" then completed = inspect(directory .. "/" .. S.COMPLETION_FILE, readCompletion) end
        if sameGeneration(generation, completed) and current() then
            return { state = S.PAIRED, pairedSchema = true, attemptId = generation.attemptId, completeAttemptId = generation.attemptId }
        end
        return { state = S.UNPAIRED, reason = "GENERATION_NOT_COMPLETE", attemptId = generation and generation.attemptId }
    end
    local attempt = getXMLInt(xmlFile, S.KEY .. "#attemptId")
    local complete = getXMLInt(xmlFile, S.KEY .. "#completeAttemptId")
    local v = { attemptId = attempt, completeAttemptId = complete }
    if schema ~= S.SCHEMA then v.state, v.reason = S.UNPAIRED, "SCHEMA:" .. tostring(schema)
    elseif attempt == nil then v.state, v.reason = S.UNPAIRED, "NO_ATTEMPT"
    elseif complete ~= attempt then v.state, v.reason = S.UNPAIRED, "NOT_COMPLETE"
    else v.state = S.PAIRED end
    return v
end

--- Read the loaded save's soilData.xml stamp and note it. No file (a new career): nothing.
function S.noteSavedVerdict(mission)
    local mi = (mission ~= nil and mission.missionInfo) or (g_currentMission ~= nil and g_currentMission.missionInfo) or nil
    local dir = mi ~= nil and mi.savegameDirectory or nil
    if dir == nil or loadXMLFile == nil or fileExists == nil then return nil end
    local native = SoilNativeSave
    local owner = native and native.current
    local check
    if owner ~= nil and type(owner.pinColdCareer) == "function" then
        local owns, info, _, original = owner:pinColdCareer()
        if type(owns) == "function" and info == mi and dir:gsub("\\", "/"):gsub("/+$", "") == original then check = owns end
    end
    local path = dir .. "/" .. S.PAYLOAD_FILE
    if not fileExists(path) then return nil end
    local opened, xmlFile = pcall(loadXMLFile, "sfNativeSaveVerdict", path)
    local verdict
    if opened and xmlFile ~= nil and xmlFile ~= 0 then
        local ok, read = pcall(S.readVerdict, xmlFile, dir, check)
        local closed, result = pcall(delete, xmlFile)
        if ok and type(read) == "table" and closed and result ~= false then
            verdict = read
            if verdict.pairedSchema == true and (check == nil or not check()) then
                verdict = { state = S.UNPAIRED, reason = "GROUND_CAREER_UNVERIFIED" }
            end
        end
    end
    verdict = verdict or { state = S.UNPAIRED, reason = "SOIL_DATA_UNREADABLE" }
    S.noteLoad(verdict)
    return verdict
end

--- Record the verdict of this load, and seed the boundary's attempt ids past it.
function S.noteLoad(verdict)
    S.lastVerdict = verdict
    if SoilNativeSave ~= nil and SoilNativeSave.current ~= nil then
        SoilNativeSave.current:seedAttempt(math.max(verdict.attemptId or 0, verdict.completeAttemptId or 0))
    end
    if verdict.state == S.UNPAIRED then
        log("soilData.xml did not pair with its height image (%s); ground condition loads unavailable", tostring(verdict.reason))
    end
end

--- The coordinator's overlay decided: an UNPAIRED load marks every member cell unavailable.
--- Returns how many runs were marked.
function S.applyVerdict(coordinator)
    local v = S.lastVerdict
    if v == nil or v.state ~= S.UNPAIRED or coordinator == nil then return 0 end
    local reason = S.UNPAIRED_REASON .. ":" .. tostring(v.reason)
    return coordinator:enumerateMemberRuns(function(gz, gx0, gx1)
        for gx = gx0, gx1 do coordinator:markUnavailable(gx, gz, reason, true) end
    end)
end
