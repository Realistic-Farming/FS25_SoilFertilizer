-- Dormant server-profile write/readback primitive for spot physical incidents.
-- A verified readback is application-level evidence only. The controller must
-- still establish save lineage, discovery, checkpoint and native durability
-- before this may authorize a physical end or a rearm.
do
SoilSpotIncidentJournal = {}

local FIELDS = { "schema", "lineage", "branch", "incidentId", "cycleSeq", "phase",
    "sprayerUid", "sourceUid", "sprayerFarm", "sourceFarm",
    "sprayerConfig", "sourceConfig", "sourceIndex", "fillTypeName",
    "sourceUnitCount", "sourceSupports", "capacity", "before",
    "after", "observed", "receiptId" }
local IDENTITY_FIELDS = { "schema", "lineage", "branch", "incidentId", "cycleSeq",
    "sprayerUid", "sourceUid", "sprayerFarm", "sourceFarm",
    "sprayerConfig", "sourceConfig", "sourceIndex", "fillTypeName",
    "sourceUnitCount", "sourceSupports", "capacity", "before" }
local writing = {}
local writeUnlocked
local writeRecord
local pilotCurrent, pilotRecordWritten
local pilotWriters = {}
local uncertainPilotWriters = {}
local declaredWindowsBranches = {}
local checkpointScopes = setmetatable({}, { __mode = "k" })
local enrollments = setmetatable({}, { __mode = "k" })
local proofConsumer
local reservations = setmetatable({}, { __mode = "k" })
local reservedCycles = setmetatable({}, { __mode = "k" })

local function safePart(value)
    return type(value) == "string" and #value >= 1 and #value <= 80
        and value:match("^[a-z0-9_-]+$") ~= nil
end

local function parseIncidentId(value)
    if type(value) ~= "string"
        or value:match("^i%d%d%d%d%d%d%d%d$") == nil then return nil end
    local number = tonumber(value:sub(2))
    if number == nil or number < 1 or number > 99999999 then return nil end
    return number
end

local function finiteNonnegative(value)
    local n = type(value) == "string" and tonumber(value) or nil
    return n ~= nil and n == n and n >= 0 and n < math.huge
end

local function positiveInteger(value)
    local n = type(value) == "string" and tonumber(value) or nil
    return n ~= nil and n >= 1 and n % 1 == 0 and n < math.huge
end

local function nonnegativeInteger(value)
    local n = type(value) == "string" and tonumber(value) or nil
    return n ~= nil and n >= 0 and n % 1 == 0 and n < math.huge
end

local function validRecord(row)
    if type(row) ~= "table" or row.schema ~= "2"
        or not safePart(row.lineage) or not safePart(row.branch)
        or parseIncidentId(row.incidentId) == nil
        or (row.phase ~= "intent" and row.phase ~= "observed"
            and row.phase ~= "unknown" and row.phase ~= "settled"
            and row.phase ~= "fallbackIntent"
            and row.phase ~= "fallbackObserved"
            and row.phase ~= "fallbackUnknown") then
        return false
    end
    local count = 0
    for key, value in pairs(row) do
        local found = false
        for _, expected in ipairs(FIELDS) do
            if key == expected then found = true; break end
        end
        if not found or type(value) ~= "string" or #value > 512 then
            return false
        end
        count = count + 1
    end
    if count ~= #FIELDS then return false end
    for _, field in ipairs(FIELDS) do
        if row[field] == "" then return false end
    end
    if row.fillTypeName:match("^[A-Za-z0-9_]+$") == nil
        or not positiveInteger(row.sourceIndex)
        or not positiveInteger(row.cycleSeq)
        or not nonnegativeInteger(row.sprayerFarm)
        or not nonnegativeInteger(row.sourceFarm)
        or not positiveInteger(row.sourceUnitCount)
        or tonumber(row.sourceIndex) > tonumber(row.sourceUnitCount)
        or row.sourceSupports:match("^[A-Za-z0-9_,]+$") == nil
        or not finiteNonnegative(row.capacity)
        or tonumber(row.capacity) <= 0
        or not finiteNonnegative(row.before) then return false end
    local previous, containsProduct = nil, false
    for name in row.sourceSupports:gmatch("[^,]+") do
        if name:match("^[A-Za-z0-9_]+$") == nil
            or (previous ~= nil and previous >= name) then return false end
        if name == row.fillTypeName then containsProduct = true end
        previous = name
    end
    if not containsProduct or row.sourceSupports:sub(1, 1) == ","
        or row.sourceSupports:sub(-1) == ","
        or row.sourceSupports:find(",,", 1, true) then return false end
    if row.phase == "observed" or row.phase == "settled"
        or row.phase == "fallbackObserved"
        or row.phase == "fallbackUnknown"
            and row.after ~= "unknown" then
        if not finiteNonnegative(row.after)
            or not finiteNonnegative(row.observed)
            or tonumber(row.after) > tonumber(row.before)
            or math.abs((tonumber(row.before) - tonumber(row.after))
                - tonumber(row.observed)) > 1e-9 then return false end
    elseif row.after ~= "unknown" or row.observed ~= "unknown" then
        return false
    end
    if row.phase == "settled" then
        if not safePart(row.receiptId)
            or row.receiptId == "unknown" then return false end
    elseif row.receiptId ~= "unknown" then
        return false
    end
    return true
end

local function authorized(mission)
    if mission == nil or mission ~= g_currentMission
        or type(mission.getIsServer) ~= "function" then return false end
    local ok, server = pcall(mission.getIsServer, mission)
    return ok and server == true
end

local function profileDirectory()
    if type(getUserProfileAppPath) ~= "function" then return nil end
    local ok, profile = pcall(getUserProfileAppPath)
    if not ok or type(profile) ~= "string" or profile == "" then return nil end
    if profile:sub(-1) ~= "/" and profile:sub(-1) ~= "\\" then
        profile = profile .. "/"
    end
    return profile
end

-- Normalize only lexical aliases that we can substantiate. Keep the actual
-- profile spelling for GIANTS IO. A case-only collision on a drive path is
-- ambiguous without the storage owner's identity and is refused, not merged.
local function profileKey(profile)
    if type(profile) ~= "string" or profile == "" or profile:find("[%z%c]") then return nil end
    local drive = profile:match("^%a:[/\\]") ~= nil
    if not drive and (profile:find("\\", 1, true) or profile:find(":", 1, true) or profile:sub(1, 2) == "//") then
        return nil
    end
    local path = profile:gsub("\\", "/"):gsub("/+", "/")
    local relative = drive and path:sub(4) or path
    for part in relative:gmatch("[^/]+") do
        if part == "." or part == ".."
            or drive and (part:find('[<>:"|?*]') or part:find("[%. ]$") or part:find("~%d")) then return nil end
    end
    return path, drive
end

local function branchKey(profile, lineage, branch, claimSpelling)
    if not safePart(lineage) or not safePart(branch) then return nil, "BAD_LINEAGE" end
    local path, drive = profileKey(profile)
    if path == nil then return nil, "PROFILE_IDENTITY_AMBIGUOUS" end
    local key = path .. "\0" .. lineage .. "\0" .. branch
    if drive then
        local candidate = key:lower()
        local established = declaredWindowsBranches[candidate]
        if established ~= nil and established ~= key then return nil, "PROFILE_IDENTITY_AMBIGUOUS" end
        if claimSpelling then declaredWindowsBranches[candidate] = key end
    end
    return key
end

-- A committed career binds a particular server-profile journal. An empty
-- directory under a different profile must not reopen a previously bound
-- authority. Keep this hold even if that profile later changes back.
local function scopeProfile(mission, scope)
    local profile = profileDirectory()
    if scope == nil then return profile end
    if g_currentMission ~= mission or g_server ~= scope.server or checkpointScopes[mission] ~= scope then return nil end
    if getUserProfileAppPath ~= scope.profileGetter or branchKey(profile, scope.lineage, scope.branch) ~= scope.branchKey then
        scope.hold = scope.hold or "JOURNAL_PROFILE_CHANGED"
        return nil, scope.hold
    end
    return scope.profile
end

-- New enrollments use a recognizable namespace. Older schema-2 saves may
-- already use the same prefix and remain valid without enrollment metadata.
local function genesisLineage(lineage)
    return type(lineage) == "string" and lineage:sub(1, 2) == "g_"
end

local function branchProfile(mission, lineage, branch, writingRecord, retainingNativeOutcome)
    local scope = checkpointScopes[mission]
    if scope ~= nil and scope.lineage == lineage and scope.branch == branch then
        local profile, why = scopeProfile(mission, scope)
        if writingRecord and (scope.hold ~= nil or scope.staged ~= nil
            or not retainingNativeOutcome and (mission.missionInfo ~= scope.missionInfo
                or scope.missionInfo.savegameDirectory ~= scope.careerDirectory)) then
            return nil, scope.hold or "SAVE_AUTHORITY_CHANGED"
        end
        if writingRecord and scope.genesis ~= nil and scope.pilot == nil then
            return nil, "PILOT_WRITER_UNAVAILABLE"
        end
        return profile, why
    end
    -- A reserved namespace cannot be written from an unbound mission. The
    -- verified checkpoint distinguishes a genuine older g_ lineage.
    if writingRecord and genesisLineage(lineage) then return nil, "PILOT_WRITER_UNAVAILABLE" end
    return profileDirectory()
end

local function incidentDirectory(profile, lineage, branch)
    local root = profile .. "modSettings/FS25_SoilFertilizer/SpotIncidents"
    return root, root .. "/" .. lineage, root .. "/" .. lineage .. "/" .. branch
end

-- Bind the actual pre-end source vehicle, numbered unit and catalogue names.
-- The caller must provide a lineage/branch already tied to this career save;
-- this function does not establish or persist that lineage.
function SoilSpotIncidentJournal.makeIntent(mission, sprayer, source,
        sourceIndex, fillType, lineage, branch, incidentId, cycleSeq)
    if not authorized(mission) then return nil, "NOT_SERVER" end
    local ok, row = pcall(function()
        local system = mission.vehicleSystem
        local catalogue = g_fillTypeManager
        if type(system) ~= "table"
            or type(system.getVehicleByUniqueId) ~= "function"
            or type(catalogue) ~= "table"
            or type(catalogue.getFillTypeNameByIndex) ~= "function"
            or type(sprayer) ~= "table" or type(source) ~= "table"
            or sprayer.isServer ~= true or source.isServer ~= true
            or type(sourceIndex) ~= "number" or sourceIndex < 1
            or sourceIndex % 1 ~= 0 or sourceIndex == math.huge
            or type(fillType) ~= "number" or fillType < 1
            or fillType % 1 ~= 0 or fillType == math.huge then return nil end
        local sprayerUid, sourceUid = sprayer:getUniqueId(), source:getUniqueId()
        if type(sprayerUid) ~= "string" or sprayerUid == ""
            or type(sourceUid) ~= "string" or sourceUid == ""
            or system:getVehicleByUniqueId(sprayerUid) ~= sprayer
            or system:getVehicleByUniqueId(sourceUid) ~= source then return nil end
        local supported = source:getFillUnitSupportedFillTypes(sourceIndex)
        local unitCount = source.spec_fillUnit and source.spec_fillUnit.fillUnits
        if type(supported) ~= "table" or type(unitCount) ~= "table"
            or unitCount[sourceIndex] == nil
            or source:getFillUnitSupportsFillType(sourceIndex, fillType) ~= true
            or source:getFillUnitFillType(sourceIndex) ~= fillType then return nil end
        local count = #unitCount
        local actualCount = 0
        for key in pairs(unitCount) do
            actualCount = actualCount + 1
            if type(key) ~= "number" or key < 1 or key > count
                or key % 1 ~= 0 then return nil end
        end
        if actualCount ~= count or count < sourceIndex then return nil end
        local names = {}
        for index, enabled in pairs(supported) do
            if enabled then
                if type(index) ~= "number" or index < 1
                    or index % 1 ~= 0 then return nil end
                local name = catalogue:getFillTypeNameByIndex(index)
                if type(name) ~= "string"
                    or name:match("^[A-Za-z0-9_]+$") == nil then
                    return nil
                end
                names[#names + 1] = name
            end
        end
        table.sort(names)
        if #names == 0 then return nil end
        local productName = catalogue:getFillTypeNameByIndex(fillType)
        local capacity = source:getFillUnitCapacity(sourceIndex)
        local before = source:getFillUnitFillLevel(sourceIndex)
        local sprayerFarm, sourceFarm = sprayer:getOwnerFarmId(),
            source:getOwnerFarmId()
        local candidate = { schema = "2", lineage = lineage,
            branch = branch, incidentId = incidentId,
            cycleSeq = tostring(cycleSeq), phase = "intent",
            sprayerUid = sprayerUid, sourceUid = sourceUid,
            sprayerFarm = tostring(sprayerFarm),
            sourceFarm = tostring(sourceFarm),
            sprayerConfig = sprayer.configFileName,
            sourceConfig = source.configFileName,
            sourceIndex = tostring(sourceIndex),
            sourceUnitCount = tostring(count),
            sourceSupports = table.concat(names, ","),
            fillTypeName = productName,
            capacity = type(capacity) == "number"
                and string.format("%.17g", capacity) or "",
            before = type(before) == "number"
                and string.format("%.17g", before) or "",
            after = "unknown", observed = "unknown" }
        candidate.receiptId = "unknown"
        if not validRecord(candidate)
            or before > capacity then return nil end
        return candidate
    end)
    if not ok or row == nil then return nil, "IDENTITY_UNAVAILABLE" end
    return row
end

local function sameRecord(a, b)
    if not validRecord(a) or not validRecord(b) then return false end
    for _, field in ipairs(FIELDS) do
        if a[field] ~= b[field] then return false end
    end
    return true
end

local function loadRecord(path)
    local ok, value = pcall(function()
        local xml = XMLFile.load("sf_spotIncidentRead", path)
        if xml == nil then return nil end
        local row = {}
        local readOk = pcall(function()
            for _, field in ipairs(FIELDS) do
                row[field] = xml:getString("spotIncident#" .. field)
            end
        end)
        xml:delete()
        if not readOk or not validRecord(row) then return nil end
        return row
    end)
    return ok and value or nil
end

-- Never overwrite a divergent or torn pre-existing record. Save success alone
-- is insufficient: reopen the exact path and compare every field.
function SoilSpotIncidentJournal.writeImmutable(mission, row)
    if type(row) == "table" and (row.phase == "fallbackIntent"
        or row.phase == "fallbackObserved"
        or row.phase == "fallbackUnknown") then
        return nil, "PRIVATE_TRANSITION_REQUIRED"
    end
    return writeRecord(mission, row, false, false)
end

writeRecord = function(mission, row, requireFresh, allowSettled, retainingNativeOutcome)
    if not authorized(mission) then return nil, "NOT_SERVER" end
    if not validRecord(row) then return nil, "BAD_RECORD" end
    if row.phase == "settled" and not allowSettled then
        return nil, "PROOF_REQUIRED"
    end
    local frozen = {}
    for _, field in ipairs(FIELDS) do frozen[field] = row[field] end
    if type(createFolder) ~= "function"
        or type(fileExists) ~= "function"
        or type(XMLFile) ~= "table"
        or type(XMLFile.create) ~= "function"
        or type(XMLFile.load) ~= "function" then
        return nil, "STORAGE_UNAVAILABLE"
    end
    local profile, profileWhy = branchProfile(mission, frozen.lineage, frozen.branch, true, retainingNativeOutcome)
    if profile == nil then return nil, profileWhy or "STORAGE_UNAVAILABLE" end
    local root, lineageDir, branchDir = incidentDirectory(profile, frozen.lineage, frozen.branch)
    local key, keyWhy = branchKey(profile, frozen.lineage, frozen.branch, true)
    if key == nil then return nil, keyWhy end
    if uncertainPilotWriters[key] then return nil, uncertainPilotWriters[key] end
    local path = branchDir .. "/" .. frozen.incidentId .. "-" .. frozen.phase .. ".xml"
    local pilot = pilotWriters[key]
    if pilot ~= nil and (pilot.mission ~= mission or not requireFresh or not pilotCurrent(pilot)
        or pilot.nextId ~= frozen.incidentId or pilot.completed) then return nil, "PILOT_WRITER_UNAVAILABLE" end
    if writing[key] then return nil, "WRITER_BUSY" end
    writing[key] = true
    local result, reason
    local attempted, err = pcall(function()
        result, reason = writeUnlocked(profile, root,
            lineageDir, branchDir, path, frozen, requireFresh == true, pilot)
    end)
    writing[key] = nil
    if not attempted then return nil, "STORAGE_UNAVAILABLE" end
    if result ~= nil and pilot ~= nil then pilotRecordWritten(pilot, frozen) end
    return result, reason
end

-- Only the local guarded writer calls this. Keep every XML handle's cleanup
-- outside the potentially throwing save operation.
writeUnlocked = function(profile, root,
        lineageDir, branchDir, path, frozen, requireFresh, pilot)
    local okExists, exists = pcall(fileExists, path)
    if not okExists then return nil, "STORAGE_UNAVAILABLE" end
    if exists then
        if requireFresh then return nil, "RECORD_CONFLICT" end
        if sameRecord(loadRecord(path), frozen) then return path end
        return nil, "RECORD_CONFLICT"
    end
    local made = pcall(function()
        createFolder(profile .. "modSettings")
        createFolder(profile .. "modSettings/FS25_SoilFertilizer")
        createFolder(root)
        createFolder(lineageDir)
        createFolder(branchDir)
    end)
    if not made then return nil, "STORAGE_UNAVAILABLE" end
    local okCreate, xml = pcall(XMLFile.create,
        "sf_spotIncidentWrite", path, "spotIncident")
    if not okCreate or xml == nil then return nil, "WRITE_UNVERIFIED" end
    local okWrite, written, refusal = pcall(function()
        for _, field in ipairs(FIELDS) do
            xml:setString("spotIncident#" .. field, frozen[field])
        end
        local save = xml.save
        if pilot ~= nil and not pilotCurrent(pilot) then return nil, "PILOT_WRITER_CHANGED" end
        return save(xml) == true
    end)
    local okDelete = pcall(xml.delete, xml)
    if not okWrite or not written or not okDelete then
        return nil, refusal or "WRITE_UNVERIFIED"
    end
    if not sameRecord(loadRecord(path), frozen) then
        return nil, "READBACK_MISMATCH"
    end
    return path
end

-- Read-only startup inventory. Native Files.new delegates to getFiles and
-- exposes filename/isDirectory. Every file must be a complete immutable row;
-- a torn record, phase conflict, missing intent or sequence gap holds arming.
local function scanProfile(profile, lineage, branch)
    if type(Files) ~= "table" or type(Files.new) ~= "function"
        or type(XMLFile) ~= "table" or type(XMLFile.load) ~= "function" then
        return nil, "STORAGE_UNAVAILABLE"
    end
    local _, _, dir = incidentDirectory(profile, lineage, branch)
    local ok, listing = pcall(Files.new, dir)
    if not ok or type(listing) ~= "table" or type(listing.files) ~= "table" then
        return nil, "SCAN_UNAVAILABLE"
    end
    local fileCount, actualCount = #listing.files, 0
    for key in pairs(listing.files) do
        actualCount = actualCount + 1
        if type(key) ~= "number" or key < 1 or key > fileCount
            or key % 1 ~= 0 then return nil, "SCAN_CORRUPT" end
    end
    if actualCount ~= fileCount then return nil, "SCAN_CORRUPT" end
    local rows, maxId = {}, 0
    for _, file in ipairs(listing.files) do
        if type(file) ~= "table" or file.isDirectory ~= false
            or type(file.filename) ~= "string" then
            return nil, "SCAN_CORRUPT"
        end
        local id, phase = file.filename:match("^(i%d%d%d%d%d%d%d%d)%-(%a+)%.xml$")
        if parseIncidentId(id) == nil
            or (phase ~= "intent" and phase ~= "observed"
            and phase ~= "unknown" and phase ~= "settled"
            and phase ~= "fallbackIntent"
            and phase ~= "fallbackObserved"
            and phase ~= "fallbackUnknown") then
            return nil, "SCAN_CORRUPT"
        end
        local loaded = loadRecord(dir .. "/" .. file.filename)
        if loaded == nil or loaded.lineage ~= lineage
            or loaded.branch ~= branch or loaded.incidentId ~= id
            or loaded.phase ~= phase then return nil, "SCAN_CORRUPT" end
        local number = tonumber(id:sub(2))
        maxId = math.max(maxId, number)
        rows[number] = rows[number] or {}
        if rows[number][phase] ~= nil then return nil, "SCAN_CORRUPT" end
        rows[number][phase] = loaded
    end
    for number = 1, maxId do
        local phases = rows[number]
        if phases == nil or phases.intent == nil
            or (phases.observed ~= nil and phases.unknown ~= nil)
            or (phases.fallbackObserved ~= nil
                and phases.fallbackUnknown ~= nil) then
            return nil, "SCAN_INCOMPLETE"
        end
        if phases.settled ~= nil and (phases.observed == nil
            or (phases.fallbackIntent ~= nil
                and phases.fallbackObserved == nil)) then
            return nil, "SCAN_INCOMPLETE"
        end
        if phases.fallbackIntent ~= nil then
            local native = phases.observed
            if native == nil or native.after ~= native.before
                or tonumber(native.observed) ~= 0 then
                return nil, "SCAN_INCOMPLETE"
            end
            if phases.fallbackObserved ~= nil
                and tonumber(phases.fallbackObserved.observed) <= 0 then
                return nil, "SCAN_INCOMPLETE"
            end
        elseif phases.fallbackObserved ~= nil
            or phases.fallbackUnknown ~= nil then
            return nil, "SCAN_INCOMPLETE"
        end
        local outcome = phases.observed or phases.unknown
        if outcome ~= nil then
            for _, field in ipairs(IDENTITY_FIELDS) do
                if outcome[field] ~= phases.intent[field] then
                    return nil, "SCAN_IDENTITY_CHANGED"
                end
            end
        end
        for _, phase in ipairs({ "fallbackIntent", "fallbackObserved",
                "fallbackUnknown" }) do
            local fallback = phases[phase]
            if fallback ~= nil then
                for _, field in ipairs(IDENTITY_FIELDS) do
                    if fallback[field] ~= phases.intent[field] then
                        return nil, "SCAN_IDENTITY_CHANGED"
                    end
                end
            end
        end
        if phases.settled ~= nil then
            for _, field in ipairs(IDENTITY_FIELDS) do
                if phases.settled[field] ~= phases.intent[field] then
                    return nil, "SCAN_IDENTITY_CHANGED"
                end
            end
            local physical = phases.fallbackObserved or phases.observed
            if phases.settled.after ~= physical.after
                or phases.settled.observed ~= physical.observed then
                return nil, "SCAN_MEASUREMENT_CHANGED"
            end
        end
    end
    if maxId >= 99999999 then return nil, "SEQUENCE_EXHAUSTED" end
    return { rows = rows, nextId = string.format("i%08d", maxId + 1),
        maxId = maxId }
end

function SoilSpotIncidentJournal.scan(mission, lineage, branch)
    if not authorized(mission) then return nil, "NOT_SERVER" end
    if not safePart(lineage) or not safePart(branch) then return nil, "BAD_LINEAGE" end
    local profile, why = branchProfile(mission, lineage, branch)
    if profile == nil then return nil, why or "STORAGE_UNAVAILABLE" end
    return scanProfile(profile, lineage, branch)
end

local function copyRecord(row)
    local copied = {}
    for _, field in ipairs(FIELDS) do copied[field] = row[field] end
    return copied
end

local function copyInventory(inventory)
    local snapshot = { rows = {}, maxId = inventory.maxId }
    for number = 1, inventory.maxId do
        local phases = inventory.rows[number]
        snapshot.rows[number] = { intent = copyRecord(phases.intent) }
        if phases.observed ~= nil then
            snapshot.rows[number].observed = copyRecord(phases.observed)
        elseif phases.unknown ~= nil then
            snapshot.rows[number].unknown = copyRecord(phases.unknown)
        end
        if phases.fallbackIntent ~= nil then
            snapshot.rows[number].fallbackIntent =
                copyRecord(phases.fallbackIntent)
        end
        if phases.fallbackObserved ~= nil then
            snapshot.rows[number].fallbackObserved =
                copyRecord(phases.fallbackObserved)
        elseif phases.fallbackUnknown ~= nil then
            snapshot.rows[number].fallbackUnknown =
                copyRecord(phases.fallbackUnknown)
        end
        if phases.settled ~= nil then
            snapshot.rows[number].settled = copyRecord(phases.settled)
        end
    end
    return snapshot
end

local function sameInventoryPrefix(checkpoint, journal)
    if checkpoint.maxId > journal.maxId then return false end
    for number = 1, checkpoint.maxId do
        local saved, live = checkpoint.rows[number], journal.rows[number]
        if live == nil or not sameRecord(saved.intent, live.intent)
            or (saved.observed ~= nil) ~= (live.observed ~= nil)
            or (saved.unknown ~= nil) ~= (live.unknown ~= nil)
            or (saved.settled ~= nil) ~= (live.settled ~= nil)
            or (saved.fallbackIntent ~= nil)
                ~= (live.fallbackIntent ~= nil)
            or (saved.fallbackObserved ~= nil)
                ~= (live.fallbackObserved ~= nil)
            or (saved.fallbackUnknown ~= nil)
                ~= (live.fallbackUnknown ~= nil)
            or (saved.observed ~= nil
                and not sameRecord(saved.observed, live.observed))
            or (saved.unknown ~= nil
                and not sameRecord(saved.unknown, live.unknown))
            or (saved.fallbackIntent ~= nil
                and not sameRecord(saved.fallbackIntent,
                    live.fallbackIntent))
            or (saved.fallbackObserved ~= nil
                and not sameRecord(saved.fallbackObserved,
                    live.fallbackObserved))
            or (saved.fallbackUnknown ~= nil
                and not sameRecord(saved.fallbackUnknown,
                    live.fallbackUnknown))
            or (saved.settled ~= nil
                and not sameRecord(saved.settled, live.settled)) then
            return false
        end
    end
    return true
end

-- A newer committed save can add rows and phases, but it cannot replace or
-- omit any evidence that the last verified career checkpoint already named.
local function retainsCheckpointHistory(checkpoint, inventory)
    if checkpoint.maxId > inventory.maxId then return false end
    for number = 1, checkpoint.maxId do
        local saved, live = checkpoint.rows[number], inventory.rows[number]
        if live == nil then return false end
        for phase, record in pairs(saved) do
            if not sameRecord(record, live[phase]) then return false end
        end
    end
    return true
end

local function checkpointFile(directory)
    if type(directory) ~= "string" or directory == "" then return nil end
    return directory:gsub("\\", "/"):gsub("/+$", "") .. "/soilSpotIncidents.xml"
end

local function checkpointPath(mission, missionInfo)
    if not authorized(mission) or mission.missionInfo ~= missionInfo
        or type(missionInfo) ~= "table" then return nil end
    return checkpointFile(missionInfo.savegameDirectory)
end

local function genesisAuthority(mission)
    local native = SoilNativeSave
    local owner = type(native) == "table" and native.current
    local reader = type(owner) == "table" and owner.readSpotJournalGenesis
    if type(reader) ~= "function" or owner.closed or owner.mode ~= "OWN" or owner.mission ~= mission then return nil end
    return { native = native, owner = owner, reader = reader }
end

local function sameGenesisAuthority(mission, authority)
    return authority ~= nil and SoilNativeSave == authority.native and authority.native.current == authority.owner
        and not authority.owner.closed and authority.owner.mode == "OWN" and authority.owner.mission == mission
        and authority.owner.readSpotJournalGenesis == authority.reader
end

local function scopeGenesisCurrent(mission, scope)
    if scope.genesis == nil or sameGenesisAuthority(mission, scope.genesisAuthority) then return true end
    scope.hold = scope.hold or "GENESIS_OWNER_CHANGED"
    return false
end

local function liveScope(mission, scope, preparingPilot)
    return scope ~= nil and scope.hold == nil and scope.staged == nil
        and not uncertainPilotWriters[scope.branchKey]
        and scope.preparingPilot == preparingPilot
        and scopeGenesisCurrent(mission, scope)
        and checkpointPath(mission, scope.missionInfo) == scope.careerPath and scopeProfile(mission, scope) == scope.profile
        and (scope.pilot == nil or pilotCurrent(scope.pilot))
        and scopeGenesisCurrent(mission, scope)
        and g_currentMission == mission and g_server == scope.server
        and mission.missionInfo == scope.missionInfo
        and checkpointFile(scope.missionInfo.savegameDirectory) == scope.careerPath
        and scope.hold == nil and scope.staged == nil
        and scope.preparingPilot == preparingPilot
        and checkpointScopes[mission] == scope
end

local function sameGenesis(left, right)
    if left == nil or right == nil then return left == right end
    return left.id == right.id and left.attempt == right.attempt
end

local function sameCheckpoint(expected, actual)
    return actual ~= nil and actual.lineage == expected.lineage and actual.branch == expected.branch
        and actual.maxId == expected.maxId and sameGenesis(expected.genesis, actual.genesis)
        and sameInventoryPrefix(expected, actual)
end

local function readCheckpointXML(xml, root)
    local schema = xml:getString(root .. "#schema")
    local lineage = xml:getString(root .. "#lineage")
    local branch = xml:getString(root .. "#branch")
    local countText = xml:getString(root .. "#maxId")
    local count = tonumber(countText)
    if (schema ~= "2" and schema ~= "3") or not safePart(lineage)
        or (schema == "3" and not genesisLineage(lineage)) or not safePart(branch) or count == nil or count < 0
        or count > 99999999 or count % 1 ~= 0
        or tostring(count) ~= countText then return nil end
    if type(xml.getNumOfElements) ~= "function"
        or xml:getNumOfElements(root .. ".incident") ~= count then
        return nil
    end
    local genesis
    local id, attempt = xml:getString(root .. "#enrollmentId"), xml:getString(root .. "#originAttempt")
    if schema == "3" then
        if not safePart(id) or not positiveInteger(attempt) or tostring(tonumber(attempt)) ~= attempt then return nil end
        genesis = { id = id, attempt = attempt }
    elseif id ~= nil or attempt ~= nil then
        return nil
    end
    local result = { lineage = lineage, branch = branch, maxId = count, rows = {}, genesis = genesis }
    for number = 1, count do
        local base = root .. ".incident(" .. (number - 1) .. ")"
        local phase = xml:getString(base .. "#phase")
        if phase ~= "intent" and phase ~= "observed"
            and phase ~= "unknown" and phase ~= "settled"
            and phase ~= "fallbackIntent"
            and phase ~= "fallbackObserved"
            and phase ~= "fallbackUnknown" then
            return nil
        end
        local hasFallback = phase == "fallbackIntent"
            or phase == "fallbackObserved"
            or phase == "fallbackUnknown"
            or (phase == "settled"
                and xml:getNumOfElements(base .. ".fallbackIntent")
                    == 1)
        if xml:getNumOfElements(base .. ".intent") ~= 1
            or xml:getNumOfElements(base .. ".outcome")
                ~= (phase == "intent" and 0 or 1)
            or xml:getNumOfElements(base .. ".fallbackIntent")
                ~= (hasFallback and 1 or 0)
            or xml:getNumOfElements(base .. ".fallbackOutcome")
                ~= ((phase == "fallbackObserved"
                    or phase == "fallbackUnknown"
                    or phase == "settled" and hasFallback)
                    and 1 or 0)
            or xml:getNumOfElements(base .. ".settlement")
                ~= (phase == "settled" and 1 or 0) then return nil end
        local function readRow(label)
            local row = {}
            for _, field in ipairs(FIELDS) do
                row[field] = xml:getString(base .. "." .. label .. "#" .. field)
            end
            return validRecord(row) and row or nil
        end
        local intent = readRow("intent")
        if intent == nil or intent.phase ~= "intent"
            or parseIncidentId(intent.incidentId) ~= number then
            return nil
        end
        local phases = { intent = intent }
        if phase ~= "intent" then
            local outcome = readRow("outcome")
            local outcomePhase = phase == "unknown"
                and "unknown" or "observed"
            if outcome == nil or outcome.phase ~= outcomePhase
                or parseIncidentId(outcome.incidentId) ~= number then
                return nil
            end
            for _, field in ipairs(IDENTITY_FIELDS) do
                if outcome[field] ~= intent[field] then return nil end
            end
            phases[outcomePhase] = outcome
            if hasFallback then
                if outcomePhase ~= "observed"
                    or outcome.after ~= intent.before
                    or tonumber(outcome.observed) ~= 0 then
                    return nil
                end
                local fallbackIntent = readRow("fallbackIntent")
                if fallbackIntent == nil
                    or fallbackIntent.phase ~= "fallbackIntent" then
                    return nil
                end
                for _, field in ipairs(IDENTITY_FIELDS) do
                    if fallbackIntent[field] ~= intent[field] then
                        return nil
                    end
                end
                phases.fallbackIntent = fallbackIntent
                if phase ~= "fallbackIntent" then
                    local fallback = readRow("fallbackOutcome")
                    local fallbackPhase = phase == "fallbackUnknown"
                        and "fallbackUnknown" or "fallbackObserved"
                    if fallback == nil
                        or fallback.phase ~= fallbackPhase then
                        return nil
                    end
                    if fallbackPhase == "fallbackObserved"
                        and tonumber(fallback.observed) <= 0 then
                        return nil
                    end
                    for _, field in ipairs(IDENTITY_FIELDS) do
                        if fallback[field] ~= intent[field] then
                            return nil
                        end
                    end
                    phases[fallbackPhase] = fallback
                end
            end
            if phase == "settled" then
                local settlement = readRow("settlement")
                local physical = phases.fallbackObserved or outcome
                if settlement == nil or settlement.phase ~= "settled"
                    or parseIncidentId(settlement.incidentId) ~= number
                    or settlement.after ~= physical.after
                    or settlement.observed ~= physical.observed then
                    return nil
                end
                for _, field in ipairs(IDENTITY_FIELDS) do
                    if settlement[field] ~= intent[field] then
                        return nil
                    end
                end
                phases.settled = settlement
            end
        end
        result.rows[number] = phases
    end
    return result
end

local function readCheckpoint(path)
    if path == nil then return nil end
    local ok, snapshot = pcall(function()
        local xml = XMLFile.load("sf_spotCheckpointRead", path)
        if xml == nil then return nil end
        local readOk, value = pcall(readCheckpointXML, xml, "spotIncidentCheckpoint")
        local closed = pcall(xml.delete, xml)
        return readOk and closed and value or nil
    end)
    return ok and snapshot or nil
end

local function writeCheckpointXML(xml, root, snapshot)
    local genesis = snapshot.genesis
    xml:setString(root .. "#schema", genesis ~= nil and "3" or "2")
    if genesis ~= nil then
        xml:setString(root .. "#enrollmentId", genesis.id)
        xml:setString(root .. "#originAttempt", genesis.attempt)
    end
    xml:setString(root .. "#lineage", snapshot.lineage)
    xml:setString(root .. "#branch", snapshot.branch)
    xml:setString(root .. "#maxId", tostring(snapshot.maxId))
    for number = 1, snapshot.maxId do
        local phases = snapshot.rows[number]
        local phase = phases.settled ~= nil and "settled"
            or phases.fallbackObserved ~= nil and "fallbackObserved"
            or phases.fallbackUnknown ~= nil and "fallbackUnknown"
            or phases.fallbackIntent ~= nil and "fallbackIntent"
            or phases.observed ~= nil and "observed"
            or phases.unknown ~= nil and "unknown" or "intent"
        local base = root .. ".incident(" .. (number - 1) .. ")"
        xml:setString(base .. "#phase", phase)
        local function writeRow(label, row)
            for _, field in ipairs(FIELDS) do
                xml:setString(base .. "." .. label .. "#" .. field,
                    row[field])
            end
        end
        writeRow("intent", phases.intent)
        if phase ~= "intent" then
            writeRow("outcome", phases.observed or phases.unknown)
        end
        if phases.fallbackIntent ~= nil then
            writeRow("fallbackIntent", phases.fallbackIntent)
        end
        if phases.fallbackObserved ~= nil
            or phases.fallbackUnknown ~= nil then
            writeRow("fallbackOutcome",
                phases.fallbackObserved or phases.fallbackUnknown)
        end
        if phase == "settled" then
            writeRow("settlement", phases.settled)
        end
    end
end

-- The standalone writer and the companion file use the same complete row
-- grammar. A detached read or write here grants no journal authority.
function SoilSpotIncidentJournal.readEmbeddedCheckpoint(xml, root)
    if xml:getNumOfElements(root) ~= 1 then return nil end
    return readCheckpointXML(xml, root)
end

function SoilSpotIncidentJournal.writeEmbeddedCheckpoint(xml, root, snapshot)
    if xml:getNumOfElements(root) ~= 0 then return false end
    writeCheckpointXML(xml, root, snapshot)
    return sameCheckpoint(snapshot, SoilSpotIncidentJournal.readEmbeddedCheckpoint(xml, root))
end

function SoilSpotIncidentJournal.checkpointContent(snapshot)
    local parts = {}
    local function add(value)
        parts[#parts + 1] = value == nil and "-" or #value .. ":" .. value
    end
    add(snapshot.lineage)
    add(snapshot.branch)
    add(snapshot.genesis and snapshot.genesis.id)
    add(snapshot.genesis and snapshot.genesis.attempt)
    add(tostring(snapshot.maxId))
    local phases = { "intent", "observed", "unknown", "fallbackIntent", "fallbackObserved", "fallbackUnknown", "settled" }
    for number = 1, snapshot.maxId do
        for _, phase in ipairs(phases) do
            local row = snapshot.rows[number][phase]
            add(row and phase)
            if row ~= nil then
                for _, field in ipairs(FIELDS) do add(row[field]) end
            end
        end
    end
    return table.concat(parts)
end

function SoilSpotIncidentJournal.matchesEmbeddedCheckpoint(snapshot, actual)
    return snapshot ~= nil and sameCheckpoint(snapshot, actual)
end

function SoilSpotIncidentJournal.matchesCareerCheckpoint(directory, snapshot)
    return snapshot ~= nil and sameCheckpoint(snapshot, readCheckpoint(checkpointFile(directory)))
end

-- The career callback supplies the staging missionInfo path. This writes a
-- snapshot and reopens it; it does not claim the native save has committed.
local function writeCheckpoint(mission, missionInfo, lineage, branch, genesis, first, validateDestination)
    if genesis ~= nil and not genesisLineage(lineage) then return nil, "GENESIS_CHECKPOINT_REQUIRED" end
    local path = checkpointPath(mission, missionInfo)
    if path == nil then return nil, "NOT_SERVER" end
    local inventory, scanWhy = SoilSpotIncidentJournal.scan(mission,
        lineage, branch)
    if inventory == nil then return nil, scanWhy end
    if first and inventory.maxId ~= 0 then return nil, "GENESIS_BRANCH_NOT_EMPTY" end
    local frozen = copyInventory(inventory)
    frozen.lineage, frozen.branch, frozen.genesis = lineage, branch, genesis
    if type(XMLFile) ~= "table" or type(XMLFile.create) ~= "function" then
        return nil, "STORAGE_UNAVAILABLE"
    end
    if validateDestination ~= nil then
        local allowed, why = validateDestination(path, frozen)
        if not allowed then return nil, why end
    end
    local okCreate, xml = pcall(XMLFile.create,
        "sf_spotCheckpointWrite", path, "spotIncidentCheckpoint")
    if not okCreate or xml == nil then return nil, "WRITE_UNVERIFIED" end
    local okWrite, saved = pcall(function()
        local root = "spotIncidentCheckpoint"
        writeCheckpointXML(xml, root, frozen)
        return xml:save() == true
    end)
    local closed = pcall(xml.delete, xml)
    if not okWrite or not saved or not closed then
        return nil, "WRITE_UNVERIFIED"
    end
    local reopened = readCheckpoint(path)
    if reopened == nil or reopened.lineage ~= lineage
        or reopened.branch ~= branch
        or reopened.maxId ~= frozen.maxId or not sameGenesis(reopened.genesis, genesis)
        or not sameInventoryPrefix(reopened, frozen) then
        return nil, "READBACK_MISMATCH"
    end
    return path, nil, reopened
end

-- The native save owner must positively attest the separately persisted
-- create-only profile reservation. There is no automatic provider.
local function verifyGenesisReservation(mission, profile, path, lineage, branch, genesis, requiredState, authority)
    if genesis == nil then return false end
    local key = branchKey(profile, lineage, branch)
    local getter, server = getUserProfileAppPath, g_server
    if key == nil or server == nil or not sameGenesisAuthority(mission, authority) then return false end
    local function current()
        return branchKey(profileDirectory(), lineage, branch) == key and getUserProfileAppPath == getter
            and sameGenesisAuthority(mission, authority) and g_currentMission == mission and g_server == server
    end
    if not current() then return false end
    local ok, data = pcall(authority.reader, authority.owner, profile, lineage, branch, genesis.id)
    return ok and type(data) == "table" and current()
        and rawget(data, "profile") == profile and rawget(data, "careerPath") == path
        and rawget(data, "id") == genesis.id and rawget(data, "lineage") == lineage and rawget(data, "branch") == branch
        and rawget(data, "state") == requiredState and (requiredState ~= "committed" or rawget(data, "attempt") == genesis.attempt)
end

local function verifyEnrollment(plan, state, attempt)
    return verifyGenesisReservation(plan.mission, plan.profile, plan.path, plan.lineage, plan.branch,
        { id = plan.id, attempt = attempt }, state, plan)
end

-- Reload comparison is read-only. Even a matching prefix with new journal
-- suffix requires review: the loaded vehicle save may predate physical loss.
local function compareCareer(mission, missionInfo, lineage, branch, authority, profile)
    local path = checkpointPath(mission, missionInfo)
    if path == nil then return nil, "NOT_SERVER" end
    if profile == nil then
        local current, why = branchProfile(mission, lineage, branch)
        if current == nil then return nil, why or "STORAGE_UNAVAILABLE" end
        profile = current
    end
    local checkpoint = readCheckpoint(path)
    if checkpoint == nil or checkpoint.lineage ~= lineage
        or checkpoint.branch ~= branch then
        return nil, "CHECKPOINT_UNAVAILABLE"
    end
    if checkpoint.genesis ~= nil
        and not verifyGenesisReservation(mission, profile, path, lineage, branch, checkpoint.genesis, "committed", authority) then
        return nil, "GENESIS_RESERVATION_UNVERIFIED"
    end
    local inventory, reason = scanProfile(profile, lineage, branch)
    if inventory == nil then return nil, reason end
    if not sameInventoryPrefix(checkpoint, inventory) then
        return nil, "JOURNAL_CHECKPOINT_CONFLICT"
    end
    if inventory.maxId > checkpoint.maxId then return nil, "JOURNAL_AHEAD_REVIEW" end
    if checkpoint.genesis ~= nil and (not verifyGenesisReservation(mission, profile, path, lineage, branch,
        checkpoint.genesis, "committed", authority) or checkpointPath(mission, missionInfo) ~= path
        or not sameGenesisAuthority(mission, authority)) then return nil, "GENESIS_RESERVATION_UNVERIFIED" end
    inventory.lineage, inventory.branch = lineage, branch
    inventory.genesis = checkpoint.genesis
    return inventory
end

function SoilSpotIncidentJournal.compareCareer(mission, missionInfo, lineage, branch)
    return compareCareer(mission, missionInfo, lineage, branch, genesisAuthority(mission))
end

function SoilSpotIncidentJournal.unresolved(mission, lineage, branch)
    local inventory, reason = SoilSpotIncidentJournal.scan(mission,
        lineage, branch)
    if inventory == nil then return nil, reason end
    for number = 1, inventory.maxId do
        if inventory.rows[number].settled == nil then
            return true, number
        end
    end
    return false
end

-- Bind only a reviewed, already committed matching career checkpoint. This
-- enrolls future saves; it does not authorize spraying or resolve incidents.
local function genesisCurrent(plan)
    local mission, native, owner, career = plan.mission, plan.native, plan.owner, plan.career
    return g_currentMission == mission and g_server == plan.server and mission.missionInfo == career
        and enrollments[mission] == plan and checkpointScopes[mission] == nil and plan.hold == nil
        and SoilNativeSave == native and native.current == owner and owner.mission == mission
        and owner.mode == "OWN" and not owner.closed
        and owner.reserveSpotJournalGenesis == plan.reserve and owner.readSpotJournalGenesis == plan.reader
        and owner.attestSpotJournalGenesisPromotion == plan.promote
        and SoilFineGridSave == plan.save and plan.save.ownsCheckpointStage == plan.ownsStage
        and plan.save.firstEnrollmentSaveStatus == plan.readSaveStatus
        and plan.soil.fineGridRegistry == plan.registry and plan.registry.sc == plan.sidecar
        and plan.sidecar.committed == true
        and getUserProfileAppPath == plan.profileGetter
end

local function genesisAbsent(path)
    local ok, present = pcall(fileExists, path)
    return ok and present == false
end

local function genesisBranchEmpty(plan)
    local key = branchKey(plan.profile, plan.lineage, plan.branch, true)
    if key == nil or uncertainPilotWriters[key] or writing[key] or pilotWriters[key] ~= nil then return false end
    local inventory = scanProfile(plan.profile, plan.lineage, plan.branch)
    return inventory ~= nil and inventory.maxId == 0
end

-- The approved storage owner must reserve the fresh lineage before the
-- career save. Absence of a journal alone is not enrollment authority.
function SoilSpotIncidentJournal.prepareFirstEnrollment(mission, soil)
    local native, save, server = SoilNativeSave, SoilFineGridSave, g_server
    local owner = type(native) == "table" and native.current
    local info = mission and mission.missionInfo
    if type(owner) ~= "table" or owner.closed or owner.mode ~= "OWN" or owner.mission ~= mission
        or type(owner.reserveSpotJournalGenesis) ~= "function" or type(owner.readSpotJournalGenesis) ~= "function"
        or type(owner.attestSpotJournalGenesisPromotion) ~= "function"
        or type(save) ~= "table" or type(save.pinEffectAuthority) ~= "function"
        or type(save.ownsCheckpointStage) ~= "function" or server == nil or g_currentMission ~= mission
        or enrollments[mission] ~= nil or checkpointScopes[mission] ~= nil then return nil, "GENESIS_OWNER_UNAVAILABLE" end
    local registry = type(soil) == "table" and soil.fineGridRegistry
    if type(registry) ~= "table" then return nil, "GENESIS_OWNER_UNAVAILABLE" end
    local plan = { mission = mission, native = native, owner = owner, career = info, server = server,
        save = save, ownsStage = save.ownsCheckpointStage, soil = soil, registry = registry, sidecar = registry.sc,
        readSaveStatus = save.firstEnrollmentSaveStatus,
        profileGetter = getUserProfileAppPath, reserve = owner.reserveSpotJournalGenesis,
        reader = owner.readSpotJournalGenesis, promote = owner.attestSpotJournalGenesisPromotion,
        verifyFinal = native.ownsCheckpointCallback }
    enrollments[mission] = plan
    local ok, prepared, why = pcall(function()
        local path, profile = checkpointPath(mission, info), profileDirectory()
        local pin = save.pinEffectAuthority(mission, soil, registry)
        if path == nil or not profileKey(profile) or type(pin) ~= "function" or not genesisCurrent(plan)
            or not genesisAbsent(path) or not pin() then return nil, "GENESIS_ORIGIN_UNVERIFIED" end
        plan.path, plan.profile = path, profile
        plan.careerDirectory = info.savegameDirectory
        plan.reserveStarted = true
        local reserved = plan.reserve(owner, profile, path)
        if type(reserved) ~= "table" or not safePart(reserved.lineage) or not genesisLineage(reserved.lineage)
            or not safePart(reserved.branch) or not safePart(reserved.id) then return nil, "GENESIS_RESERVATION_UNVERIFIED" end
        plan.lineage, plan.branch, plan.id = reserved.lineage, reserved.branch, reserved.id
        if profileDirectory() ~= profile
            or not verifyEnrollment(plan, "reserved")
            or not genesisBranchEmpty(plan) or not genesisAbsent(path) or not pin() or not genesisCurrent(plan) then
            return nil, "GENESIS_ORIGIN_CHANGED"
        end
        plan.ready = true
        return true
    end)
    if ok and prepared then return true end
    if plan.reserveStarted then
        plan.hold = why or "GENESIS_RESERVATION_UNCERTAIN"
        return nil, plan.hold
    end
    enrollments[mission] = nil
    return nil, why or "GENESIS_ORIGIN_UNVERIFIED"
end

function SoilSpotIncidentJournal.hasGenesisEnrollment(mission)
    local plan = enrollments[mission]
    return plan ~= nil and plan.ready == true and plan.hold == nil and not plan.finished
end

-- A commissioned mission can wait for this particular owned save without
-- treating a missing checkpoint on an ordinary career as a pending enrollment.
function SoilSpotIncidentJournal.pendingFirstEnrollment(mission, soil)
    local plan = enrollments[mission]
    if plan == nil or plan.finished then return nil end
    if plan.hold ~= nil then return plan.hold end
    if plan.soil ~= soil or not genesisCurrent(plan) then return "GENESIS_OWNER_CHANGED" end
    if plan.ready ~= true then return "GENESIS_RESERVATION_IN_PROGRESS" end
    local read = plan.readSaveStatus
    if type(read) == "function" then
        local status = read(mission, soil)
        if not genesisCurrent(plan) or plan.save.firstEnrollmentSaveStatus ~= read then return "GENESIS_OWNER_CHANGED" end
        if status ~= nil then return status end
    end
    return "GENESIS_WAITING_FOR_SAVE"
end

-- Read-only proof for an exact owned attempt that ended before any journal
-- stage. Waiting ticks read the cached participant result, not storage.
function SoilSpotIncidentJournal.canRetryFirstEnrollment(mission, soil)
    local plan = enrollments[mission]
    return plan ~= nil and plan.soil == soil and plan.ready == true and not plan.finished
        and plan.stageContext == nil and genesisCurrent(plan)
        and profileDirectory() == plan.profile
        and verifyEnrollment(plan, "reserved")
        and genesisBranchEmpty(plan) and genesisAbsent(plan.path) and genesisCurrent(plan)
        and checkpointFile(plan.career.savegameDirectory) == plan.path
end

local function stageGenesis(plan, missionInfo, soil, context, embedded)
    local mission = plan.mission
    local number = type(context) == "table" and context.attemptId
    local attempt = type(number) == "number" and tostring(number)
    local function current()
        return genesisCurrent(plan) and plan.staged == nil and plan.ready and missionInfo == plan.career
            and soil == plan.soil and positiveInteger(attempt) and profileDirectory() == plan.profile
            and plan.ownsStage(mission, soil, missionInfo, context, plan.careerDirectory)
            and genesisAbsent(plan.path) and genesisCurrent(plan)
    end
    local function reject(reason)
        plan.hold = plan.hold or reason
        return nil, plan.hold
    end
    if plan.stageContext ~= nil then return reject("GENESIS_STAGE_UNVERIFIED") end
    plan.stageContext = context
    if plan.readSaveStatus ~= nil and plan.readSaveStatus(mission, soil) == "GENESIS_PRESTAGE_UNVERIFIED" then
        return reject("GENESIS_PRESTAGE_UNVERIFIED")
    end
    if not current() or not verifyEnrollment(plan, "reserved")
        or not genesisBranchEmpty(plan) or not current() then return reject("GENESIS_STAGE_UNVERIFIED") end
    local stagedPath, why, snapshot = writeCheckpoint(mission, missionInfo, plan.lineage,
        plan.branch, { id = plan.id, attempt = attempt }, true, function(path, frozen)
            if embedded ~= nil and not sameCheckpoint(embedded, frozen) then return false, "CHECKPOINT_STANDALONE_CHANGED" end
            if path == plan.path or not genesisAbsent(path) or not current()
                or checkpointFile(missionInfo.savegameDirectory) ~= path then return false, "GENESIS_STAGE_UNVERIFIED" end
            return true
        end)
    if stagedPath == nil or snapshot == nil or snapshot.maxId ~= 0 or not genesisBranchEmpty(plan) or not current() then
        return reject(why or "GENESIS_STAGE_UNVERIFIED")
    end
    plan.staged = { context = context, snapshot = snapshot, path = stagedPath }
    return stagedPath
end

-- Keep the comparison pinned to the private staged image. The fine owner
-- may reread it after acquiring its whole-generation storage grant.
local function promotedWitness(state, path, expected, current, reason)
    local function verify()
        if not current() then return false end
        local matched = sameCheckpoint(expected, readCheckpoint(path))
        if not current() then return false end
        if not matched then
            state.hold = reason
            return false
        end
        return true
    end
    return verify, current
end

local function finishGenesis(plan, context, destination, verifiedCareer, stillVerified)
    local staged, mission = plan.staged, plan.mission
    if staged == nil or staged.context ~= context then return nil, "GENESIS_ATTEMPT_UNAVAILABLE" end
    local function reject(reason)
        plan.hold = plan.hold or reason
        return nil, plan.hold
    end
    local verifyFinal = plan.verifyFinal
    local function sameDestination()
        local current = checkpointFile(rawget(plan.career, "savegameDirectory"))
        if current == plan.path then return true end
        -- OWN participants finish before the engine restores the career path.
        -- A staging redirect can only be accepted in that exact FINAL window.
        local participants = plan.owner.participants
        local spec = type(participants) == "table" and participants.soilFineGrid
        return current == staged.path and type(spec) == "table" and type(verifyFinal) == "function"
            and plan.native.ownsCheckpointCallback == verifyFinal
            and verifyFinal(plan.owner, "soilFineGrid", spec, context, "FINAL", destination) == true
    end
    if not verifiedCareer or checkpointFile(destination) ~= plan.path or not authorized(mission) or not sameDestination()
        or profileDirectory() ~= plan.profile or not genesisCurrent(plan) then return reject("GENESIS_PROMOTION_UNVERIFIED") end
    local expected, loaded = staged.snapshot, readCheckpoint(plan.path)
    local function matches(row)
        return row ~= nil and row.maxId == 0 and row.lineage == plan.lineage and row.branch == plan.branch
            and sameGenesis(expected.genesis, row.genesis)
    end
    if not matches(loaded) or not genesisBranchEmpty(plan)
        or (stillVerified ~= nil and not stillVerified()) or not sameDestination() or not genesisCurrent(plan) then
        return reject("GENESIS_PROMOTION_UNVERIFIED")
    end
    -- The provider attests original absence at native promotion and records
    -- the committed reservation. A Lua save callback alone cannot prove it.
    local attested, promotion = pcall(plan.promote, plan.owner, plan.profile, plan.path,
        plan.lineage, plan.branch, plan.id, expected.genesis.attempt)
    if not attested or promotion ~= true
        or not verifyEnrollment(plan, "committed", expected.genesis.attempt)
        or not genesisBranchEmpty(plan) or not matches(readCheckpoint(plan.path))
        or (stillVerified ~= nil and not stillVerified()) or not sameDestination()
        or not genesisCurrent(plan) then return reject("GENESIS_PROMOTION_UNVERIFIED") end
    plan.finished, plan.staged = true, nil
    local verify, current = promotedWitness(plan, plan.path, expected, function()
        return g_currentMission == mission and g_server == plan.server and enrollments[mission] == plan
            and rawget(mission, "missionInfo") == plan.career and plan.finished and plan.hold == nil
            and SoilNativeSave == plan.native and rawget(plan.native, "current") == plan.owner
    end, "GENESIS_PROMOTION_UNVERIFIED")
    return true, nil, verify, current
end

local function bindCheckpoint(mission, missionInfo, lineage, branch, authority, pinnedProfile)
    local genesis = enrollments[mission]
    if genesis ~= nil and (genesis.hold ~= nil or not genesis.finished) then
        return nil, genesis.hold or "GENESIS_NOT_COMMITTED"
    end
    if checkpointScopes[mission] ~= nil then
        return nil, "SCOPE_ALREADY_BOUND"
    end
    local server, path = g_server, checkpointPath(mission, missionInfo)
    local profileGetter, profile = getUserProfileAppPath, pinnedProfile or profileDirectory()
    if path == nil or profile == nil then return nil, "SAVE_AUTHORITY_CHANGED" end
    local key, keyWhy = branchKey(profile, lineage, branch)
    if key == nil then return nil, keyWhy end
    if uncertainPilotWriters[key] then return nil, uncertainPilotWriters[key] end
    if writing[key] or pilotWriters[key] ~= nil then return nil, "WRITER_BUSY" end
    local inventory, reason = compareCareer(mission, missionInfo, lineage, branch, authority, profile)
    if inventory == nil then return nil, reason end
    if genesis ~= nil and (lineage ~= genesis.lineage or branch ~= genesis.branch
        or inventory.genesis == nil or inventory.genesis.id ~= genesis.id or path ~= genesis.path) then
        return nil, "GENESIS_RESERVATION_UNVERIFIED"
    end
    if checkpointPath(mission, missionInfo) ~= path or profileDirectory() ~= profile then return nil, "SAVE_AUTHORITY_CHANGED" end
    if inventory.genesis ~= nil then
        local final = readCheckpoint(path)
        if final == nil or final.lineage ~= lineage or final.branch ~= branch or final.maxId ~= inventory.maxId
            or not sameGenesis(final.genesis, inventory.genesis) or not sameInventoryPrefix(final, inventory)
            or not sameGenesisAuthority(mission, authority) then return nil, "GENESIS_RESERVATION_UNVERIFIED" end
    end
    if getUserProfileAppPath ~= profileGetter or g_currentMission ~= mission or g_server ~= server
        or mission.missionInfo ~= missionInfo or checkpointFile(missionInfo.savegameDirectory) ~= path
        or checkpointScopes[mission] ~= nil then return nil, "SAVE_AUTHORITY_CHANGED" end
    local verifiedKey, verifiedWhy = branchKey(profile, lineage, branch, true)
    if verifiedKey ~= key then return nil, verifiedWhy or "SAVE_AUTHORITY_CHANGED" end
    if uncertainPilotWriters[key] then return nil, uncertainPilotWriters[key] end
    if writing[key] or pilotWriters[key] ~= nil then return nil, "WRITER_BUSY" end
    local _, _, directory = incidentDirectory(profile, lineage, branch)
    checkpointScopes[mission] = { lineage = lineage, branch = branch,
        missionInfo = missionInfo, server = server, careerPath = path,
        careerDirectory = missionInfo.savegameDirectory, profile = profile, profileGetter = profileGetter,
        branchDirectory = directory, branchKey = key, verifiedCheckpoint = inventory,
        genesis = inventory.genesis, genesisAuthority = inventory.genesis ~= nil and authority or nil }
    return true
end

function SoilSpotIncidentJournal.bindCheckpoint(mission, missionInfo, lineage, branch)
    return bindCheckpoint(mission, missionInfo, lineage, branch, genesisAuthority(mission))
end

-- On authoritative career load, derive the branch from the committed
-- checkpoint itself. No caller-provided lineage or branch can select a
-- different journal, and absence cannot be treated as an empty history.
function SoilSpotIncidentJournal.bindExistingCheckpoint(mission, missionInfo)
    local existing = checkpointScopes[mission]
    if existing ~= nil then
        if existing.missionInfo == missionInfo and liveScope(mission, existing) then return true end
        return nil, existing.hold or "SAVE_AUTHORITY_CHANGED"
    end
    local server, authority = g_server, genesisAuthority(mission)
    local path = checkpointPath(mission, missionInfo)
    if path == nil or server == nil then return nil, "SAVE_AUTHORITY_CHANGED" end
    local profileGetter, profile = getUserProfileAppPath, profileDirectory()
    if profile == nil then return nil, "STORAGE_UNAVAILABLE" end
    local checkpoint = readCheckpoint(path)
    if checkpoint == nil then return nil, "CHECKPOINT_UNAVAILABLE" end
    if checkpointPath(mission, missionInfo) ~= path or profileDirectory() ~= profile
        or getUserProfileAppPath ~= profileGetter or g_server ~= server or g_currentMission ~= mission
        or mission.missionInfo ~= missionInfo or checkpointFile(missionInfo.savegameDirectory) ~= path then
        return nil, "SAVE_AUTHORITY_CHANGED"
    end
    return bindCheckpoint(mission, missionInfo, checkpoint.lineage, checkpoint.branch, authority, profile)
end

-- Indexed mode is an explicit one-operation pilot. The native save owner
-- must supply a branch-writer lease. Ordinary missions have no such provider.
-- The provider returns validation and release closures bound to the exact
-- grant. Release can only surrender that grant, even if admission fails
-- or the original save owner has been displaced. Only true confirms it.
local pilotPhases = { "intent", "observed", "unknown", "fallbackIntent",
    "fallbackObserved", "fallbackUnknown", "settled" }

local function pilotPointers(pilot)
    local scope, mission = pilot.scope, pilot.mission
    local nativeSave = pilot.nativeSave
    return g_currentMission == mission and g_server == scope.server
        and checkpointScopes[mission] == scope and scope.pilot == pilot and scope.hold == nil
        and not pilot.retiring and scope.staged == nil and mission.missionInfo == scope.missionInfo
        and checkpointFile(scope.missionInfo.savegameDirectory) == scope.careerPath
        and getUserProfileAppPath == scope.profileGetter
        and SoilNativeSave == nativeSave and nativeSave.current == pilot.owner and not pilot.owner.closed
        and pilot.owner.mission == mission and pilot.owner.mode == "OWN" and pilot.owner.attempt == nil
        and rawget(mission, "stockGuard") == nil and pilot.owner.pinSpotJournalWriter == pilot.startLease
        and pilot.owner.pinIdleSpotJournalWindow == pilot.pinWindow and g_savegameController == pilot.controller
        and pilotWriters[scope.branchKey] == pilot
end

pilotCurrent = function(pilot)
    local scope, owner = pilot.scope, pilot.owner
    if pilot.retiring or scope.staged ~= nil or SoilNativeSave == pilot.nativeSave
        and pilot.nativeSave.current == owner and owner.attempt ~= nil then return false end
    if not pilotPointers(pilot) then
        scope.hold = scope.hold or "PILOT_WRITER_CHANGED"
        return false
    end
    -- A save can start and finish inside either callback, leaving an idle
    -- owner again. Pin this validation, not the lifetime of the lease.
    local attemptId = owner.nextAttemptId
    local windowOk, window, reason = pcall(pilot.pinWindow, owner)
    -- An in-progress native save can be a temporary refusal between operations.
    if not windowOk or type(window) ~= "function" then
        if not windowOk or reason ~= "NATIVE_SAVE_BUSY" or not pilotPointers(pilot) then
            scope.hold = scope.hold or "PILOT_WRITER_CHANGED"
        end
        return false
    end
    if owner.nextAttemptId ~= attemptId or not window() or not pilotPointers(pilot) then
        scope.hold = scope.hold or "PILOT_WRITER_CHANGED"
        return false
    end
    local ok, owned = pcall(pilot.lease)
    if not ok or owned ~= true or not window() or owner.nextAttemptId ~= attemptId
        or scopeProfile(pilot.mission, scope) ~= scope.profile
        or not window() or owner.nextAttemptId ~= attemptId or not pilotPointers(pilot) then
        scope.hold = scope.hold or "PILOT_WRITER_CHANGED"
        return false
    end
    return true, attemptId, window
end

function SoilSpotIncidentJournal.prepareIndexedPilot(mission, vehicle, source, index, fillType)
    local scope = checkpointScopes[mission]
    local nativeSave = SoilNativeSave
    local owner = type(nativeSave) == "table" and nativeSave.current
    local startLease = type(owner) == "table" and owner.pinSpotJournalWriter
    local pinWindow = type(owner) == "table" and owner.pinIdleSpotJournalWindow
    if g_server == nil or type(startLease) ~= "function" or type(pinWindow) ~= "function"
        or scope == nil or scope.pilot ~= nil
        or scope.preparingPilot ~= nil or scope.reserving or owner.mission ~= mission or owner.closed
        or owner.attempt ~= nil
        or type(vehicle) ~= "table" or type(source) ~= "table"
        or type(index) ~= "number" or not positiveInteger(tostring(index))
        or type(fillType) ~= "number" or not positiveInteger(tostring(fillType)) then
        return nil, "PILOT_WRITER_UNAVAILABLE"
    end
    local key, directory = scope.branchKey, scope.branchDirectory
    if uncertainPilotWriters[key] then return nil, uncertainPilotWriters[key] end
    if pilotWriters[key] ~= nil or writing[key] then return nil, "WRITER_BUSY" end
    local attemptId = owner.nextAttemptId
    -- Claim the in-process writer before any profile, career or lease callback
    -- can enter again. An idle owner can still have completed a save during
    -- one of those callbacks, so keep the native attempt counter pinned.
    local claim = {}
    scope.preparingPilot, writing[key] = claim, true
    local pilot, acquiring, granted, window, releaseGrant
    local controller = g_savegameController
    local function stillPreparing()
        return liveScope(mission, scope, claim) and window() and scope.pilot == nil and not scope.reserving
            and pilotWriters[key] == nil and SoilNativeSave == nativeSave
            and nativeSave.current == owner and owner.mission == mission and not owner.closed
            and owner.attempt == nil and owner.nextAttemptId == attemptId and owner.pinSpotJournalWriter == startLease
            and owner.pinIdleSpotJournalWindow == pinWindow and g_savegameController == controller
    end
    local ok, prepared, reason = pcall(function()
        window = pinWindow(owner)
        if type(window) ~= "function" then return nil, "PILOT_WRITER_UNAVAILABLE" end
        if not stillPreparing() then return nil, "PILOT_WRITER_CHANGED" end
        acquiring = true
        local lease, release = startLease(owner, scope.careerDirectory, directory)
        if lease == nil and release == nil then return nil, "PILOT_WRITER_UNAVAILABLE" end
        granted = true
        if type(lease) ~= "function" or type(release) ~= "function" then return nil, "PILOT_WRITER_UNAVAILABLE" end
        releaseGrant = release
        if not window() then return nil, "PILOT_WRITER_CHANGED" end
        local inventory, why = compareCareer(mission, scope.missionInfo, scope.lineage, scope.branch,
            scope.genesisAuthority, scope.profile)
        if inventory == nil then return nil, why end
        if not sameCheckpoint(scope.verifiedCheckpoint, inventory) then return nil, "CHECKPOINT_ORIGIN_CHANGED" end
        for id = 1, inventory.maxId do
            if inventory.rows[id].settled == nil then return nil, "PRIOR_INCIDENT_UNRESOLVED" end
        end
        if not stillPreparing() then return nil, "PILOT_WRITER_CHANGED" end
        local tip = inventory.rows[inventory.maxId]
        pilot = { mission = mission, scope = scope, nativeSave = nativeSave,
            owner = owner, startLease = startLease, lease = lease, release = release, pinWindow = pinWindow,
            controller = controller, directory = directory,
            latest = tip ~= nil and copyRecord(tip.settled) or nil,
            nextId = inventory.nextId, phases = {}, vehicle = vehicle, source = source,
            index = index, fillType = fillType }
        scope.pilot, pilotWriters[key] = pilot, pilot
        if not pilotCurrent(pilot) or not window() or owner.nextAttemptId ~= attemptId then
            return nil, "PILOT_WRITER_CHANGED"
        end
        return true
    end)
    if ok and prepared then
        scope.preparingPilot, writing[key] = nil, nil
        return true
    end
    if pilot ~= nil then scope.pilot, pilotWriters[key] = nil, nil end
    local releaseConfirmed = false
    if releaseGrant ~= nil then
        -- No operation was admitted. The exact grant can be handed back
        -- under the existing branch lock, while this scope stays held.
        scope.hold = scope.hold or reason or "PILOT_WRITER_CHANGED"
        local called, released = pcall(releaseGrant)
        releaseConfirmed = called and released == true
    end
    if not releaseConfirmed and (granted or (not ok and acquiring)) then
        scope.hold = "PILOT_ACQUISITION_UNCERTAIN"
        uncertainPilotWriters[key] = scope.hold
    end
    scope.preparingPilot, writing[key] = nil, nil
    return nil, scope.hold or reason or "PILOT_WRITER_UNAVAILABLE"
end

-- Retiring never clears durable evidence or reopens the legacy path. The
-- next mission must use the normal committed-checkpoint cold validation.
function SoilSpotIncidentJournal.pinIndexedPilot(mission, vehicle, source, index, fillType)
    local scope = checkpointScopes[mission]
    local pilot = scope and scope.pilot
    if pilot == nil or pilot.completed or pilot.vehicle ~= vehicle or pilot.source ~= source
        or pilot.index ~= index or pilot.fillType ~= fillType then return nil end
    local verified, attemptId, window
    local function direct()
        return verified == true and window() and pilot.owner.nextAttemptId == attemptId
            and not pilot.completed and pilot.vehicle == vehicle and pilot.source == source
            and pilot.index == index and pilot.fillType == fillType and pilotPointers(pilot)
    end
    local function verify()
        verified = false
        verified, attemptId, window = pilotCurrent(pilot)
        return direct()
    end
    return verify, direct
end

function SoilSpotIncidentJournal.retireIndexedPilot(mission)
    local scope = checkpointScopes[mission]
    local pilot = scope and scope.pilot
    if scope ~= nil and scope.preparingPilot ~= nil then return nil, "PILOT_WRITER_BUSY" end
    if pilot == nil then
        -- A failed grant can quarantine the branch without publishing a pilot.
        local uncertain = scope and uncertainPilotWriters[scope.branchKey]
        if uncertain ~= nil then return nil, uncertain end
        return true
    end
    if pilot.released == true then return true end
    if pilot.released == false then return nil, "PILOT_RELEASE_UNCERTAIN" end
    local key, owner = scope.branchKey, pilot.owner
    if g_currentMission ~= mission or g_server ~= scope.server or scope.staged ~= nil
        or pilot.reading or scope.reserving or writing[key] or pilotWriters[key] ~= pilot
        or SoilNativeSave == pilot.nativeSave and pilot.nativeSave.current == owner and owner.attempt ~= nil then
        return nil, "PILOT_WRITER_BUSY"
    end
    -- Keep permits and writers out during the idle check. A busy save can
    -- decline that check without spending the single release attempt.
    local claim, counter = {}, owner.nextAttemptId
    writing[key], pilot.retiring = claim, true
    local function sameReleaseScope()
        return g_currentMission == mission and g_server == scope.server
            and checkpointScopes[mission] == scope and scope.pilot == pilot and scope.staged == nil
            and not scope.reserving and writing[key] == claim and pilotWriters[key] == pilot
            and mission.missionInfo == scope.missionInfo
            and checkpointFile(scope.missionInfo.savegameDirectory) == scope.careerPath
            and getUserProfileAppPath == scope.profileGetter
            and SoilNativeSave == pilot.nativeSave and pilot.nativeSave.current == owner and not owner.closed
            and owner.mission == mission and owner.mode == "OWN" and owner.attempt == nil
            and owner.nextAttemptId == counter and rawget(mission, "stockGuard") == nil
            and owner.pinSpotJournalWriter == pilot.startLease and owner.pinIdleSpotJournalWindow == pilot.pinWindow
            and g_savegameController == pilot.controller
    end
    local ok, released, reason = pcall(function()
        if not sameReleaseScope() then return false end
        local window, why = pilot.pinWindow(owner)
        if window == nil and why == "NATIVE_SAVE_BUSY" and sameReleaseScope() then
            return nil, "PILOT_WRITER_BUSY"
        end
        if type(window) ~= "function" or scopeProfile(mission, scope) ~= scope.profile
            or not window() or not sameReleaseScope() then return false end
        scope.hold = scope.hold or "PILOT_RETIRED"
        return pilot.release() == true and sameReleaseScope()
            and scopeProfile(mission, scope) == scope.profile and window() and sameReleaseScope()
    end)
    pilot.retiring = nil
    if ok and reason == "PILOT_WRITER_BUSY" then
        writing[key] = nil
        return nil, reason
    end
    pilot.released = ok and released == true
    if not pilot.released then
        scope.hold = "PILOT_RELEASE_UNCERTAIN"
        uncertainPilotWriters[key] = scope.hold
    end
    writing[key], pilotWriters[key] = nil, nil
    if pilot.released then return true end
    return nil, scope.hold
end

local function readPilotRecord(pilot, id, phase, expected)
    local path = pilot.directory .. "/" .. id .. "-" .. phase .. ".xml"
    local ok, exists = pcall(fileExists, path)
    if not ok then return false end
    if expected == nil then return exists == false end
    return exists == true and sameRecord(loadRecord(path), expected)
end

-- Outside cold verification and the career checkpoint, only the previous
-- terminal frontier and the single pilot operation's phase names are read.
local function scopedInventory(mission, scope)
    local pilot = scope.pilot
    if pilot == nil then
        if scope.genesis ~= nil then return nil, "PILOT_WRITER_UNAVAILABLE" end
        return SoilSpotIncidentJournal.scan(mission, scope.lineage, scope.branch)
    end
    if pilot.reading then return nil, "PILOT_FRONTIER_BUSY" end
    pilot.reading = true
    local called, valid, problem = pcall(function()
        if not pilotCurrent(pilot) then return false, "PILOT_WRITER_CHANGED" end
        if pilot.latest ~= nil
            and not readPilotRecord(pilot, pilot.latest.incidentId, "settled", pilot.latest) then
            return false, "PILOT_FRONTIER_CHANGED"
        end
        for _, phase in ipairs(pilotPhases) do
            if not readPilotRecord(pilot, pilot.nextId, phase, pilot.phases[phase]) then
                return false, "PILOT_FRONTIER_CHANGED"
            end
        end
        if not pilotCurrent(pilot) then return false, "PILOT_WRITER_CHANGED" end
        return true
    end)
    pilot.reading = nil
    if not called or valid ~= true then
        scope.hold = scope.hold or problem or "PILOT_FRONTIER_CHANGED"
        return nil, scope.hold
    end
    local number = parseIncidentId(pilot.nextId)
    return { rows = { [number] = pilot.phases }, nextId = pilot.nextId,
        pilot = pilot, unresolved = pilot.phases.intent ~= nil and not pilot.completed }
end

pilotRecordWritten = function(pilot, record)
    pilot.phases[record.phase] = copyRecord(record)
    if record.phase == "settled" then pilot.completed = true end
end

local function priorUnresolved(inventory)
    if inventory.pilot ~= nil then return inventory.unresolved end
    for number = 1, inventory.maxId do
        if inventory.rows[number].settled == nil then return true end
    end
    return false
end

function SoilSpotIncidentJournal.ownsCareerDestination(mission, missionInfo, directory)
    local scope = checkpointScopes[mission]
    local plan = enrollments[mission]
    if scope == nil and plan ~= nil then
        return SoilSpotIncidentJournal.hasGenesisEnrollment(mission) and genesisCurrent(plan)
            and missionInfo == plan.career and checkpointFile(directory) == plan.path and genesisAbsent(plan.path)
    end
    return scope ~= nil and authorized(mission) and mission.missionInfo == missionInfo
        and scope.missionInfo == missionInfo and g_server == scope.server
        and scope.hold == nil and scope.staged == nil and scope.preparingPilot == nil
        and checkpointScopes[mission] == scope
        and checkpointFile(directory) == scope.careerPath
end

-- Use the scalar writer's stage lease to capture a bound branch or a
-- positively reserved empty one. The later journal stage verifies it again.
function SoilSpotIncidentJournal.captureStandaloneCheckpoint(mission, missionInfo, soil, directory, attemptId, authorizedStage)
    local scope = checkpointScopes[mission]
    if scope == nil then
        local plan, original = enrollments[mission], checkpointFile(directory)
        if original == nil or not authorizedStage() then return nil, "SAVE_AUTHORITY_CHANGED" end
        if plan == nil then
            local probe, server = fileExists, g_server
            local function current()
                return g_currentMission == mission and g_server == server and mission.missionInfo == missionInfo
                    and checkpointScopes[mission] == nil and enrollments[mission] == nil and fileExists == probe
            end
            local function absent()
                if not current() then return false end
                local read, present = pcall(probe, original)
                return read and present == false and current()
            end
            if not absent() then return nil, "CHECKPOINT_ORIGIN_UNVERIFIED" end
            return true, nil, absent
        end
        local attempt = tostring(attemptId)
        if plan.career ~= missionInfo or plan.soil ~= soil or plan.path ~= original
            or not positiveInteger(attempt) or not plan.ready or plan.finished or plan.stageContext ~= nil
            or not genesisCurrent(plan) or profileDirectory() ~= plan.profile
            or not verifyEnrollment(plan, "reserved") or not genesisBranchEmpty(plan)
            or not genesisAbsent(original) or not authorizedStage() or not genesisCurrent(plan) then
            return nil, plan.hold or "GENESIS_STAGE_UNVERIFIED"
        end
        return true, { lineage = plan.lineage, branch = plan.branch, maxId = 0, rows = {},
            genesis = { id = plan.id, attempt = attempt } }
    end
    local verified = scope.verifiedCheckpoint
    local function sameScope()
        return g_currentMission == mission and g_server == scope.server
            and checkpointScopes[mission] == scope and scope.missionInfo == missionInfo
            and mission.missionInfo == missionInfo and checkpointFile(directory) == scope.careerPath
            and scope.hold == nil and scope.staged == nil and scope.preparingPilot == nil
            and not uncertainPilotWriters[scope.branchKey] and scope.verifiedCheckpoint == verified
            and getUserProfileAppPath == scope.profileGetter
            and scopeGenesisCurrent(mission, scope)
    end
    if not authorizedStage() or not sameScope() then return nil, "SAVE_AUTHORITY_CHANGED" end
    local original = readCheckpoint(scope.careerPath)
    if not sameCheckpoint(verified, original) then return nil, "CHECKPOINT_ORIGIN_CHANGED" end
    local profile, why = scopeProfile(mission, scope)
    if profile == nil then return nil, why or "JOURNAL_PROFILE_CHANGED" end
    local inventory, reason = scanProfile(profile, scope.lineage, scope.branch)
    if inventory == nil then return nil, reason end
    if not retainsCheckpointHistory(verified, inventory) then return nil, "CHECKPOINT_ORIGIN_CHANGED" end
    local snapshot = copyInventory(inventory)
    snapshot.lineage, snapshot.branch, snapshot.genesis = original.lineage, original.branch, original.genesis
    if not authorizedStage() or not sameScope() then return nil, "SAVE_AUTHORITY_CHANGED" end
    return true, snapshot
end

function SoilSpotIncidentJournal.onCareerSave(mission, missionInfo, soil, context, embedded)
    local scope = checkpointScopes[mission]
    if scope == nil then
        local plan = enrollments[mission]
        if plan ~= nil and SoilSpotIncidentJournal.hasGenesisEnrollment(mission) then
            return stageGenesis(plan, missionInfo, soil, context, embedded)
        end
        if embedded ~= nil then return nil, "CHECKPOINT_STANDALONE_CHANGED" end
        return true, "DORMANT"
    end
    if scope.hold ~= nil then return nil, scope.hold end
    if scope.preparingPilot ~= nil then return nil, "PILOT_WRITER_BUSY" end
    local save = SoilFineGridSave
    local ownsStage = type(save) == "table" and save.ownsCheckpointStage
    local function currentDestination(path)
        return g_currentMission == mission and g_server == scope.server
            and mission.missionInfo == missionInfo and scope.missionInfo == missionInfo
            and checkpointScopes[mission] == scope and scope.hold == nil and scope.staged == nil
            and scope.preparingPilot == nil and SoilFineGridSave == save and save.ownsCheckpointStage == ownsStage
            and checkpointFile(missionInfo.savegameDirectory) == path and path ~= scope.careerPath
            and scopeGenesisCurrent(mission, scope)
    end
    local function ownsWrite()
        local path = checkpointPath(mission, missionInfo)
        return path ~= nil and type(context) == "table" and type(ownsStage) == "function"
            and currentDestination(path) and ownsStage(mission, soil, missionInfo, context, scope.careerDirectory)
            and currentDestination(path)
    end
    if scope.staged ~= nil or not ownsWrite() then
        scope.hold = "SAVE_AUTHORITY_CHANGED"
        return nil, scope.hold
    end
    local function validateDestination(path, frozen)
        local original = readCheckpoint(scope.careerPath)
        if not sameCheckpoint(scope.verifiedCheckpoint, original)
            or not retainsCheckpointHistory(scope.verifiedCheckpoint, frozen) then return false, "CHECKPOINT_ORIGIN_CHANGED" end
        if embedded ~= nil and not sameCheckpoint(embedded, frozen) then return false, "CHECKPOINT_STANDALONE_CHANGED" end
        if not ownsWrite() or not currentDestination(path) then return false, "SAVE_AUTHORITY_CHANGED" end
        if not genesisAbsent(path) then return false, "CHECKPOINT_STAGE_NOT_EMPTY" end
        if not currentDestination(path) then return false, "SAVE_AUTHORITY_CHANGED" end
        return true
    end
    local path, reason, snapshot = writeCheckpoint(mission, missionInfo,
        scope.lineage, scope.branch, scope.genesis, false, validateDestination)
    if path == nil or not ownsWrite() or checkpointPath(mission, missionInfo) ~= path then
        scope.hold = scope.hold or reason or "SAVE_AUTHORITY_CHANGED"
        return nil, scope.hold
    end
    scope.staged = { context = context, snapshot = snapshot }
    return path
end

function SoilSpotIncidentJournal.finishCareerSave(mission, context, destination, verifiedCareer, stillVerified)
    local scope = checkpointScopes[mission]
    if scope == nil then
        local plan = enrollments[mission]
        if plan ~= nil and plan.staged ~= nil then return finishGenesis(plan, context, destination, verifiedCareer, stillVerified) end
        if plan ~= nil and context ~= nil and plan.stageContext == context and not plan.finished then
            plan.hold = plan.hold or "GENESIS_STAGE_UNVERIFIED"
            return nil, plan.hold
        end
        return true
    end
    local staged = scope.staged
    if staged == nil or staged.context ~= context then return nil, "CHECKPOINT_ATTEMPT_UNAVAILABLE" end
    -- The scalar verifier is extensible and can change the career while it
    -- returns true. Preserve the exact directory in force for this callback;
    -- OWN may legitimately still be in the engine's staging directory here.
    local careerDirectory = rawget(scope.missionInfo, "savegameDirectory")
    local careerSlot = rawget(scope.missionInfo, "savegameIndex")
    local previousCheckpoint = scope.verifiedCheckpoint
    local nativeSave = SoilNativeSave
    local nativeOwner = type(nativeSave) == "table" and rawget(nativeSave, "current") or nil
    local nativeAttempt = type(nativeOwner) == "table" and rawget(nativeOwner, "attempt") or nil
    local nativeAttemptId = type(nativeOwner) == "table" and rawget(nativeOwner, "nextAttemptId") or nil
    local nativeMission = type(nativeOwner) == "table" and rawget(nativeOwner, "mission") or nil
    local nativeMode = type(nativeOwner) == "table" and rawget(nativeOwner, "mode") or nil
    local nativeClosed
    if type(nativeOwner) == "table" then nativeClosed = rawget(nativeOwner, "closed") end
    local promoted
    if verifiedCareer and checkpointFile(destination) == scope.careerPath then
        promoted = readCheckpoint(scope.careerPath)
    end
    local expected = staged.snapshot
    local function finalScalarCurrent()
        if stillVerified == nil then return true end
        local ok, current = pcall(stillVerified)
        return ok and current == true
    end
    local function finalCheckpointCurrent()
        local reopened = readCheckpoint(scope.careerPath)
        if not sameCheckpoint(expected, reopened) then return false end
        promoted = reopened
        return true
    end
    if scope.hold ~= nil or not authorized(mission) or mission.missionInfo ~= scope.missionInfo
        or g_server ~= scope.server or checkpointScopes[mission] ~= scope or scope.staged ~= staged
        or promoted == nil or expected == nil or promoted.lineage ~= expected.lineage
        or promoted.branch ~= expected.branch or promoted.maxId ~= expected.maxId
        or not sameGenesis(promoted.genesis, expected.genesis) or not sameInventoryPrefix(promoted, expected)
        or not finalScalarCurrent() or not finalCheckpointCurrent()
        or g_currentMission ~= mission or g_server ~= scope.server or checkpointScopes[mission] ~= scope
        or rawget(mission, "missionInfo") ~= scope.missionInfo or scope.staged ~= staged or scope.hold ~= nil
        or rawget(scope.missionInfo, "savegameDirectory") ~= careerDirectory
        or rawget(scope.missionInfo, "savegameIndex") ~= careerSlot
        or scope.verifiedCheckpoint ~= previousCheckpoint or getUserProfileAppPath ~= scope.profileGetter
        or SoilNativeSave ~= nativeSave
        or type(nativeSave) == "table" and rawget(nativeSave, "current") ~= nativeOwner
        or type(nativeOwner) == "table" and (rawget(nativeOwner, "attempt") ~= nativeAttempt
            or rawget(nativeOwner, "nextAttemptId") ~= nativeAttemptId
            or rawget(nativeOwner, "mission") ~= nativeMission or rawget(nativeOwner, "mode") ~= nativeMode
            or rawget(nativeOwner, "closed") ~= nativeClosed) then
        scope.hold = scope.hold or "CHECKPOINT_PROMOTION_UNVERIFIED"
    end
    if scope.staged == staged then scope.staged = nil end
    if scope.hold ~= nil then return nil, scope.hold end
    scope.verifiedCheckpoint = promoted
    local verify, current = promotedWitness(scope, scope.careerPath, expected, function()
        return g_currentMission == mission and g_server == scope.server and checkpointScopes[mission] == scope
            and rawget(mission, "missionInfo") == scope.missionInfo and scope.hold == nil and scope.staged == nil
            and rawequal(scope.verifiedCheckpoint, promoted) and scopeGenesisCurrent(mission, scope)
    end, "CHECKPOINT_PROMOTION_UNVERIFIED")
    return true, nil, verify, current
end

function SoilSpotIncidentJournal.checkpointHold(mission)
    local plan = enrollments[mission]
    if plan ~= nil and plan.hold ~= nil then return plan.hold end
    local scope = checkpointScopes[mission]
    if scope ~= nil and not liveScope(mission, scope) then
        return scope.hold or "SAVE_AUTHORITY_CHANGED"
    end
end

function SoilSpotIncidentJournal.requiresReservation(mission)
    return authorized(mission) and checkpointScopes[mission] ~= nil
end

function SoilSpotIncidentJournal.canBegin(mission)
    if not authorized(mission) then return nil, "NOT_SERVER" end
    local scope = checkpointScopes[mission]
    if not liveScope(mission, scope) then return nil, "SCOPE_UNAVAILABLE" end
    local inventory, why = scopedInventory(mission, scope)
    if inventory == nil then return nil, why end
    if inventory.pilot ~= nil and inventory.pilot.completed then return nil, "PILOT_COMPLETE" end
    if priorUnresolved(inventory) then return nil, "PRIOR_INCIDENT_UNRESOLVED" end
    if not liveScope(mission, scope) then return nil, "SAVE_AUTHORITY_CHANGED" end
    return true
end

-- Allocate the next ID in the bound career branch and retain the exact
-- pre-end registered source identity. A second reservation for the same
-- vehicle/sequence or any older unresolved incident refuses.
local function reserveNativeEnd(scope, mission, vehicle, source, sourceIndex, fillType, sequence, sampledBefore)
    if not authorized(mission) then return nil, "NOT_SERVER" end
    if not liveScope(mission, scope) then return nil, "SCOPE_UNAVAILABLE" end
    local inventory, why = scopedInventory(mission, scope)
    if inventory == nil then return nil, why end
    if inventory.pilot ~= nil and inventory.pilot.completed then return nil, "PILOT_COMPLETE" end
    if priorUnresolved(inventory) then return nil, "PRIOR_INCIDENT_UNRESOLVED" end
    local pilot = inventory.pilot
    if pilot ~= nil and (pilot.vehicle ~= vehicle or pilot.source ~= source
        or pilot.index ~= sourceIndex or pilot.fillType ~= fillType) then return nil, "PILOT_SOURCE_CHANGED" end
    local byVehicle = reservedCycles[mission]
    if byVehicle == nil then
        byVehicle = setmetatable({}, { __mode = "k" })
        reservedCycles[mission] = byVehicle
    end
    local active = byVehicle[vehicle]
    if active ~= nil and active[sequence] then
        return nil, "CYCLE_ALREADY_RESERVED"
    end
    local intent, reason = SoilSpotIncidentJournal.makeIntent(mission,
        vehicle, source, sourceIndex, fillType, scope.lineage,
        scope.branch, inventory.nextId, sequence)
    if intent == nil then return nil, reason end
    if type(sampledBefore) ~= "number"
        or tonumber(intent.before) ~= sampledBefore then
        return nil, "SOURCE_SAMPLE_CHANGED"
    end
    if not liveScope(mission, scope) then return nil, "SAVE_AUTHORITY_CHANGED" end
    local path, writeWhy = writeRecord(mission, intent, true, false)
    if path == nil then
        scope.hold = writeWhy or "INTENT_WRITE_FAILED"
        return nil, scope.hold
    end
    if not liveScope(mission, scope) then
        scope.hold = scope.hold or "SAVE_AUTHORITY_CHANGED"
        return nil, scope.hold
    end
    local token = {}
    reservations[token] = { mission = mission, vehicle = vehicle,
        source = source, scope = scope, index = sourceIndex, fillType = fillType,
        sequence = sequence, intent = intent, path = path }
    if active == nil then active = {}; byVehicle[vehicle] = active end
    active[sequence] = true
    return token
end

function SoilSpotIncidentJournal.reserveNativeEnd(mission, vehicle, source,
        sourceIndex, fillType, sequence, sampledBefore)
    local scope = checkpointScopes[mission]
    if scope == nil then
        return nil, authorized(mission) and "SCOPE_UNAVAILABLE" or "NOT_SERVER"
    end
    -- A source getter or disk callback must not reserve a sibling before
    -- the first caller has anchored its intent and private token.
    if scope.reserving then return nil, "RESERVATION_BUSY" end
    scope.reserving = true
    local ok, token, why = pcall(reserveNativeEnd, scope, mission, vehicle, source,
        sourceIndex, fillType, sequence, sampledBefore)
    scope.reserving = nil
    if not ok then
        scope.hold = scope.hold or "RESERVATION_EXCEPTION"
        return nil, scope.hold
    end
    return token, why
end

function SoilSpotIncidentJournal.recordNativeOutcome(token, meter)
    local held = reservations[token]
    if held == nil or held.outcome ~= nil
        or not authorized(held.mission) then return nil, "INVALID_RESERVATION" end
    local scope = checkpointScopes[held.mission]
    if scope == nil or scope ~= held.scope
        or scope.hold ~= nil then return nil, "SCOPE_UNAVAILABLE" end
    local outcome = copyRecord(held.intent)
    local before = tonumber(outcome.before)
    local ok, after = pcall(function()
        local system = held.mission.vehicleSystem
        if system:getVehicleByUniqueId(outcome.sprayerUid) ~= held.vehicle
            or system:getVehicleByUniqueId(outcome.sourceUid) ~= held.source
            or held.vehicle:getOwnerFarmId() ~= tonumber(outcome.sprayerFarm)
            or held.source:getOwnerFarmId() ~= tonumber(outcome.sourceFarm) then
            return nil
        end
        local level = held.source:getFillUnitFillLevel(held.index)
        local currentType = held.source:getFillUnitFillType(held.index)
        if currentType ~= held.fillType then
            if level ~= 0 or type(FillType) ~= "table"
                or currentType ~= FillType.UNKNOWN
                or type(held.source.getFillUnitLastValidFillType) ~= "function"
                or held.source:getFillUnitLastValidFillType(held.index)
                    ~= held.fillType then return nil end
        end
        return level
    end)
    if not ok then after = nil end
    if type(after) ~= "number" or type(meter) ~= "table" or meter.source ~= held.source
        or meter.index ~= held.index or meter.fillType ~= held.fillType
        or meter.before ~= before or meter.after ~= after
        or meter.delta ~= before - after then
        after = nil
    end
    if type(after) == "number" and after == after
        and after >= 0 and after <= before and after < math.huge then
        outcome.phase = "observed"
        outcome.after = string.format("%.17g", after)
        outcome.observed = string.format("%.17g", before - after)
    else
        outcome.phase = "unknown"
    end
    -- A career path change after debit still owes the original profile an
    -- outcome. This cannot authorize settlement in the changed career.
    local path, why = writeRecord(held.mission, outcome, true, false, true)
    if path == nil then
        scope.hold = why or "OUTCOME_WRITE_FAILED"
        return nil, scope.hold
    end
    held.outcome = outcome
    held.nativeEndDt = type(meter) == "table"
        and type(meter.endDt) == "number"
        and meter.endDt == meter.endDt
        and meter.endDt >= 0 and meter.endDt < math.huge
        and meter.endDt or nil
    if not liveScope(held.mission, scope) then
        scope.hold = scope.hold or "SAVE_AUTHORITY_CHANGED"
        return nil, scope.hold
    end
    return path, outcome.phase
end

function SoilSpotIncidentJournal.consumeReservation(token, expected)
    local held = reservations[token]
    local scope = held and checkpointScopes[held.mission]
    if held == nil or type(expected) ~= "table"
        or held.outcome == nil or held.outcome.phase ~= "observed"
        or held.mission ~= g_currentMission
        or scope ~= held.scope or not liveScope(held.mission, scope)
        or scope.lineage ~= held.intent.lineage
        or scope.branch ~= held.intent.branch
        or held.vehicle ~= expected.vehicle
        or held.source ~= expected.source
        or held.index ~= expected.index
        or held.fillType ~= expected.fillType
        or held.sequence ~= expected.sequence
        or tonumber(held.intent.before) ~= expected.before
        or tonumber(held.outcome.after) ~= expected.after
        or tonumber(held.outcome.observed) ~= expected.delta then
        return nil
    end
    reservations[token] = nil
    return { lineage = held.intent.lineage,
        branch = held.intent.branch,
        incidentId = held.intent.incidentId,
        before = expected.before, after = expected.after,
        delta = expected.delta }
end

function SoilSpotIncidentJournal.bindProofConsumer(fn)
    if type(fn) ~= "function" or type(SoilApplicationReceipt) ~= "table"
        or fn ~= SoilApplicationReceipt.consumeDurableProof then return false end
    if proofConsumer ~= nil then return proofConsumer == fn end
    proofConsumer = fn
    return true
end

function SoilSpotIncidentJournal.bindFallbackAuthorization(verify, consume,
        verifyAfterDrain)
    if type(verify) ~= "function" or type(consume) ~= "function"
        or type(verifyAfterDrain) ~= "function"
        or type(SoilApplicationReceipt) ~= "table"
        or verify ~= SoilApplicationReceipt.verifyFallbackAuthorization
        or consume ~= SoilApplicationReceipt.consumeFallbackAuthorization
        or verifyAfterDrain ~= SoilApplicationReceipt.verifyFallbackAfterDrain then
        return false
    end
    if reservations._fallbackVerifier ~= nil then
        return reservations._fallbackVerifier == verify
            and reservations._fallbackConsumer == consume
            and reservations._fallbackPostVerifier == verifyAfterDrain
    end
    reservations._fallbackVerifier = verify
    reservations._fallbackConsumer = consume
    reservations._fallbackPostVerifier = verifyAfterDrain
    return true
end

-- A native zero-end row is not a fallback drain intent. Make the second
-- intent only from the actual reserved native incident and the receipt's
-- private, revalidated one-use claim. Hold the branch writer across scan,
-- authority check and immutable readback, so a competing transition cannot
-- insert a conflicting terminal phase between them.
function SoilSpotIncidentJournal.beginFallbackIntent(
        reservationToken, claimToken)
    local held = reservations[reservationToken]
    local scope = held and checkpointScopes[held.mission]
    if held == nil or held.outcome == nil
        or held.outcome.phase ~= "observed"
        or held.outcome.after ~= held.outcome.before
        or tonumber(held.outcome.observed) ~= 0
        or held.fallbackToken ~= nil
        or scope ~= held.scope or not liveScope(held.mission, scope)
        or scope.lineage ~= held.intent.lineage
        or scope.branch ~= held.intent.branch
        or type(reservations._fallbackVerifier) ~= "function" then
        return nil, "FALLBACK_INTENT_UNAVAILABLE"
    end
    local profile, profileWhy = scopeProfile(held.mission, scope)
    if profile == nil then return nil, profileWhy or "STORAGE_UNAVAILABLE" end
    local root, lineageDir, branchDir = incidentDirectory(profile, held.intent.lineage, held.intent.branch)
    local key = scope.branchKey
    if writing[key] then return nil, "WRITER_BUSY" end
    writing[key] = true
    local drainToken, failure
    local ok = pcall(function()
        local inventory, why = scopedInventory(held.mission, scope)
        if inventory == nil then failure = why; return end
        local number = parseIncidentId(held.intent.incidentId)
        local phases = number and inventory.rows[number]
        if phases == nil or not sameRecord(phases.intent, held.intent)
            or not sameRecord(phases.observed, held.outcome)
            or phases.fallbackIntent ~= nil
            or phases.fallbackObserved ~= nil
            or phases.fallbackUnknown ~= nil
            or phases.settled ~= nil then
            failure = "FALLBACK_PHASE_CONFLICT"
            return
        end
        local expected = { reservation = reservationToken,
            vehicle = held.vehicle, source = held.source,
            index = held.index, fillType = held.fillType,
            before = tonumber(held.intent.before),
            sequence = held.sequence }
        local verified, permitted, _, nativeUnit = pcall(
            reservations._fallbackVerifier, claimToken, expected)
        if not verified or permitted ~= true or (nativeUnit ~= nil and type(nativeUnit) ~= "table")
            or not liveScope(held.mission, scope) then
            failure = "FALLBACK_AUTHORITY_CHANGED"
            return
        end
        local row = copyRecord(held.intent)
        row.phase = "fallbackIntent"
        local path = branchDir .. "/" .. row.incidentId
            .. "-fallbackIntent.xml"
        local written, why = writeUnlocked(profile, root, lineageDir,
            branchDir, path, row, true, scope.pilot)
        if written == nil then
            failure = why or "WRITE_UNVERIFIED"
            scope.hold = failure
            return
        end
        if scope.pilot ~= nil then pilotRecordWritten(scope.pilot, row) end
        drainToken = {}
        reservations[drainToken] = { kind = "fallbackDrain",
            native = held, reservation = reservationToken,
            claim = claimToken, expected = expected, intent = row, nativeUnit = nativeUnit,
            mission = held.mission, path = written }
        held.fallbackToken = drainToken
    end)
    writing[key] = nil
    if not ok then
        scope.hold = "FALLBACK_INTENT_EXCEPTION"
        return nil, scope.hold
    end
    return drainToken, failure
end

-- Exactly one local/connected FillUnit mutation from a read-back second
-- intent. Consume the private claim before calling native code: a throw may
-- have spent product. A failed meter or write records UNKNOWN (or leaves the
-- intent unresolved), never a retriable debit or Soil credit.
function SoilSpotIncidentJournal.performFallbackDrain(drainToken)
    local row = reservations[drainToken]
    local held = row and row.native
    local scope = row and checkpointScopes[row.mission]
    if row == nil or row.kind ~= "fallbackDrain" or row.attempted
        or held == nil or held.fallbackToken ~= drainToken
        or scope ~= held.scope or not liveScope(row.mission, scope)
        or type(reservations._fallbackConsumer) ~= "function"
        or type(reservations._fallbackPostVerifier) ~= "function" then
        return nil, "FALLBACK_DRAIN_UNAVAILABLE"
    end
    local profile, profileWhy = scopeProfile(row.mission, scope)
    if profile == nil then return nil, profileWhy or "STORAGE_UNAVAILABLE" end
    local root, lineageDir, branchDir = incidentDirectory(profile,
        held.intent.lineage, held.intent.branch)
    local key = scope.branchKey
    if writing[key] then return nil, "WRITER_BUSY" end
    writing[key] = true
    row.attempted = true
    local result, failure
    local ok = pcall(function()
        local inventory, why = scopedInventory(row.mission, scope)
        local number = parseIncidentId(held.intent.incidentId)
        local phases = inventory and number and inventory.rows[number]
        if phases == nil or not sameRecord(phases.intent, held.intent)
            or not sameRecord(phases.observed, held.outcome)
            or not sameRecord(phases.fallbackIntent, row.intent)
            or phases.fallbackObserved ~= nil
            or phases.fallbackUnknown ~= nil or phases.settled ~= nil then
            failure = why or "FALLBACK_PHASE_CONFLICT"
            return
        end
        local source, index = held.source, held.index
        local system = row.mission.vehicleSystem
        local validSource, before = pcall(function()
            if type(system) ~= "table"
                or system:getVehicleByUniqueId(held.intent.sprayerUid)
                    ~= held.vehicle
                or system:getVehicleByUniqueId(held.intent.sourceUid)
                    ~= source
                or source:getOwnerFarmId()
                    ~= tonumber(held.intent.sourceFarm)
                or source:getFillUnitFillType(index) ~= held.fillType
                or source:getFillUnitFillLevel(index)
                    ~= tonumber(held.intent.before) then return nil end
            return source:getFillUnitFillLevel(index)
        end)
        local currentIntent = SoilSpotIncidentJournal.makeIntent(
            row.mission, held.vehicle, source, index, held.fillType,
            held.intent.lineage, held.intent.branch,
            held.intent.incidentId, held.sequence)
        if not validSource or type(before) ~= "number"
            or before ~= before or before <= 0
            or before == math.huge
            or not sameRecord(currentIntent, held.intent)
            or type(source.addFillUnitFillLevel) ~= "function"
            or type(ToolType) ~= "table"
            or ToolType.UNDEFINED == nil then
            failure = "FALLBACK_SOURCE_CHANGED"
            return
        end
        local sourceUnits = source.spec_fillUnit.fillUnits
        local sourceUnit = sourceUnits[index]
        local workParameters = held.vehicle.spec_sprayer
            and held.vehicle.spec_sprayer.workAreaParameters
        local direct
        if row.nativeUnit ~= nil or type(sourceUnit) == "table" and rawget(sourceUnit, "fillLevel") ~= nil then
            if row.nativeUnit ~= nil and row.nativeUnit ~= sourceUnit then
                failure = "FALLBACK_SOURCE_CHANGED"
                return
            end
            direct = reservations._pinDirectNativeSource(row.mission, scope, system, held,
                sourceUnits, sourceUnit, workParameters, before, false)
            if direct == nil then failure = "FALLBACK_SOURCE_CHANGED"; return end
        end
        local drain = source.addFillUnitFillLevel
        local called, permitted, command, nativeUnit = pcall(
            reservations._fallbackConsumer, row.claim, row.expected)
        if not called or permitted ~= true or nativeUnit ~= row.nativeUnit or not liveScope(row.mission, scope)
            or row.mission.vehicleSystem ~= system
            or type(command) ~= "table"
            or type(command.stillPaintable) ~= "function"
            or type(command.requested) ~= "number"
            or command.requested <= 0
            or command.requested ~= command.requested
            or command.requested == math.huge
            or command.farmId ~= tonumber(held.intent.sprayerFarm)
            or (command.sourceKind == "tank")
                ~= (source == held.vehicle) then
            failure = "FALLBACK_AUTHORITY_CHANGED"
            return
        end
        -- The last liveScope call invokes the mission. Re-check direct
        -- backing stock immediately after this callback and before spending.
        row.spent = true
        if not command.stillPaintable() then failure = "FALLBACK_AUTHORITY_CHANGED"; return end
        if direct ~= nil and not direct() then failure = "FALLBACK_SOURCE_CHANGED"; return end
        local drained, applied = pcall(drain,
            source, command.farmId, index, -command.requested,
            held.fillType, ToolType.UNDEFINED, nil)
        local readOk, after, currentType, lastType = pcall(function()
            local level = source:getFillUnitFillLevel(index)
            local fillType = source:getFillUnitFillType(index)
            local previous = type(source.getFillUnitLastValidFillType)
                == "function" and source:getFillUnitLastValidFillType(index)
                or nil
            return level, fillType, previous
        end)
        local outcome = copyRecord(held.intent)
        local loss = readOk and type(after) == "number"
            and before - after or nil
        local bindingOk, bindingCurrent = pcall(function()
            local wap = held.vehicle.spec_sprayer
                and held.vehicle.spec_sprayer.workAreaParameters
            local units = source.spec_fillUnit
                and source.spec_fillUnit.fillUnits
            return system:getVehicleByUniqueId(held.intent.sprayerUid)
                    == held.vehicle
                and system:getVehicleByUniqueId(held.intent.sourceUid)
                    == source
                and held.vehicle:getOwnerFarmId()
                    == tonumber(held.intent.sprayerFarm)
                and source:getOwnerFarmId()
                    == tonumber(held.intent.sourceFarm)
                and units == sourceUnits and units[index] == sourceUnit
                and wap == workParameters
                and type(wap) == "table" and wap.sprayVehicle == source
                and wap.sprayVehicleFillUnitIndex == index
                and wap.sprayFillType == held.fillType
        end)
        -- FillUnit computes the stored level first, applies its strict
        -- near-empty clamp, then returns newLevel - oldLevel. Derive the
        -- signed witness in that order: subtracting 0.01 from a large tank
        -- does not necessarily return the binary64 representation of -0.01.
        local remainder = before - command.requested
        local expectedAfter = math.max(0, remainder)
        if expectedAfter < 1e-5 then expectedAfter = 0 end
        local expectedApplied = expectedAfter - before
        local zeroClamp = readOk and after == 0
            and type(applied) == "number" and applied == -before
            and remainder > 0 and remainder < 1e-5
            and type(FillType) == "table"
            and currentType == FillType.UNKNOWN
            and lastType == held.fillType
        local fullNativeDebit = applied == expectedApplied
            and after == expectedAfter
        -- A short return while stock remains is an observation, never paint
        -- authority. Retain it durably and hold below. A larger-than-native
        -- debit is unknown even if its reported delta matches the tank.
        local shortReturn = readOk and type(after) == "number"
            and after == after and after > 0
            and type(applied) == "number"
            and applied > expectedApplied
        local exact = scope.hold == nil
            and drained and type(applied) == "number"
            and applied == applied and applied < 0
            and (fullNativeDebit or shortReturn)
            and type(loss) == "number" and loss == loss
            and loss > 0 and loss <= before
            and math.abs(loss + applied) <= 1e-9
            and bindingOk and bindingCurrent == true
            and (currentType == held.fillType
                or after == 0 and type(FillType) == "table"
                    and currentType == FillType.UNKNOWN
                    and lastType == held.fillType)
        if exact then
            outcome.phase = "fallbackObserved"
            outcome.after = string.format("%.17g", after)
            outcome.observed = string.format("%.17g", loss)
        else
            outcome.phase = "fallbackUnknown"
            if readOk and type(after) == "number"
                and after == after and after >= 0 and after <= before
                and type(loss) == "number" and loss >= 0 then
                outcome.after = string.format("%.17g", after)
                outcome.observed = string.format("%.17g", loss)
            end
        end
        local path = branchDir .. "/" .. outcome.incidentId
            .. "-" .. outcome.phase .. ".xml"
        local written, writeWhy = writeUnlocked(profile, root,
            lineageDir, branchDir, path, outcome, true, scope.pilot)
        row.outcome = outcome
        row.measuredLoss = loss
        if written == nil then
            scope.hold = writeWhy or "FALLBACK_OUTCOME_WRITE_FAILED"
            failure = scope.hold
            return
        end
        if scope.pilot ~= nil then pilotRecordWritten(scope.pilot, outcome) end
        if not exact then
            scope.hold = "FALLBACK_PHYSICAL_UNKNOWN"
            failure = scope.hold
            return
        end
        if shortReturn then
            scope.hold = "FALLBACK_SHORT_SUPPLY_UNDECIDED"
            failure = scope.hold
            return
        end
        -- Outcome IO may execute user callbacks or block while the vehicle,
        -- source and work areas change. Recheck the private cycle and the
        -- actual post-debit FillUnit immediately before yielding any result
        -- that a later painter might consume. The observed loss remains on
        -- disk if this fails; the result is never a permission to paint.
        local postOk, postCurrent = pcall(function()
            local units = source.spec_fillUnit
                and source.spec_fillUnit.fillUnits
            local wap = held.vehicle.spec_sprayer
                and held.vehicle.spec_sprayer.workAreaParameters
            local level = source:getFillUnitFillLevel(index)
            local fillType = source:getFillUnitFillType(index)
            local last = type(source.getFillUnitLastValidFillType)
                == "function" and source:getFillUnitLastValidFillType(index)
                or nil
            return liveScope(row.mission, scope)
                and scope.lineage == held.intent.lineage
                and scope.branch == held.intent.branch
                and row.mission.vehicleSystem == system
                and system:getVehicleByUniqueId(held.intent.sprayerUid)
                    == held.vehicle
                and system:getVehicleByUniqueId(held.intent.sourceUid)
                    == source
                and units == sourceUnits and units[index] == sourceUnit
                and wap == workParameters
                and type(wap) == "table" and wap.sprayVehicle == source
                and wap.sprayVehicleFillUnitIndex == index
                and wap.sprayFillType == held.fillType
                and held.vehicle:getOwnerFarmId()
                    == tonumber(held.intent.sprayerFarm)
                and source:getOwnerFarmId()
                    == tonumber(held.intent.sourceFarm)
                and level == after
                and (fillType == held.fillType
                    or level == 0 and type(FillType) == "table"
                        and fillType == FillType.UNKNOWN
                        and last == held.fillType)
        end)
        local cycleOk, cycleCurrent = pcall(
            reservations._fallbackPostVerifier, row.claim, row.expected)
        -- The verifier calls the resolver supplied to the receipt. Its
        -- callback can itself place the save scope on hold while returning
        -- the same epoch. Make the final direct check after that callback.
        if not postOk or postCurrent ~= true
            or not cycleOk or cycleCurrent ~= true
            or not liveScope(row.mission, scope)
            or scope.lineage ~= held.intent.lineage
            or scope.branch ~= held.intent.branch
            or row.mission.vehicleSystem ~= system then
            failure = scope.hold or "FALLBACK_POST_IO_AUTHORITY_CHANGED"
            if scope.hold == nil then scope.hold = failure end
            return
        end
        result = { observed = loss, source = source, index = index,
            fillType = held.fillType, before = before, after = after,
            commanded = command.requested,
            eligible = math.min(loss, command.requested),
            fullDose = fullNativeDebit and remainder >= 0
                and (zeroClamp or math.abs(loss - command.requested) <= 1e-9),
            clampResidual = zeroClamp and remainder or 0,
            incidentId = held.intent.incidentId }
        row.paintResult = { observed = result.observed,
            eligible = result.eligible, commanded = result.commanded,
            fullDose = result.fullDose,
            clampResidual = result.clampResidual,
            source = source, index = index, fillType = held.fillType,
            before = before, after = after,
            incidentId = held.intent.incidentId }
        row.paintScope, row.paintSystem = scope, system
        row.paintUnits, row.paintUnit = sourceUnits, sourceUnit
        row.paintParameters = workParameters
    end)
    writing[key] = nil
    -- A held transaction may still have an exact physical observation.
    -- This scalar is evidence for the refusal, never a paint receipt.
    local observed = row.outcome and row.outcome.phase == "fallbackObserved" and row.measuredLoss or nil
    if not ok then
        row.spent = true
        scope.hold = "FALLBACK_DRAIN_EXCEPTION"
        return nil, scope.hold, observed
    end
    return result, failure, observed
end

-- A one-use, privately retained physical observation for the future Soil
-- painter. The public drain return is diagnostic only. This boundary reads
-- back the durable observed phase and repeats live authority immediately at
-- consumption; it does not paint or settle Soil by itself.
reservations._checkedFallbackPaintReceipt = function(
        drainToken, claimToken, alreadyTaken, publicationPhase)
    local row = reservations[drainToken]
    local held = row and row.native
    local saved = row and row.paintResult
    local scope = row and checkpointScopes[row.mission]
    if row == nil or row.kind ~= "fallbackDrain" or not row.attempted
        or (row.paintTaken == true) ~= alreadyTaken
        or row.claim ~= claimToken
        or held == nil or saved == nil
        or scope == nil or scope ~= row.paintScope
        or not liveScope(row.mission, scope)
        or scope.lineage ~= held.intent.lineage
        or scope.branch ~= held.intent.branch
        or row.mission.vehicleSystem ~= row.paintSystem then
        return nil, "FALLBACK_PAINT_UNAVAILABLE"
    end
    local profile, profileWhy = scopeProfile(row.mission, scope)
    if profile == nil then return nil, profileWhy or "STORAGE_UNAVAILABLE" end
    local key = scope.branchKey
    if writing[key] then return nil, "WRITER_BUSY" end
    writing[key] = true
    local valid = false
    local ok = pcall(function()
        local inventory = scopedInventory(row.mission, scope)
        local number = parseIncidentId(held.intent.incidentId)
        local phases = inventory and number and inventory.rows[number]
        local source = saved.source
        local system = row.paintSystem
        local wap = held.vehicle.spec_sprayer
            and held.vehicle.spec_sprayer.workAreaParameters
        local units = source.spec_fillUnit
            and source.spec_fillUnit.fillUnits
        local level = source:getFillUnitFillLevel(saved.index)
        local kind = source:getFillUnitFillType(saved.index)
        local last = type(source.getFillUnitLastValidFillType)
            == "function" and source:getFillUnitLastValidFillType(saved.index)
            or nil
        if phases == nil
            or not sameRecord(phases.intent, held.intent)
            or not sameRecord(phases.observed, held.outcome)
            or not sameRecord(phases.fallbackIntent, row.intent)
            or not sameRecord(phases.fallbackObserved, row.outcome)
            or phases.fallbackUnknown ~= nil or phases.settled ~= nil
            or system:getVehicleByUniqueId(held.intent.sprayerUid)
                ~= held.vehicle
            or system:getVehicleByUniqueId(held.intent.sourceUid)
                ~= source
            or units ~= row.paintUnits
            or units[saved.index] ~= row.paintUnit
            or wap ~= row.paintParameters
            or type(wap) ~= "table" or wap.sprayVehicle ~= source
            or wap.sprayVehicleFillUnitIndex ~= saved.index
            or wap.sprayFillType ~= saved.fillType
            or held.vehicle:getOwnerFarmId()
                ~= tonumber(held.intent.sprayerFarm)
            or source:getOwnerFarmId()
                ~= tonumber(held.intent.sourceFarm)
            or level ~= saved.after
            or (kind ~= saved.fillType
                and (level ~= 0 or type(FillType) ~= "table"
                    or kind ~= FillType.UNKNOWN
                    or last ~= saved.fillType)) then return end
        local verified, current = pcall(
            reservations._fallbackPostVerifier, row.claim, row.expected, publicationPhase)
        -- The verifier invokes a resolver callback. Re-read the selected
        -- source and registered FillUnit after that callback, immediately
        -- before handing the measured receipt to the Soil painter.
        local finalWap = held.vehicle.spec_sprayer
            and held.vehicle.spec_sprayer.workAreaParameters
        local finalUnits = source.spec_fillUnit
            and source.spec_fillUnit.fillUnits
        local finalLevel = source:getFillUnitFillLevel(saved.index)
        local finalType = source:getFillUnitFillType(saved.index)
        local finalLast = type(source.getFillUnitLastValidFillType)
            == "function" and source:getFillUnitLastValidFillType(saved.index)
            or nil
        valid = verified and current == true
            and liveScope(row.mission, scope)
            and row.mission.vehicleSystem == system
            and system:getVehicleByUniqueId(held.intent.sprayerUid)
                == held.vehicle
            and system:getVehicleByUniqueId(held.intent.sourceUid)
                == source
            and finalWap == row.paintParameters
            and type(finalWap) == "table"
            and finalWap.sprayVehicle == source
            and finalWap.sprayVehicleFillUnitIndex == saved.index
            and finalWap.sprayFillType == saved.fillType
            and finalUnits == row.paintUnits
            and finalUnits[saved.index] == row.paintUnit
            and held.vehicle:getOwnerFarmId()
                == tonumber(held.intent.sprayerFarm)
            and source:getOwnerFarmId()
                == tonumber(held.intent.sourceFarm)
            and finalLevel == saved.after
            and (finalType == saved.fillType
                or finalLevel == 0 and type(FillType) == "table"
                    and finalType == FillType.UNKNOWN
                    and finalLast == saved.fillType)
    end)
    writing[key] = nil
    if not ok or not valid then
        if scope.hold == nil then
            scope.hold = "FALLBACK_PAINT_AUTHORITY_CHANGED"
        end
        return nil, scope.hold
    end
    if not alreadyTaken then row.paintTaken = true end
    return { observed = saved.observed, eligible = saved.eligible,
        commanded = saved.commanded,
        fullDose = saved.fullDose,
        clampResidual = saved.clampResidual,
        source = saved.source, index = saved.index,
        fillType = saved.fillType, before = saved.before,
        after = saved.after, incidentId = saved.incidentId,
        vehicle = held.vehicle, sequence = held.sequence,
        nativeEndDt = held.nativeEndDt,
        lineage = held.intent.lineage, branch = held.intent.branch }
end

function SoilSpotIncidentJournal.takeFallbackPaintReceipt(
        drainToken, claimToken)
    return reservations._checkedFallbackPaintReceipt(
        drainToken, claimToken, false)
end

-- Recheck the same durable row, live journal scope and registered source
-- after the one-use take. It never mints another receipt or replays a drain.
function SoilSpotIncidentJournal.verifyFallbackPaintReady(
        drainToken, claimToken)
    local receipt, reason = reservations._checkedFallbackPaintReceipt(
        drainToken, claimToken, true)
    return receipt ~= nil, reason
end

function SoilSpotIncidentJournal.verifyFallbackHerbicideLedgerReady(drainToken, claimToken)
    local receipt, reason = reservations._checkedFallbackPaintReceipt(
        drainToken, claimToken, true, "herbicideLedger")
    return receipt ~= nil, reason
end

-- After all resolver/getter callbacks, the last effect entry must see the
-- identical registered source and native backing FillUnit. Stock FillUnit
-- getters read these exact fields. Provider-only stock without this binding
-- has no strict native paint entry.
do
local function rawTable(parent, key)
    local value = type(parent) == "table" and rawget(parent, key)
    if type(value) == "table" then return value end
end

function reservations._pinDirectNativeSource(mission, scope, system, held,
        sourceUnits, sourceUnit, workParameters, expectedLevel, allowEmpty)
    local source, vehicle, index = held.source, held.vehicle, held.index
    local registry = rawTable(system, "vehicleByUniqueId")
    if registry == nil then return nil end
    local function current()
        local units = rawTable(rawTable(source, "spec_fillUnit"), "fillUnits")
        local unit = rawTable(units, index)
        local wap = rawTable(rawTable(vehicle, "spec_sprayer"), "workAreaParameters")
        local info = rawTable(mission, "missionInfo")
        if g_currentMission ~= mission or g_server ~= scope.server or checkpointScopes[mission] ~= scope
            or scope.hold ~= nil or scope.staged ~= nil or getUserProfileAppPath ~= scope.profileGetter
            or scope.pilot ~= nil and not pilotPointers(scope.pilot)
            or info == nil or info ~= scope.missionInfo
            or checkpointFile(rawget(info, "savegameDirectory")) ~= scope.careerPath
            or rawTable(mission, "vehicleSystem") ~= system or rawTable(system, "vehicleByUniqueId") ~= registry
            or rawget(registry, held.intent.sourceUid) ~= source
            or rawget(registry, held.intent.sprayerUid) ~= vehicle
            or rawget(source, "uniqueId") ~= held.intent.sourceUid
            or rawget(vehicle, "uniqueId") ~= held.intent.sprayerUid
            or rawget(source, "isDeleted") == true or rawget(source, "isDeleting") == true
            or rawget(vehicle, "isDeleted") == true or rawget(vehicle, "isDeleting") == true
            or rawget(source, "ownerFarmId") ~= tonumber(held.intent.sourceFarm)
            or rawget(vehicle, "ownerFarmId") ~= tonumber(held.intent.sprayerFarm)
            or units ~= sourceUnits or unit == nil or unit ~= sourceUnit
            or wap == nil or wap ~= workParameters or rawget(wap, "sprayVehicle") ~= source
            or rawget(wap, "sprayVehicleFillUnitIndex") ~= index or rawget(wap, "sprayFillType") ~= held.fillType
            or rawget(unit, "fillLevel") ~= expectedLevel then return false end
        local kind = rawget(unit, "fillType")
        local unknown = type(FillType) == "table" and rawget(FillType, "UNKNOWN")
        return kind == held.fillType or allowEmpty and expectedLevel == 0 and type(unknown) == "number"
            and kind == unknown and rawget(unit, "lastValidFillType") == held.fillType
    end
    if current() then return current end
end

function SoilSpotIncidentJournal.prepareFallbackPaintEffect(drainToken, claimToken, index)
    local row = reservations[drainToken]
    if row == nil or row.kind ~= "fallbackDrain" or row.claim ~= claimToken
        or row.paintTaken ~= true or row.paintResult == nil or row.paintResult.fullDose ~= true
        or type(index) ~= "number" or index < 1 or index % 1 ~= 0
        or index ~= (row.nextPaintEffect or 1) or row.effectEntry ~= nil then return nil end
    local attempt = {}
    row.effectEntry = attempt
    local current = reservations._pinDirectNativeSource(row.mission, row.paintScope,
        row.paintSystem, row.native, row.paintUnits, row.paintUnit, row.paintParameters, row.paintResult.after, true)
    -- Keep the attempt sealed even when callback-bearing verification fails.
    -- Observed product stays in the unresolved journal for recovery.
    if current == nil or reservations._checkedFallbackPaintReceipt(drainToken, claimToken, true) == nil
        or reservations[drainToken] ~= row or row.effectEntry ~= attempt or not current() then return nil end
    local consumed = false
    return function()
        if consumed then return false end
        consumed = true
        if reservations[drainToken] ~= row or row.effectEntry ~= attempt or not current() then return false end
        row.nextPaintEffect, row.effectEntry = index + 1, nil
        return true
    end
end
end

-- Coverage publication follows the authorized Soil cell changes. The
-- pre-paint verifier's old cell values are no longer the expected values.
function SoilSpotIncidentJournal.verifyFallbackCoverageScope(drainToken, claimToken)
    local row = reservations[drainToken]
    local held = row and row.native
    local scope = row and checkpointScopes[row.mission]
    return held ~= nil and row.kind == "fallbackDrain" and row.paintTaken == true
        and row.claim == claimToken and scope ~= nil and scope == row.paintScope
        and scope.lineage == held.intent.lineage and scope.branch == held.intent.branch
        and liveScope(row.mission, scope) and row.mission.vehicleSystem == row.paintSystem
end

-- Consume only the one-use proof minted after the real paired receipt has
-- published Soil. A failed journal write leaves the incident unresolved and
-- latches the scope; it must not trigger a second physical drain or replay.
function SoilSpotIncidentJournal.writeSettlement(mission, lineage, branch,
        incidentId, proof)
    if not authorized(mission) then return nil, "NOT_SERVER" end
    local scope = checkpointScopes[mission]
    if not liveScope(mission, scope) or scope.lineage ~= lineage
        or scope.branch ~= branch then return nil, "SCOPE_UNAVAILABLE" end
    local number = parseIncidentId(incidentId)
    if number == nil then return nil, "BAD_RECORD" end
    local inventory, reason = scopedInventory(mission, scope)
    if inventory == nil then return nil, reason end
    local phases = inventory.rows[number]
    if phases == nil or phases.observed == nil or phases.settled ~= nil
        or (phases.fallbackIntent ~= nil
            and phases.fallbackObserved == nil) then
        return nil, "PHYSICAL_OUTCOME_REQUIRED"
    end
    local observed = phases.fallbackObserved or phases.observed
    local system = mission.vehicleSystem
    local catalogue = g_fillTypeManager
    if type(system) ~= "table"
        or type(system.getVehicleByUniqueId) ~= "function"
        or type(catalogue) ~= "table"
        or type(catalogue.getFillTypeIndexByName) ~= "function"
        or type(proofConsumer) ~= "function" then
        return nil, "PROOF_UNAVAILABLE"
    end
    local ok, expected = pcall(function()
        local vehicle = system:getVehicleByUniqueId(observed.sprayerUid)
        local source = system:getVehicleByUniqueId(observed.sourceUid)
        local product = catalogue:getFillTypeIndexByName(
            observed.fillTypeName)
        if vehicle == nil or source == nil or product == nil then return nil end
        return { vehicle = vehicle, source = source,
            index = tonumber(observed.sourceIndex), fillType = product,
            before = tonumber(observed.before), after = tonumber(observed.after),
            delta = tonumber(observed.observed),
            sequence = tonumber(observed.cycleSeq),
            lineage = lineage, branch = branch,
            incidentId = incidentId }
    end)
    local consumed, accepted = false, false
    if ok and expected ~= nil then
        consumed, accepted = pcall(proofConsumer, proof, expected)
    end
    if not consumed or accepted ~= true then
        return nil, "PROOF_REQUIRED"
    end
    if not liveScope(mission, scope) then
        scope.hold = scope.hold or "SAVE_AUTHORITY_CHANGED"
        return nil, scope.hold
    end
    local settled = copyRecord(observed)
    settled.phase = "settled"
    settled.receiptId = incidentId .. "_soil"
    local path, writeWhy = writeRecord(mission, settled, true, true)
    if path == nil then
        scope.hold = writeWhy or "SETTLEMENT_WRITE_FAILED"
        return nil, scope.hold
    end
    return path
end
end
