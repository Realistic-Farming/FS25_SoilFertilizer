-- The career staging directory gets one file containing every fine-grid
-- member. The store still owns record checksums and generation recovery.
do
SoilFineGridSave = {}
local S = SoilFineGridSave
local FILE = "soilFineGrid.xml"
local SEAL_FILE = "soilFineGridSeal.xml"
local CAREER_GENERATION_SCHEMA = "soil-grid-career-generation-v1"
local ROOT = "soilFineGrid"
local CHUNK_BYTES = 8192
local PARTICIPANT = "soilFineGrid"
local FIRST_MIGRATION = "legacy2m"
local FIRST_ORGANIC_UPGRADE = "legacy-om-upgrade-v1"
local ORGANIC_SCHEMA = "legacy-om-v1"
local LEGACY_LAYERS = { "nitrogen", "phosphorus", "potassium" }
local FERTILITY_LAYERS = { "nitrogen", "phosphorus", "potassium", "organicMatter" }
local sessions = setmetatable({}, { __mode = "k" })
local legacyBoot = setmetatable({}, { __mode = "k" })
local legacyRosters = setmetatable({}, { __mode = "k" })
local legacyReads = setmetatable({}, { __mode = "k" })
local migrations = setmetatable({}, { __mode = "k" })
local organicUpgrades = setmetatable({}, { __mode = "k" })
local dailyPages = setmetatable({}, { __mode = "k" })
local dailyRuns = setmetatable({}, { __mode = "k" })
local dailyBusy = setmetatable({}, { __mode = "k" })
local legacyDaily = setmetatable({}, { __mode = "k" })
local legacyDailyProbe = setmetatable({}, { __mode = "k" })
local observedDaily = setmetatable({}, { __mode = "k" })
local bootOwnership = setmetatable({}, { __mode = "k" })
local MAX_DAILY_OPS, MAX_DAILY_BYTES, MAX_DAILY_STEP = 32, 4096, 8
local MAX_DAILY_FIELDS, MAX_DAY_BYTES = 2048, 196608
local DAY_STEP_PROBES, DAY_STEP_CELLS = 1024, math.floor(MAX_DAILY_STEP / 3)
local MAX_DAY = 2147483647
local MAX_RECORD_COUNTER = 9007199254740991
local dailyLayers = { N = "nitrogen", P = "phosphorus", K = "potassium" }
local dailyCodes = { nitrogen = "N", phosphorus = "P", potassium = "K" }
local displayLayers = { N = "nitrogen", P = "phosphorus", K = "potassium", pH = "pH" }

S._migrationClock = function()
    local clock = getTimeSec
    if type(clock) ~= "function" then return nil end
    local ok, value = pcall(clock)
    if ok and type(value) == "number" and value >= 0 and value < math.huge then return value end
end

S._migrationTimingSummary = function(run, outcome)
    local timing = run and run.timing
    if timing == nil or timing.reported then return end
    timing.reported = true
    local finished = S._migrationClock()
    if timing.startedAt == nil or finished == nil then return end
    local wall = math.max(0, finished - timing.startedAt)
    local stage, verify = timing.stage, timing.verify
    local work = stage.seconds + verify.seconds + timing.registrationSeconds
    local scheduled = math.max(0, wall - work)
    local steps = stage.steps + verify.steps
    local intervalMs = SoilFineGridMissionOwner and SoilFineGridMissionOwner.INTERVAL_MS or 50
    local cadenceFloor = math.max(0, steps - 1) * intervalMs / 1000
    local owner = SoilFineGridMissionOwner
    local ownerRow = type(owner) == "table" and owner.active or nil
    local ownerWorst = ownerRow ~= nil and ownerRow.worstUpdateSec or 0
    local inFlight = ownerRow ~= nil and ownerRow.updateStartedAt ~= nil
        and math.max(0, finished - ownerRow.updateStartedAt) or 0
    local worstUpdate = math.max(timing.worstUpdate, ownerWorst or 0, inFlight)
    if SoilLogger ~= nil and type(SoilLogger.info) == "function" then
        SoilLogger.info("[SoilFineGridSave] migration profile outcome=%s stage=%d/%d/%d %.3fs verify=%d/%d/%d %.3fs registration=%.3fs work=%.3fs scheduled=%.3fs cadenceFloor=%.3fs wall=%.3fs worstUpdate=%.3fs",
            tostring(outcome), stage.steps, stage.candidates, stage.accepted, stage.seconds,
            verify.steps, verify.candidates, verify.accepted, verify.seconds,
            timing.registrationSeconds, work, scheduled, cadenceFloor, wall, worstUpdate)
    end
end

local function integer(value, low, high)
    return type(value) == "number" and value >= low and value <= high and value % 1 == 0
end

local function nutrient(value)
    return type(value) == "number" and value >= 0 and value <= 100
end

local function dailyBefore(a, b)
    if a.gz ~= b.gz then return a.gz < b.gz end
    if a.gx ~= b.gx then return a.gx < b.gx end
    return a.layer < b.layer
end

local function encodeDaily(page, generation, membership, mutation)
    -- Fixed-width changing counters let a page reserve its exact size once.
    local parts = { string.format("d3,%016.0f,%016.0f,%016.0f,%016.0f,%016.0f,%d,%d,%02d,%d",
        generation, membership, mutation, page.plannedMembership, page.plannedMutation,
        page.day, page.number, page.next, page.last and 1 or 0) }
    for i, op in ipairs(page.ops) do
        parts[i + 1] = string.format("%s,%d,%d,%d,%.17g,%.17g", dailyCodes[op.layer],
            op.gx, op.gz, op.fieldId, op.expected.value, op.value)
    end
    return table.concat(parts, ";")
end

local function decodeDaily(registry, record)
    if type(record) ~= "string" or #record > MAX_DAILY_BYTES then return nil end
    local g, m, changed, planned, plannedChange, d, n, nextOp, last, start =
        record:match("^d3,(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),([01]);()")
    local generation, membership, plannedMembership = tonumber(g), tonumber(m), tonumber(planned)
    local mutation, plannedMutation = tonumber(changed), tonumber(plannedChange)
    local day, number, cursor = tonumber(d), tonumber(n), tonumber(nextOp)
    if not integer(generation, 1, MAX_RECORD_COUNTER) or not integer(membership, 1, MAX_RECORD_COUNTER)
        or not integer(plannedMembership, 1, membership)
        or not integer(mutation, 0, MAX_RECORD_COUNTER) or not integer(plannedMutation, 0, mutation)
        or not integer(day, 0, MAX_DAY) or not integer(number, 1, MAX_DAY)
        or not integer(cursor, 1, MAX_DAILY_OPS + 1) then return nil end
    local page = { generation = generation, membership = membership, mutation = mutation,
        plannedMembership = plannedMembership, plannedMutation = plannedMutation,
        day = day, number = number, next = cursor, last = last == "1", ops = {}, bytes = #record }
    for row in record:sub(start):gmatch("[^;]+") do
        local code, x, z, owner, before, after = row:match("^([NPK]),(%d+),(%d+),(%d+),([^,]+),([^,]+)$")
        local layer, gx, gz, fieldId = dailyLayers[code], tonumber(x), tonumber(z), tonumber(owner)
        local expected, value = tonumber(before), tonumber(after)
        if layer == nil or registry.stores[layer] == nil or not SoilFineGrid.onGrid(registry.geom, gx, gz)
            or not integer(fieldId, 1, MAX_DAY) or not nutrient(expected) or not nutrient(value)
            or #page.ops == MAX_DAILY_OPS then return nil end
        local op = { kind = "value", layer = layer, gx = gx, gz = gz,
            fieldId = fieldId, value = value, expected = { owner = fieldId, value = expected } }
        local prior = page.ops[#page.ops]
        if prior ~= nil and not dailyBefore(prior, op) then return nil end
        page.ops[#page.ops + 1] = op
    end
    if #page.ops == 0 or cursor > #page.ops + 1 or encodeDaily(page, generation, membership, mutation) ~= record then
        return nil
    end
    return page
end

local function dailyDelta(delta)
    return type(delta) == "number" and delta >= -100 and delta <= 100
end

local encodeDailyRun, decodeDailyRun
do
local DAILY_INPUT_WIDTH = 74

function encodeDailyRun(run, generation, membership, mutation, permission)
    local format = run.effectBound and "w4" or (run.collection and "w3" or "w2")
    local parts = { string.format("%s,%016.0f,%016.0f,%016.0f,%016.0f,%016.0f,%016.0f,%016.0f,%d,%d,%016.0f",
        format, generation, membership, mutation, permission, run.plannedMembership, run.plannedMutation,
        run.plannedPermission, run.firstDay, run.day, run.frontier) }
    if run.collection then
        parts[1] = parts[1] .. (run.interrupted and ",2" or run.collecting and ",1" or ",0")
    end
    for _, id in ipairs(run.fields) do
        local row = run.deltas[id]
        local data = row and string.format("%.17g,%.17g,%.17g", row.nitrogen, row.phosphorus, row.potassium) or "?"
        -- Reserve the complete roster once. Filling a row cannot grow the
        -- career bundle or change its budget while the collector is open.
        if run.collection then data = string.rep("~", DAILY_INPUT_WIDTH - #data) .. data end
        parts[#parts + 1] = string.format("%d,%s", id, data)
    end
    return table.concat(parts, ";")
end

function decodeDailyRun(registry, record)
    if type(record) ~= "string" or #record > MAX_DAY_BYTES then return nil end
    local header = record:match("^[^;]+")
    if header == nil then return nil end
    local format, counters = header:match("^(w[234]),(.+)$")
    if format == nil then return nil end
    local effectBound = format == "w4"
    local collection, collecting, interrupted = format ~= "w2", false, false
    if collection then
        local mode = counters:match(",([012])$")
        if mode == nil or (mode == "2" and not effectBound) then return nil end
        counters, collecting, interrupted = counters:sub(1, -3), mode ~= "0", mode == "2"
    end
    local g, m, mg, p, oldM, oldG, oldP, first, d, f =
        counters:match("^(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+),(%d+)$")
    local generation, membership, mutation = tonumber(g), tonumber(m), tonumber(mg)
    local plannedMembership, plannedMutation, day, frontier = tonumber(oldM), tonumber(oldG), tonumber(d), tonumber(f)
    local permission, plannedPermission = tonumber(p), tonumber(oldP)
    local firstDay = tonumber(first)
    if not integer(generation, 1, MAX_RECORD_COUNTER) or not integer(membership, 1, MAX_RECORD_COUNTER)
        or not integer(mutation, 0, MAX_RECORD_COUNTER) or not integer(plannedMembership, 1, membership)
        or not integer(plannedMutation, 0, mutation) or not integer(day, 0, MAX_DAY)
        or not integer(firstDay, 0, day)
        or not integer(permission, 0, MAX_RECORD_COUNTER) or not integer(plannedPermission, 0, permission)
        or not integer(frontier, 0, SoilFineGrid.cellCount(registry.geom))
        or (collection and firstDay < 1) or (collecting and frontier ~= 0) then return nil end
    local run = { day = day, firstDay = firstDay, frontier = frontier, fields = {}, deltas = {}, bytes = #record,
        collection = collection, collecting = collecting, collected = 0,
        effectBound = effectBound, interrupted = interrupted,
        generation = generation, membership = membership, mutation = mutation, permission = permission,
        plannedMembership = plannedMembership, plannedMutation = plannedMutation, plannedPermission = plannedPermission }
    local previous = 0
    for part in record:sub(#header + 1):gmatch("[^;]+") do
        local id, data = part:match("^(%d+),(.+)$")
        id = tonumber(id)
        if not integer(id, previous + 1, MAX_DAY) or (collection and #data ~= DAILY_INPUT_WIDTH)
            or #run.fields == MAX_DAILY_FIELDS then return nil end
        if collection then data = data:gsub("^~+", "") end
        local row = false
        if data ~= "?" then
            local n, p, k = data:match("^([^,]+),([^,]+),([^,]+)$")
            n, p, k = tonumber(n), tonumber(p), tonumber(k)
            if not dailyDelta(n) or not dailyDelta(p) or not dailyDelta(k)
                or (collecting and run.collected ~= #run.fields) then return nil end
            row = { nitrogen = n, phosphorus = p, potassium = k }
            run.collected = run.collected + 1
        elseif not collecting then return nil end
        previous = id
        run.fields[#run.fields + 1] = id
        run.deltas[id] = row
    end
    if (interrupted and run.collected == #run.fields)
        or encodeDailyRun(run, generation, membership, mutation, permission) ~= record then return nil end
    return run
end

end

local function normalPath(path)
    if type(path) ~= "string" or path == "" then return nil end
    return path:gsub("\\", "/"):gsub("/+$", "")
end

local function exists(path)
    if type(fileExists) ~= "function" then return nil end
    local ok, found = pcall(fileExists, path)
    if ok and type(found) == "boolean" then return found end
end

-- A missing scalar original can be distinguished from a previously saved
-- fine career only after observing the original's companion file names.
function S.fineSidecarPresence(directory)
    local path = normalPath(directory)
    if path == nil then return nil, nil end
    -- Joined generation v1 uses the same payload basename with its digest and
    -- career identity inline. payload=true/seal=false therefore remains a
    -- present fine career, never an absent-legacy result.
    return exists(path .. "/" .. FILE), exists(path .. "/" .. SEAL_FILE)
end

local function fields(registry, dailyRun)
    local list = { "membership" }
    for _, id in ipairs(registry.layers) do list[#list + 1] = id end
    if dailyRun then list[#list + 1] = "dailyRun" end
    return list
end

local function bundleRecord(bundle, name)
    if name == "membership" then return bundle.membership end
    if name == "dailyRun" then return bundle.dailyRun end
    return bundle.layers[name]
end

local function checksum(registry, bundle)
    local checks = { SoilFineGrid.RECORD_VERSION, registry.geom.fingerprint }
    if bundle.origin ~= nil then checks[#checks + 1] = "origin=" .. bundle.origin end
    if bundle.organicSchema ~= nil then checks[#checks + 1] = "organicSchema=" .. bundle.organicSchema end
    if bundle.daily ~= nil then
        checks[#checks + 1] = "daily:" .. #bundle.daily .. ":" .. SoilFineGrid.checksum(bundle.daily)
    end
    for _, name in ipairs(fields(registry, bundle.dailyRun ~= nil)) do
        local record = bundleRecord(bundle, name)
        checks[#checks + 1] = name .. ":" .. #record .. ":" .. SoilFineGrid.checksum(record)
    end
    return SoilFineGrid.checksum(table.concat(checks, "|"))
end

local function accessSeal(directory, digest)
    local path = directory .. "/" .. SEAL_FILE
    local ok, xml
    if digest ~= nil then
        ok, xml = pcall(XMLFile.create, "soilFineGridSeal", path, "soilFineGridSeal")
    else
        ok, xml = pcall(XMLFile.load, "soilFineGridSeal", path)
    end
    if not ok or not xml then return nil end
    local accessOk, value = pcall(function()
        if digest == nil then return xml:getString("soilFineGridSeal#digest") end
        xml:setString("soilFineGridSeal#digest", digest)
        return xml:save()
    end)
    local closeOk, closed = pcall(function() return xml:delete() end)
    if accessOk and closeOk and closed ~= false then return value end
end

local function readBundleXML(xml, root, registry, hasJournal, expectedGeneration)
    if xml:getString(root .. "#format") ~= SoilFineGrid.RECORD_VERSION
        or xml:getString(root .. "#geometry") ~= registry.geom.fingerprint then
        return nil
    end
    local runFormat = xml:getString(root .. "#dailyRun")
    if runFormat ~= nil and runFormat ~= "w2" and runFormat ~= "w3" and runFormat ~= "w4" then return nil end
    local names = fields(registry, runFormat ~= nil)
    if xml:getNumOfChildren(root) ~= #names + (hasJournal and 1 or 0) then return nil end
    local origin = xml:getString(root .. "#origin")
    if origin ~= nil and origin ~= FIRST_MIGRATION and origin ~= FIRST_ORGANIC_UPGRADE then return nil end
    local organicSchema = xml:getString(root .. "#organicSchema")
    if organicSchema ~= nil and organicSchema ~= ORGANIC_SCHEMA
        or origin == FIRST_ORGANIC_UPGRADE and organicSchema ~= ORGANIC_SCHEMA then return nil end
    local result = { layers = {}, origin = origin, organicSchema = organicSchema }
    local careerRoot = root == ROOT
    local generationSchema = careerRoot and xml:getString(root .. "#generationSchema") or nil
    local generation
    local careerPathValue = careerRoot and xml:getString(root .. "#careerPath") or nil
    local careerSlotValue = careerRoot and xml:getInt(root .. "#careerSlot") or nil
    local mapIdValue = careerRoot and xml:getString(root .. "#mapId") or nil
    local attemptIdValue = careerRoot and xml:getInt(root .. "#attemptId") or nil
    local generationDigestValue = careerRoot and xml:getString(root .. "#digest") or nil
    if generationSchema ~= nil then
        local careerPath = normalPath(careerPathValue)
        local careerSlot, mapId, attemptId, digest = careerSlotValue, mapIdValue,
            attemptIdValue, generationDigestValue
        if generationSchema ~= CAREER_GENERATION_SCHEMA or careerPath == nil
            or type(careerSlot) ~= "number" or careerSlot % 1 ~= 0 or careerSlot < 1
            or type(mapId) ~= "string" or mapId == "" or #mapId > 256
            or type(attemptId) ~= "number" or attemptId % 1 ~= 0 or attemptId < 1 or attemptId > MAX_DAY
            or type(digest) ~= "string" or digest == "" or #digest > 64 then return nil end
        generation = { schema = generationSchema, careerPath = careerPath, careerSlot = careerSlot,
            mapId = mapId, attemptId = attemptId, digest = digest }
        if expectedGeneration ~= nil and (careerPath ~= expectedGeneration.careerPath
            or careerSlot ~= expectedGeneration.careerSlot or mapId ~= expectedGeneration.mapId) then return nil end
    elseif expectedGeneration ~= nil or careerPathValue ~= nil or careerSlotValue ~= nil
        or mapIdValue ~= nil or attemptIdValue ~= nil or generationDigestValue ~= nil then
        return nil
    end
    result.generation = generation
    local budget = SoilFineGrid.aggregateBudget(registry)
    local daily = xml:getString(root .. "#daily")
    if daily ~= nil then
        if runFormat ~= nil or decodeDaily(registry, daily) == nil then return nil end
        result.daily = daily
        budget = budget - #daily
    end
    for i, name in ipairs(names) do
        local key = string.format("%s.record(%d)", root, i - 1)
        local length = xml:getInt(key .. "#bytes")
        if xml:getString(key .. "#name") ~= name
            or type(length) ~= "number" or length % 1 ~= 0
            or length < 1 or length > budget or name == "dailyRun" and length > MAX_DAY_BYTES then return nil end
        budget = budget - length
        local count = math.ceil(length / CHUNK_BYTES)
        if xml:getNumOfChildren(key) ~= count then return nil end
        local parts = {}
        for n = 1, count do
            local part = xml:getString(string.format("%s.chunk(%d)#data", key, n - 1))
            local expected = math.min(CHUNK_BYTES, length - (n - 1) * CHUNK_BYTES)
            if type(part) ~= "string" or #part ~= expected then return nil end
            parts[n] = part
        end
        local record = table.concat(parts)
        if name == "dailyRun" then
            if record:sub(1, 2) ~= runFormat or decodeDailyRun(registry, record) == nil then return nil end
            result.dailyRun = record
        elseif i == 1 then result.membership = record
        else result.layers[name] = record end
    end
    return result
end

local function read(path, registry, expectedGeneration)
    local ok, xml = pcall(XMLFile.load, "soilFineGridRead", path)
    if not ok or not xml then return nil, "BUNDLE_OPEN_FAILED" end
    local readOk, bundle = pcall(readBundleXML, xml, ROOT, registry, nil, expectedGeneration)
    local closeOk, closed = pcall(function() return xml:delete() end)
    if not readOk or not closeOk or closed == false or not bundle then
        return nil, "BUNDLE_READ_FAILED"
    end
    return bundle
end

local function careerGenerationDigest(registry, bundle, generation)
    local identity = table.concat({ CAREER_GENERATION_SCHEMA, generation.careerPath,
        tostring(generation.careerSlot), generation.mapId, tostring(generation.attemptId) }, "|")
    return SoilFineGrid.checksum(identity .. "|" .. checksum(registry, bundle))
end

local function sameGeneration(a, b)
    return type(a) == "table" and type(b) == "table"
        and a.schema == b.schema and a.careerPath == b.careerPath
        and a.careerSlot == b.careerSlot and a.mapId == b.mapId
        and a.attemptId == b.attemptId and a.digest == b.digest
end

local function generationFor(mission, directory, attemptId)
    local info = mission and mission.missionInfo
    local path = normalPath(directory)
    if type(info) ~= "table" or path == nil or not integer(info.savegameIndex, 1, MAX_DAY)
        or type(info.mapId) ~= "string" or info.mapId == ""
        or not integer(attemptId, 1, MAX_DAY) then return nil end
    return { schema = CAREER_GENERATION_SCHEMA, careerPath = path, careerSlot = info.savegameIndex,
        mapId = info.mapId, attemptId = attemptId }
end

-- Legacy and standalone formats still need a real owner to pin their two
-- independently written files. New JOINED saves use the single self-validating
-- career generation below and do not claim a two-file storage lease.
local function pinVerifiedFinalPair(boundary, directory, standalone, journal)
    -- A two-file lease cannot cover the independently written scalar and
    -- ground documents. Only a full-generation owner may authorize it.
    local method = standalone ~= nil and "pinVerifiedFinalSoilGeneration" or "pinVerifiedFinalSoilPair"
    local pin = rawget(boundary, method)
    if type(pin) ~= "function" then return nil end
    local called, current, grant
    if standalone ~= nil then
        local members = { "soilData.xml", FILE, SEAL_FILE, "soilGroundConditionCompletion.xml" }
        if journal ~= nil then members[#members + 1] = "soilSpotIncidents.xml" end
        called, current, grant = pcall(pin, boundary, directory, members)
    else
        called, current, grant = pcall(pin, boundary, directory, FILE, SEAL_FILE)
    end
    -- Even a two-file provider must expose live revocation through the
    -- publication point. Its verification callback is only an observation.
    if not called or type(current) ~= "function" or type(grant) ~= "table"
        or rawget(grant, "valid") ~= true or rawget(boundary, method) ~= pin then return nil end
    local function direct()
        return rawget(grant, "valid") == true and rawget(boundary, method) == pin
    end
    return function()
        if not direct() then return false end
        local checked, valid = pcall(current)
        return checked and valid == true and direct()
    end, direct
end

local matchesCareerGeneration, sameBundle
local function matchesDigest(directory, registry, digest, generation)
    if generation ~= nil then return matchesCareerGeneration(directory, registry, generation) end
    local bundle = read(directory .. "/" .. FILE, registry)
    return bundle ~= nil and checksum(registry, bundle) == digest and accessSeal(directory) == digest
end

matchesCareerGeneration = function(directory, registry, expected)
    if type(expected) ~= "table" then return false end
    local actual = read(directory .. "/" .. FILE, registry, expected)
    if actual == nil or not sameGeneration(expected, actual.generation)
        or not sameBundle(expected.bundle, actual) then return false end
    return careerGenerationDigest(registry, actual, actual.generation) == actual.generation.digest
end

sameBundle = function(expected, actual)
    if actual == nil or actual.membership ~= expected.membership or actual.origin ~= expected.origin
        or actual.organicSchema ~= expected.organicSchema or actual.daily ~= expected.daily
        or actual.dailyRun ~= expected.dailyRun then return false end
    for name, record in pairs(expected.layers) do
        if actual.layers[name] ~= record then return false end
    end
    for name in pairs(actual.layers) do
        if expected.layers[name] == nil then return false end
    end
    return true
end

local function writeBundleXML(xml, root, registry, bundle, generation)
    xml:setString(root .. "#format", SoilFineGrid.RECORD_VERSION)
    xml:setString(root .. "#geometry", registry.geom.fingerprint)
    if generation ~= nil then
        xml:setString(root .. "#generationSchema", generation.schema)
        xml:setString(root .. "#careerPath", generation.careerPath)
        xml:setInt(root .. "#careerSlot", generation.careerSlot)
        xml:setString(root .. "#mapId", generation.mapId)
        xml:setInt(root .. "#attemptId", generation.attemptId)
        xml:setString(root .. "#digest", generation.digest)
    end
    if bundle.origin ~= nil then xml:setString(root .. "#origin", bundle.origin) end
    if bundle.organicSchema ~= nil then xml:setString(root .. "#organicSchema", bundle.organicSchema) end
    if bundle.daily ~= nil then xml:setString(root .. "#daily", bundle.daily) end
    if bundle.dailyRun ~= nil then xml:setString(root .. "#dailyRun", bundle.dailyRun:sub(1, 2)) end
    for i, name in ipairs(fields(registry, bundle.dailyRun ~= nil)) do
        local key = string.format("%s.record(%d)", root, i - 1)
        local record = bundleRecord(bundle, name)
        xml:setString(key .. "#name", name)
        xml:setInt(key .. "#bytes", #record)
        local n = 0
        for start = 1, #record, CHUNK_BYTES do
            xml:setString(string.format("%s.chunk(%d)#data", key, n),
                record:sub(start, start + CHUNK_BYTES - 1))
            n = n + 1
        end
    end
end

local function write(path, registry, bundle, generation)
    local ok, xml = pcall(XMLFile.create, "soilFineGridWrite", path, ROOT)
    if not ok or not xml then return nil, "BUNDLE_CREATE_FAILED" end
    local wrote, saved = pcall(function()
        writeBundleXML(xml, ROOT, registry, bundle, generation)
        return xml:save()
    end)
    local closeOk, closed = pcall(function() return xml:delete() end)
    if not wrote or saved ~= true or not closeOk or closed == false then
        return nil, "BUNDLE_WRITE_FAILED"
    end
    local reread, reason = read(path, registry, generation)
    if not reread then return nil, reason end
    if not sameBundle(bundle, reread) then return nil, "BUNDLE_READBACK_MISMATCH" end
    if generation ~= nil and not sameGeneration(generation, reread.generation) then return nil, "BUNDLE_GENERATION_READBACK_MISMATCH" end
    return true
end

local function captureCareerBundle(registry, daily, run, origin, organicSchema)
    local bundle = SoilFineGrid.serialiseBundle(registry)
    if bundle == nil then return nil, "BUNDLE_UNAVAILABLE" end
    if daily ~= nil or run ~= nil then
        local state, encode = daily or run, daily ~= nil and encodeDaily or encodeDailyRun
        local record = encode(state, registry.sc.generation, SoilFineGrid.membershipVersion(registry.sc),
            SoilFineGrid.membershipGeneration(registry.sc), SoilFineGrid.permissionRevision(registry))
        if #record ~= state.bytes or SoilFineGrid.careerReservedBytes(registry) ~= state.bytes
            or not SoilFineGrid.revalidateAggregate(registry) then
            return nil, "DAILY_BUNDLE_OVER_BUDGET"
        end
        if daily ~= nil then bundle.daily = record else bundle.dailyRun = record end
    end
    bundle.origin, bundle.organicSchema = origin, organicSchema
    return bundle
end

local STANDALONE_ROOT = "soilData.fineCheckpoint"
local STANDALONE_VERSION = { detached = "s1", owned = "s2", journal = "s3" }
local SCALAR_PROJECTION_VERSION = "scalar-v1"
local STAMPED_PROJECTION_VERSION = "s2"
local SNAPSHOT_STAMP = "soilData.snapshot"
local VERSION_PREFERENCE = "soilData#lastSeenVersion"

local function removeOptionalElement(clone, key)
    local nodes = getXMLNumOfElements(clone, key)
    return nodes == 0 or nodes == 1 and removeXMLProperty(clone, key) == true
        and getXMLNumOfElements(clone, key) == 0
end

local function projectScalarClone(clone, serialize, version)
    local hasProperty, remove = hasXMLProperty, removeXMLProperty
    if hasProperty(clone, "soilData") ~= true or not removeOptionalElement(clone, STANDALONE_ROOT) then return nil end
    -- s2 is for a separately authenticated stamp. The ground attempt and
    -- schema stay in the bytes, including on a reload.
    if version == STAMPED_PROJECTION_VERSION and not removeOptionalElement(clone, SNAPSHOT_STAMP) then return nil end
    -- The version dialog owns this preference and can update it outside
    -- a career write. Exclude only this attribute from the scalar snapshot.
    local preference = hasProperty(clone, VERSION_PREFERENCE)
    if preference == true then
        if remove(clone, VERSION_PREFERENCE) ~= true or hasProperty(clone, VERSION_PREFERENCE) ~= false then return nil end
    elseif preference ~= false then
        return nil
    end
    return serialize(clone)
end

-- Both halves of a final comparison must describe one captured XML image.
-- The memory clone is private and this helper never closes the writer handle.
local function inspectStandaloneSnapshot(xml, inspect, version)
    local serialize, parse, close = saveXMLFileToMemory, loadXMLFileFromMemory, delete
    if type(xml) ~= "table" or type(xml.getHandle) ~= "function" or type(serialize) ~= "function"
        or type(parse) ~= "function" or type(close) ~= "function" then return nil, "SCALAR_CONTENT_UNAVAILABLE" end
    local getHandle = xml.getHandle
    local bound, source = pcall(getHandle, xml)
    if not bound or type(source) ~= "number" or not (source > 0) or source % 1 ~= 0 then return nil, "SCALAR_CONTENT_UNAVAILABLE" end
    local wrote, content = pcall(serialize, source)
    if not wrote or type(content) ~= "string" or content == "" then return nil, "SCALAR_CONTENT_UNAVAILABLE" end
    local opened, clone = pcall(parse, "soilStandaloneSnapshot", content)
    if not opened or type(clone) ~= "number" or not (clone > 0) or clone % 1 ~= 0 or clone == source then
        return nil, "SCALAR_CONTENT_UNAVAILABLE"
    end
    local projected, scalar, fine = pcall(inspect, clone, serialize)
    local closed, result = pcall(close, clone)
    if projected and closed and result ~= false and type(scalar) == "string" and scalar ~= "" then
        local current, handle = pcall(getHandle, xml)
        if current and xml.getHandle == getHandle and handle == source then
            return (version or SCALAR_PROJECTION_VERSION) .. "\n" .. scalar, nil, source, fine, content
        end
    end
    return nil, "SCALAR_CONTENT_UNAVAILABLE"
end

local function readStandaloneScalarContent(xml, version)
    if version ~= nil and version ~= STAMPED_PROJECTION_VERSION then return nil, "SCALAR_PROJECTION_UNSUPPORTED" end
    -- Normalize both the pre-append and post-append document the same way.
    local scalar, failure, source = inspectStandaloneSnapshot(xml, function(clone, serialize)
        return projectScalarClone(clone, serialize, version)
    end, version)
    if scalar ~= nil then return scalar, nil, source, version or SCALAR_PROJECTION_VERSION end
    return nil, failure
end

S.readStandaloneScalarContent = readStandaloneScalarContent

local function validScalarGeneration(value)
    return type(value) == "string" and #value > 0 and #value <= 128 and not value:find("%c")
end

-- The writer's stamp reader and matcher receive only the private captured
-- image and its s2 projection. They cannot authenticate a later reopen.
local function readJointStandaloneContent(xml, fine, scalarGeneration, stamp, expectedAttempt, groundRequired, verifyGround)
    local readString, readInt = getXMLString, getXMLInt
    local countElements, countChildren = getXMLNumOfElements, getXMLNumOfChildren
    if type(readString) ~= "function" or type(readInt) ~= "function"
        or type(countElements) ~= "function" or type(countChildren) ~= "function" then
        return nil, "SCALAR_CONTENT_UNAVAILABLE"
    end
    local parseLabel, matchesContent
    if stamp ~= nil then
        if type(stamp) ~= "table" then return nil, "SCALAR_CHECKPOINT_UNVERIFIED" end
        parseLabel, matchesContent = stamp.parseLabel, stamp.matchesContent
        if type(parseLabel) ~= "function" or type(matchesContent) ~= "function" then
            return nil, "SCALAR_CHECKPOINT_UNVERIFIED"
        end
    end
    return inspectStandaloneSnapshot(xml, function(clone, serialize)
        local reader = {
            getString = function(_, key) return readString(clone, key) end,
            getInt = function(_, key) return readInt(clone, key) end,
            getNumOfElements = function(_, key) return countElements(clone, key) end,
            getNumOfChildren = function(_, key) return countChildren(clone, key) end,
        }
        -- After capture, the same image can provide a stamped cold label when
        -- the caller has no expected generation. Stage/final still pin theirs.
        local stamps = countElements(clone, SNAPSHOT_STAMP)
        local label
        if parseLabel ~= nil then
            if stamps ~= 1 then return nil end
            label = readString(clone, SNAPSHOT_STAMP .. "#label")
        elseif stamps ~= 0 then return nil end
        local requiredGeneration = scalarGeneration or label
        if not validScalarGeneration(requiredGeneration) then return nil end
        local verified = fine(reader, requiredGeneration)
        if not verified then return nil end
        -- The final attempt's v1 comparison includes the physical stamp.
        -- Take it before removing the stamp from the separately authenticated s2 bytes.
        if parseLabel ~= nil then
            local generation = readInt(clone, SNAPSHOT_STAMP .. "#generation")
            local attempt = readInt(clone, SNAPSHOT_STAMP .. "#attemptId")
            local parts = label == requiredGeneration and parseLabel(label)
            local groundSchema = readInt(clone, "soilData.nativeSave#schema")
            if type(parts) ~= "table" or parts.winner ~= "XML"
                or not integer(generation, 1, MAX_DAY) or parts.generation ~= generation
                or not integer(attempt, 1, MAX_DAY) or parts.attemptId ~= attempt
                or (expectedAttempt ~= nil and attempt ~= expectedAttempt)
                or (groundRequired and groundSchema ~= 2)
                or (groundSchema == 2 and readInt(clone, "soilData.nativeSave#attemptId") ~= attempt)
                or (verifyGround ~= nil and not verifyGround(clone)) then return nil end
            local scalar = projectScalarClone(clone, serialize)
            if type(scalar) ~= "string" or scalar == "" then return nil end
            if not removeOptionalElement(clone, SNAPSHOT_STAMP) then return nil end
            local projected = serialize(clone)
            if type(projected) ~= "string" or projected == ""
                or matchesContent(label, STAMPED_PROJECTION_VERSION .. "\n" .. projected) ~= true
                or stamp.parseLabel ~= parseLabel or stamp.matchesContent ~= matchesContent then return nil end
            return scalar, verified
        end
        return projectScalarClone(clone, serialize), verified
    end)
end

local function standaloneDigest(registry, bundle, scalarGeneration, version, journalContent)
    return SoilFineGrid.checksum(version .. ":" .. #scalarGeneration .. ":" .. scalarGeneration
        .. ":" .. checksum(registry, bundle) .. (journalContent and ":" .. journalContent or ""))
end

-- Call with the generation of the independently established scalar winner,
-- read from the same handle. A matching label does not establish that winner.
local function readStandaloneFineSnapshot(xml, registry, scalarGeneration)
    if type(xml) ~= "table" or SoilFineGrid.holdState(registry) == nil
        or not validScalarGeneration(scalarGeneration) then return nil, "BUNDLE_DOCUMENT_INVALID" end
    local readOk, bundle, version, snapshot = pcall(function()
        if xml:getNumOfElements(STANDALONE_ROOT) ~= 1 then return nil end
        local found = xml:getString(STANDALONE_ROOT .. "#checkpointVersion")
        if (found ~= STANDALONE_VERSION.detached and found ~= STANDALONE_VERSION.owned
            and found ~= STANDALONE_VERSION.journal)
            or xml:getString(STANDALONE_ROOT .. "#scalarGeneration") ~= scalarGeneration then return nil end
        local embedded, journalContent
        local root = STANDALONE_ROOT .. ".spotIncidentCheckpoint"
        if found == STANDALONE_VERSION.journal then
            local journal = SoilSpotIncidentJournal
            if journal == nil then return nil end
            embedded = journal.readEmbeddedCheckpoint(xml, root)
            if embedded == nil then return nil end
            journalContent = journal.checkpointContent(embedded)
            if SoilSpotIncidentJournal ~= journal then return nil end
        elseif xml:getNumOfElements(root) ~= 0 then return nil end
        local record = readBundleXML(xml, STANDALONE_ROOT, registry, embedded ~= nil)
        if record == nil or xml:getString(STANDALONE_ROOT .. "#digest")
            ~= standaloneDigest(registry, record, scalarGeneration, found, journalContent) then return nil end
        return record, found, embedded
    end)
    if readOk and bundle ~= nil then return bundle, nil, version, snapshot end
    return nil, "BUNDLE_DOCUMENT_READ_FAILED"
end

S.readStandaloneFineSnapshot = readStandaloneFineSnapshot

-- The standalone scalar writer owns this open document, its generation
-- identifier, and the decision to save it. This codec never opens, closes,
-- saves, publishes, or recovers a registry.
local function appendStandaloneFineSnapshot(xml, registry, scalarGeneration, origin, organicSchema, version, journal, snapshot)
    if type(xml) ~= "table" or not validScalarGeneration(scalarGeneration)
        or origin ~= nil and origin ~= FIRST_MIGRATION and origin ~= FIRST_ORGANIC_UPGRADE
        or organicSchema ~= nil and organicSchema ~= ORGANIC_SCHEMA
        or origin == FIRST_ORGANIC_UPGRADE and organicSchema ~= ORGANIC_SCHEMA then
        return nil, "BUNDLE_DOCUMENT_INVALID"
    end
    local hold = SoilFineGrid.holdState(registry)
    if hold == nil or hold.held or not registry.sc.committed then return nil, "BUNDLE_NOT_COMMITTED" end
    if dailyBusy[registry] then return nil, "DAILY_STEP_IN_PROGRESS" end
    local bundle, why = captureCareerBundle(registry, dailyPages[registry], dailyRuns[registry], origin, organicSchema)
    if bundle == nil then return nil, why end
    local geometry = registry.geom
    local fingerprint = geometry.fingerprint
    local wrote, result = pcall(function()
        if xml:getNumOfElements(STANDALONE_ROOT) ~= 0 then return nil end
        writeBundleXML(xml, STANDALONE_ROOT, registry, bundle)
        local journalContent
        if snapshot ~= nil then
            if SoilSpotIncidentJournal ~= journal
                or not journal.writeEmbeddedCheckpoint(xml, STANDALONE_ROOT .. ".spotIncidentCheckpoint", snapshot) then return nil end
            journalContent = journal.checkpointContent(snapshot)
        end
        xml:setString(STANDALONE_ROOT .. "#checkpointVersion", version)
        xml:setString(STANDALONE_ROOT .. "#scalarGeneration", scalarGeneration)
        xml:setString(STANDALONE_ROOT .. "#digest", standaloneDigest(registry, bundle, scalarGeneration, version, journalContent))
        return true
    end)
    if not wrote or result ~= true then return nil, "BUNDLE_DOCUMENT_WRITE_FAILED" end
    return true, function(finalXML, finalScalarGeneration)
        if finalScalarGeneration ~= scalarGeneration or registry.geom ~= geometry
            or geometry.fingerprint ~= fingerprint then return false end
        local actual, _, foundVersion, embedded = readStandaloneFineSnapshot(finalXML, registry, finalScalarGeneration)
        if snapshot ~= nil and (SoilSpotIncidentJournal ~= journal
            or not journal.matchesEmbeddedCheckpoint(snapshot, embedded)) then return false end
        return foundVersion == version and registry.geom == geometry and geometry.fingerprint == fingerprint
            and sameBundle(bundle, actual)
    end, bundle
end

function S.appendStandaloneFineSnapshot(xml, registry, scalarGeneration, origin, organicSchema)
    local ok, verify = appendStandaloneFineSnapshot(xml, registry, scalarGeneration, origin, organicSchema, STANDALONE_VERSION.detached)
    return ok, verify
end

local function recoverCareerBundle(registry, bundle)
    local daily = bundle.daily and decodeDaily(registry, bundle.daily)
    local run = bundle.dailyRun and decodeDailyRun(registry, bundle.dailyRun)
    if bundle.daily ~= nil and daily == nil or bundle.dailyRun ~= nil and run == nil then
        return nil, "DAILY_BUNDLE_UNAVAILABLE"
    end
    local loaded, why = SoilFineGrid.recoverBundle(registry, bundle, daily or run)
    if loaded then dailyPages[registry], dailyRuns[registry] = daily, run end
    return loaded, why
end

local validateColdProvenance
local standaloneColdEvidence = setmetatable({}, { __mode = "k" })
local coldNativeOwner = SoilNativeSave
local pinColdCareer = coldNativeOwner and coldNativeOwner.pinColdCareer

local function isStandaloneSoil(mission)
    return rawget(mission, "stateLedger") == nil and g_stateLedger == nil
        and (SoilStateLedgerBridge == nil or SoilStateLedgerBridge.active ~= true)
end

-- Decode a detached registry from the same final document in which the
-- standalone scalar owner established its generation. A nil expected generation
-- requires a stamp verifier and derives its label only from the captured image.
-- The career loader supplies its soil owner to require ground completion and
-- revalidate any migration origin.
-- Returns detached candidates and the verified label without registering a live owner.
function S.reopenStandaloneFineSnapshot(mission, xml, scalarGeneration, stamp, soil)
    local server, land, grid = g_server, g_farmlandManager, SoilFineGrid
    local hasGeneration = validScalarGeneration(scalarGeneration) or scalarGeneration == nil and type(stamp) == "table"
    if server == nil or mission == nil or g_currentMission ~= mission or type(land) ~= "table"
        or type(grid) ~= "table" or not hasGeneration
        or (soil ~= nil and (type(soil) ~= "table" or type(stamp) ~= "table"))
        or type(xml) ~= "table" or type(xml.getFilename) ~= "function" then
        return nil, "BUNDLE_DOCUMENT_INVALID"
    end
    local native = SoilNativeSave
    local boundary = native and native.current
    if native ~= coldNativeOwner or boundary == nil or type(pinColdCareer) ~= "function"
        or native.pinColdCareer ~= pinColdCareer then return nil, "BUNDLE_CAREER_UNVERIFIED" end
    local careerCurrent, info, slot, directory = pinColdCareer(boundary)
    if type(careerCurrent) ~= "function" or mission.missionInfo ~= info or info.savegameIndex ~= slot then
        return nil, "BUNDLE_CAREER_UNVERIFIED"
    end
    local terrain, channels = mission.terrainSize, land.numberOfBits
    local maps = soil and soil.valueMaps
    local participants = boundary.participants
    if type(participants) ~= "table" then return nil, "BUNDLE_CAREER_UNVERIFIED" end
    local groundId = "soilGroundCondition"
    local groundParticipant = rawget(participants, groundId)
    local groundRequired = soil ~= nil or (stamp ~= nil and groundParticipant ~= nil)
    local ground = groundRequired and GroundConditionSave or nil
    local groundOwner, readGround = ground and ground.current, ground and ground.readVerdict
    if groundRequired and (type(groundParticipant) ~= "table" or groundOwner == nil
        or ground.PARTICIPANT_ID ~= groundId or groundOwner.mission ~= mission or groundOwner.spec ~= groundParticipant
        or type(readGround) ~= "function") then return nil, "GROUND_COMPLETION_UNVERIFIED" end
    local getFilename = xml.getFilename
    local function current()
        return careerCurrent() and mission.terrainSize == terrain and g_farmlandManager == land
            and land.numberOfBits == channels and SoilFineGrid == grid and SoilNativeSave == native
            and native.pinColdCareer == pinColdCareer and xml.getFilename == getFilename
            and isStandaloneSoil(mission) and boundary.participants == participants
            and (soil == nil or soil.valueMaps == maps)
            and rawget(participants, groundId) == groundParticipant
            and (not groundRequired or GroundConditionSave == ground and ground.current == groundOwner
                and ground.PARTICIPANT_ID == groundId and groundOwner.spec == groundParticipant and ground.readVerdict == readGround)
    end
    local verifyGround
    if groundRequired then
        verifyGround = function(handle)
            if not current() then return false end
            local verdict = readGround(handle, directory, current)
            return type(verdict) == "table" and verdict.state == "PAIRED" and verdict.pairedSchema == true and current()
        end
    end
    if not current() then return nil, "BUNDLE_AUTHORITY_CHANGED" end
    local named, filename = pcall(getFilename, xml)
    if not named or normalPath(filename) ~= directory .. "/soilData.xml" then
        return nil, "BUNDLE_STANDALONE_DOCUMENT_MISMATCH"
    end
    if not current() then return nil, "BUNDLE_AUTHORITY_CHANGED" end
    local geom, why = grid.resolveGeometry(terrain)
    if geom == nil then return nil, why end
    local registry, failure = grid.newAuthorityStores(geom, nil, { membershipChannels = channels })
    if registry == nil then return nil, failure end
    if stamp == nil and scalarGeneration:sub(1, 4) == "sg2:" then return nil, "SCALAR_CHECKPOINT_UNVERIFIED" end
    local checkpointGeneration, checkpointVersion, embedded
    local journal = SoilSpotIncidentJournal
    local scalarProjection, problem, raw, bundle, captured = readJointStandaloneContent(xml, function(reader, generation)
        local verified, _, version, snapshot = readStandaloneFineSnapshot(reader, registry, generation)
        if version == STANDALONE_VERSION.journal and (stamp == nil or not groundRequired
            or journal == nil or SoilSpotIncidentJournal ~= journal) then return nil end
        if verified ~= nil then checkpointGeneration, checkpointVersion, embedded = generation, version, snapshot end
        return verified
    end, scalarGeneration, stamp, nil, groundRequired, verifyGround)
    if not current() then return nil, "BUNDLE_AUTHORITY_CHANGED" end
    if bundle == nil then return nil, problem end
    local loaded, result = recoverCareerBundle(registry, bundle)
    if loaded ~= true then return nil, result end
    if not current() then return nil, "BUNDLE_AUTHORITY_CHANGED" end
    if soil ~= nil then
        local checked, valid, refused = pcall(validateColdProvenance, soil, registry, bundle.origin, bundle.organicSchema)
        if not current() then return nil, "BUNDLE_AUTHORITY_CHANGED" end
        if not checked or valid ~= true then return nil, refused or "BUNDLE_MIGRATION_UNVERIFIED" end
    end
    local readScalar, companions
    if soil ~= nil or checkpointVersion ~= STANDALONE_VERSION.detached then
        -- The owned writer always stages a sidecar and seal. Its embedded
        -- version records that obligation even on a first cold observation.
        local payload, seal = exists(directory .. "/" .. FILE), exists(directory .. "/" .. SEAL_FILE)
        if checkpointVersion == STANDALONE_VERSION.detached and payload == false and seal == false then
            companions = "ABSENT"
        elseif payload == true and seal == true then
            local sidecar = read(directory .. "/" .. FILE, registry)
            if sameBundle(bundle, sidecar) and accessSeal(directory) == checksum(registry, bundle) then
                companions = "MATCHED"
            end
        end
        if not current() then return nil, "BUNDLE_AUTHORITY_CHANGED" end
        if companions == nil then return nil, "BUNDLE_STANDALONE_SIDECARS_UNVERIFIED" end
    end
    local matchesJournal = embedded and journal.matchesCareerCheckpoint
    if embedded ~= nil and (type(matchesJournal) ~= "function" or not matchesJournal(directory, embedded) or not current()
        or SoilSpotIncidentJournal ~= journal or journal.matchesCareerCheckpoint ~= matchesJournal) then
        return nil, "CHECKPOINT_PROMOTION_UNVERIFIED"
    end
    if stamp ~= nil and captured ~= nil then
        local parse, close, getHandle = loadXMLFileFromMemory, delete, xml.getHandle
        local parseLabel, matchesContent = stamp.parseLabel, stamp.matchesContent
        -- The scalar decoder gets the unmodified authenticated image, including
        -- optional metadata. This ticket yields detached data and never grants
        -- the caller permission to apply it.
        local function sameSource()
            local read, handle = pcall(getHandle, xml)
            return read and handle == raw and xml.getHandle == getHandle and current()
                and loadXMLFileFromMemory == parse and delete == close
                and stamp.parseLabel == parseLabel and stamp.matchesContent == matchesContent
                and (embedded == nil or SoilSpotIncidentJournal == journal and journal.matchesCareerCheckpoint == matchesJournal)
        end
        readScalar = function(decode)
            local image = captured
            captured = nil
            if image == nil or type(decode) ~= "function" or not sameSource() then
                return nil, "SCALAR_CHECKPOINT_UNVERIFIED"
            end
            local opened, clone = pcall(parse, "soilOwnedScalarCandidate", image)
            if not opened or not integer(clone, 1, MAX_RECORD_COUNTER) or clone == raw then
                return nil, "SCALAR_CHECKPOINT_UNVERIFIED"
            end
            local decoded, value
            local groundRead, groundMatched = true, true
            if verifyGround ~= nil then groundRead, groundMatched = pcall(verifyGround, clone) end
            if groundRead and groundMatched and sameSource()
                and (embedded == nil or matchesJournal(directory, embedded) and sameSource()) then
                decoded, value = pcall(decode, clone)
            end
            local closed, disposed = pcall(close, clone)
            if not decoded or type(value) ~= "table" or not closed or disposed == false or not sameSource() then
                return nil, "SCALAR_CHECKPOINT_UNVERIFIED"
            end
            return value
        end
    end
    if readScalar ~= nil then
        standaloneColdEvidence[registry] = { mission = mission, server = server, info = info, slot = slot,
            directory = directory, label = checkpointGeneration, scalar = scalarProjection,
            bundle = bundle, companions = companions, version = checkpointVersion, journal = journal, embedded = embedded }
    end
    return registry, result, bundle.origin, readScalar, checkpointGeneration, current
end

-- Compare the private parsed evidence from two actual cold reads. The UI's
-- independently owned version preference is excluded by the scalar projection.
function S.sameStandaloneColdSnapshot(original, fresh)
    local a, b = standaloneColdEvidence[original], standaloneColdEvidence[fresh]
    return a ~= nil and b ~= nil and a ~= b
        and a.mission == b.mission and a.server == b.server and a.info == b.info and a.slot == b.slot
        and a.directory == b.directory and a.label == b.label and a.scalar == b.scalar
        and a.version == b.version and a.companions == b.companions and sameBundle(a.bundle, b.bundle)
        and (a.embedded == nil and b.embedded == nil or a.journal == b.journal and a.journal == SoilSpotIncidentJournal
            and a.journal.matchesEmbeddedCheckpoint(a.embedded, b.embedded))
end

function S.load(mission, registry, directory)
    local server = g_server
    if mission == nil or server == nil or g_currentMission ~= mission
        or SoilFineGrid.holdState(registry) == nil
        or type(directory) ~= "string" or directory == ""
        or type(XMLFile) ~= "table" then return nil, "BUNDLE_AUTHORITY_UNAVAILABLE" end
    local path = directory .. "/" .. FILE
    local found, sealed = exists(path), exists(directory .. "/" .. SEAL_FILE)
    if found == nil or sealed == nil then return nil, "BUNDLE_PROBE_UNAVAILABLE" end
    if not found and not sealed then return nil, "BUNDLE_ABSENT" end
    if not found then return nil, "BUNDLE_INCOMPLETE" end
    local info = mission.missionInfo
    local bundle, reason = read(path, registry)
    if bundle == nil then
        if sealed ~= true then return nil, "BUNDLE_INCOMPLETE" end
        return nil, reason
    end
    local generation = bundle.generation
    local digest
    if generation ~= nil then
        -- A v1 embedded image and an old companion seal together are ambiguous.
        if sealed ~= false or generation.careerPath ~= normalPath(directory)
            or generation.careerSlot ~= info.savegameIndex or generation.mapId ~= info.mapId then
            return nil, "BUNDLE_GENERATION_SCOPE_MISMATCH"
        end
        digest = careerGenerationDigest(registry, bundle, generation)
        if generation.digest ~= digest then return nil, "BUNDLE_GENERATION_DIGEST_MISMATCH" end
    else
        if not sealed then return nil, "BUNDLE_INCOMPLETE" end
        digest = checksum(registry, bundle)
        if accessSeal(directory) ~= digest then return nil, "BUNDLE_SEAL_MISMATCH" end
    end
    if g_currentMission ~= mission or g_server ~= server then
        return nil, "BUNDLE_AUTHORITY_CHANGED"
    end
    local loaded, why = recoverCareerBundle(registry, bundle)
    if loaded == true and generation ~= nil then generation.bundle = bundle end
    return loaded, why, loaded and bundle.origin, loaded and digest, loaded and bundle.organicSchema,
        loaded and generation
end

local function scalarLatched(soil)
    local manager, class = g_SoilFertilityManager, SoilFertilityManager
    return type(manager) == "table" and rawget(manager, "soilSystem") == soil
        and class ~= nil and class.isSoilWriteLatched(manager)
end

local function pinScalarLoad(soil, daily)
    local manager, class = g_SoilFertilityManager, SoilFertilityManager
    local managerTable = type(manager) == "table"
    local system = managerTable and rawget(manager, "soilSystem")
    local attached = managerTable and system == soil
    local state = attached and rawget(manager, "soilLoadState")
    local getWitness = class and class.getSoilLoadWitness
    local witness = attached and getWitness and getWitness(manager)
    local permitsDaily
    if daily and attached and type(class) == "table" then permitsDaily = rawget(class, "snapshotAllowsDaily") end
    local retired = false
    local function direct()
        return not retired and rawequal(g_SoilFertilityManager, manager) and rawequal(SoilFertilityManager, class)
            and (not managerTable or rawequal(rawget(manager, "soilSystem"), system))
            and (not attached or rawget(manager, "soilLoadState") == state
                and (getWitness == nil or rawequal(rawget(class, "getSoilLoadWitness"), getWitness)))
    end
    return function()
        if retired then return false end
        retired = g_SoilFertilityManager ~= manager or SoilFertilityManager ~= class
            or (managerTable and rawget(manager, "soilSystem") ~= system)
            or (attached and (rawget(manager, "soilLoadState") ~= state
                or (getWitness ~= nil and (class.getSoilLoadWitness ~= getWitness or getWitness(manager) ~= witness))))
            or scalarLatched(soil)
            or (daily and attached and type(class) == "table" and (rawget(class, "snapshotAllowsDaily") ~= permitsDaily
                or (permitsDaily ~= nil and (type(permitsDaily) ~= "function" or permitsDaily(manager) ~= true))))
        return not retired
    end, direct
end

local function currentDailyRoster(run, soil)
    if run.fieldData ~= soil.fieldData then return false end
    for id, field in pairs(run.roster) do
        if rawget(run.fieldData, id) ~= field then return false end
    end
    return true
end

-- Only the eventual fine-grid session owner registers this participant. It
-- joins the existing native save boundary under one payload name.
local function register(mission, soil, boundary, registry, pending, organicSchema)
    local server = g_server
    local career = mission and mission.missionInfo
    local final = career and normalPath(career.savegameDirectory)
    local freshBoot = pending and pending.freshBoot
    if final == nil and pending ~= nil and pending.fresh == true and type(pending.directory) == "string"
        and normalPath(pending.directory) ~= nil and type(freshBoot) == "table"
        and freshBoot == legacyBoot[soil] and freshBoot.boundary == boundary
        and freshBoot.directory == normalPath(pending.directory) then
        final = normalPath(pending.directory)
    end
    if mission == nil or server == nil or g_currentMission ~= mission
        or final == nil or registry == nil or type(boundary) ~= "table" or boundary.mission ~= mission
        or type(boundary.registerActive) ~= "function"
        or type(boundary.isParticipantActive) ~= "function" then
        return nil, "BUNDLE_AUTHORITY_UNAVAILABLE"
    end
    local spec
    local native = SoilNativeSave
    local verifyCheckpoint = native and native.ownsCheckpointCallback
    local pinCareerXMLStage = native and native.pinCareerXMLStage
    local standaloneJournal = SoilSpotIncidentJournal
    local captureJournal = type(standaloneJournal) == "table" and rawget(standaloneJournal, "captureStandaloneCheckpoint")
    local function hasPairedScalarProducer()
        local class = SoilFertilityManager
        local keys = type(class) == "table" and rawget(class, "SNAPSHOT_KEYS")
        return type(keys) == "table" and rawget(keys, "stamp") == SNAPSHOT_STAMP
            and rawget(keys, "projection") == STAMPED_PROJECTION_VERSION
    end
    local pairedProducerInstalled = hasPairedScalarProducer()
    local function ownsRegistry()
        local currentRegistry = soil.fineGridRegistry
        return g_currentMission == mission and g_server == server
            and (currentRegistry == registry or pending ~= nil and currentRegistry == nil)
            and boundary.mission == mission
            and mission.missionInfo == career
    end
    local function current()
        if not ownsRegistry() then return false end
        local ok, live = pcall(boundary.isParticipantActive, boundary, PARTICIPANT, spec)
        return ok and live == true and ownsRegistry()
    end
    local function freshPendingCurrent()
        if pending == nil or pending.fresh ~= true or freshBoot == nil
            or legacyBoot[soil] ~= freshBoot or freshBoot.boundary ~= boundary
            or freshBoot.fresh ~= true or freshBoot.winner ~= "NEW"
            or freshBoot.directory ~= final
            or boundary.careerIdentity == nil or boundary.careerIdentity.info ~= career
            or boundary.careerIdentity.index ~= career.savegameIndex
            or normalPath(boundary.careerIdentity.directory) ~= final then return false end
        if career.savegameDirectory ~= nil or career.isValid ~= false then
            if career.isValid ~= true or boundary.mode ~= "JOINED"
                or type(boundary.isJoinedCareerXMLStageContextCurrent) ~= "function" then return false end
            local ok, live, original, staging, _, phase = pcall(boundary.isJoinedCareerXMLStageContextCurrent, boundary, career)
            if not ok or live ~= true or normalPath(original) ~= final
                or phase ~= "PINNING" and phase ~= "BEGUN" and phase ~= "FROZEN"
                or (career.savegameDirectory == nil and normalPath(staging) == nil)
                or (career.savegameDirectory ~= nil and normalPath(staging) ~= normalPath(career.savegameDirectory)) then
                return false
            end
        end
        local context = active ~= nil and active.context or nil
        local okFresh, fresh = false, false
        if type(freshBoot.freshCurrent) == "function" then
            okFresh, fresh = pcall(freshBoot.freshCurrent, career.isValid == true, context)
        end
        local okCurrent, live = false, false
        -- During the native first-save callback the exact joined context above
        -- is the authority for the temporary valid/staging transition.
        if type(freshBoot.current) == "function" then
            okCurrent, live = pcall(freshBoot.current, career.isValid == true, context)
        end
        local valid = okFresh and fresh == true and okCurrent and live == true
            and legacyBoot[soil] == freshBoot and boundary.careerIdentity.directory == final
        return valid
    end
    local function idle()
        return current() and (normalPath(career.savegameDirectory) == final or freshPendingCurrent())
    end
    local active, session = nil, { mission = mission, registry = registry, current = idle,
        organicImported = organicSchema == ORGANIC_SCHEMA }
    local function ownsAttemptScope(attempt, context, allowFinal)
        if active ~= attempt or attempt.context ~= context or not ownsRegistry()
            or context.mission ~= attempt.mission or context.controller ~= attempt.controller
            or context.attemptId ~= attempt.attemptId or context.ownBoundary ~= attempt.ownBoundary
            or boundary.mode ~= attempt.mode
            or (attempt.ownBoundary == true and boundary.nextAttemptId ~= attempt.attemptId)
            or context.careerSave ~= attempt.career or career.savegameIndex ~= attempt.careerSlot
            or normalPath(context.stagingDirectory) ~= attempt.staging then return false end
        local identity = attempt.careerIdentity
        if boundary.careerIdentity ~= identity or (identity ~= nil and
            (type(identity) ~= "table" or identity.info ~= career or identity.index ~= attempt.careerSlot
                or normalPath(identity.directory) ~= final)) then return false end
        local actual = normalPath(career.savegameDirectory)
        return actual == attempt.staging or (allowFinal or attempt.career == nil) and actual == final
    end
    local function ownsAttempt(context, allowFinal)
        local attempt = active
        return attempt ~= nil and current() and ownsAttemptScope(attempt, context, allowFinal)
    end
    local function readOnlyJoinedSaveCurrent()
        local attempt = active
        local context = attempt ~= nil and attempt.context or nil
        if attempt == nil or context == nil or attempt.readOnlyRegistryAtBegin ~= true
            or attempt.mode ~= "JOINED" or boundary.mode ~= "JOINED"
            or (session.state ~= "PENDING" and session.state ~= "STAGED") or active ~= attempt
            or not ownsAttemptScope(attempt, context, true)
            or SoilNativeSave ~= native or native.current ~= boundary or boundary.closed
            or type(boundary.isJoinedCareerXMLStageContextCurrent) ~= "function" then return false end
        local ok, live, original, staging, attemptId, phase = pcall(
            boundary.isJoinedCareerXMLStageContextCurrent, boundary, career, context)
        if not ok or live ~= true then
            local writerRestored = ok and live ~= true and original == "CAREER_WRITER_CHANGED"
                and type(boundary.isJoinedCareerXMLStageOwnerContextCurrent) == "function"
            if not writerRestored then return false end
            ok, live, original, staging, attemptId, phase = pcall(
                boundary.isJoinedCareerXMLStageOwnerContextCurrent, boundary, career)
        end
        if not ok or live ~= true or normalPath(original) ~= final
            or normalPath(staging) ~= attempt.staging or attemptId ~= attempt.attemptId
            or (phase ~= "PINNING" and phase ~= "BEGUN" and phase ~= "FROZEN")
            or normalPath(career.savegameDirectory) ~= attempt.staging
            or not ownsAttemptScope(attempt, context, false) then return false end
        local participantOk, participantActive = pcall(boundary.isParticipantActive,
            boundary, PARTICIPANT, spec)
        return participantOk and participantActive == true and active == attempt
            and (session.state == "PENDING" or session.state == "STAGED")
            and ownsAttemptScope(attempt, context, false)
    end
    session.readOnlyJoinedSaveCurrent = readOnlyJoinedSaveCurrent
    local function freshJoinedPinCurrent(candidate)
        local context = active ~= nil and active.context or nil
        if candidate ~= boundary then return false, "SESSION_BOUNDARY_MISMATCH" end
        if pending == nil or pending.fresh ~= true or freshBoot == nil or legacyBoot[soil] ~= freshBoot
            or freshBoot.boundary ~= boundary or freshBoot.directory ~= final or freshBoot.winner ~= "NEW" then
            return false, "SESSION_FRESH_BOOT_SCOPE"
        end
        if active == nil then return false, "SESSION_BEGIN_NOT_ENROLLED" end
        if active.career ~= career or active.mission ~= mission or active.mode ~= "JOINED"
            or active.context == nil or active.controller == nil then return false, "SESSION_ACTIVE_ATTEMPT_SCOPE" end
        if type(context) ~= "table" or context.controller ~= active.controller
            or context.careerSave ~= career or context.mission ~= mission
            or context.attemptId ~= active.attemptId or context.ownBoundary == true
            or type(context.results) ~= "table" then return false, "SESSION_ACTIVE_CONTEXT_SCOPE" end
        if career.isValid ~= true or career.savegameDirectory ~= nil then return false, "SESSION_CAREER_NOT_UNBOUND" end
        if boundary.mode ~= "JOINED" then return false, "SESSION_BOUNDARY_NOT_JOINED" end
        if type(boundary.isJoinedCareerXMLStageContextCurrent) ~= "function" then
            return false, "SESSION_JOINED_WITNESS_UNAVAILABLE"
        end
        local ok, live, original, staging, attemptId, phase = pcall(
            boundary.isJoinedCareerXMLStageContextCurrent, boundary, career, context)
        if not ok then return false, "SESSION_JOINED_WITNESS_ERROR" end
        if live ~= true then
            local witnessReason = type(original) == "string" and original:match("^[A-Z_]+$") and original
                or "WITNESS_FALSE"
            return false, "SESSION_JOINED_" .. witnessReason
        end
        if normalPath(original) ~= final then return false, "SESSION_ORIGINAL_SCOPE" end
        if normalPath(staging) ~= normalPath(context.stagingDirectory) then return false, "SESSION_STAGING_SCOPE" end
        if attemptId ~= active.attemptId then return false, "SESSION_ATTEMPT_MISMATCH" end
        if phase ~= "PINNING" then return false, "SESSION_PHASE_NOT_PINNING" end
        local freshOk, fresh = false, false
        if type(freshBoot.freshCurrent) == "function" then
            freshOk, fresh = pcall(freshBoot.freshCurrent, true, context)
        end
        local currentOk, currentLive = false, false
        if type(freshBoot.current) == "function" then
            currentOk, currentLive = pcall(freshBoot.current, true, context)
        end
        if not freshOk or fresh ~= true then return false, "SESSION_FRESH_SOURCE_FALSE" end
        if not currentOk or currentLive ~= true then return false, "SESSION_OWNER_PIN_FALSE" end
        if legacyBoot[soil] ~= freshBoot then return false, "SESSION_FRESH_BOOT_CHANGED" end
        local identity = boundary.careerIdentity
        if identity == nil then return false, "SESSION_IDENTITY_MISSING" end
        if identity.info ~= career or identity.index ~= career.savegameIndex
            or normalPath(identity.directory) ~= final then return false, "SESSION_IDENTITY_SCOPE" end
        if g_currentMission ~= mission or g_server ~= server or mission.missionInfo ~= career
            or not ownsRegistry() then return false, "SESSION_OWNER_SCOPE_CHANGED" end
        return true, "SESSION_FRESH_PIN_CURRENT"
    end
    local function checkpointCallback(mode, context, phase, directory)
        if mode ~= "OWN" then return true end
        return type(verifyCheckpoint) == "function"
            and verifyCheckpoint(boundary, PARTICIPANT, spec, context, phase, directory) == true
    end
    local function freshUnboundJoinedBegin(context)
        local identity = boundary.careerIdentity
        local controller = type(context) == "table" and context.controller or nil
        local participantOk, participantActive = false, false
        if type(boundary.isParticipantActive) == "function" then
            participantOk, participantActive = pcall(boundary.isParticipantActive, boundary, PARTICIPANT, spec)
        end
        if pending == nil or pending.fresh ~= true or freshBoot == nil
            or legacyBoot[soil] ~= freshBoot or freshBoot.boundary ~= boundary
            or freshBoot.directory ~= final or freshBoot.fresh ~= true or freshBoot.winner ~= "NEW"
            then return false, "FRESH_BOOT_SCOPE" end
        if boundary.mode ~= "JOINED" then return false, "BOUNDARY_NOT_JOINED" end
        if active ~= nil then return false, "ATTEMPT_ALREADY_ACTIVE" end
        if type(context) ~= "table" then return false, "CONTEXT_NOT_TABLE" end
        if context.mission ~= mission or context.careerSave ~= career or context.ownBoundary == true
            then return false, "CONTEXT_MISSION_CAREER" end
        if type(context.attemptId) ~= "number" or context.attemptId < 1 or context.attemptId % 1 ~= 0
            then return false, "CONTEXT_ATTEMPT_ID" end
        if type(context.stagingDirectory) ~= "string" or normalPath(context.stagingDirectory) == nil
            or normalPath(context.stagingDirectory) == final then return false, "CONTEXT_STAGING_SCOPE" end
        if type(context.results) ~= "table" then return false, "CONTEXT_RESULTS" end
        if type(context.controller) ~= "table" or rawget(context.controller, "currentSavegame") ~= career
            then return false, "CONTEXT_CONTROLLER_CAREER" end
        if rawget(context.controller, "isSavingGame") ~= true then return false, "CONTEXT_NOT_SAVING" end
        if career.isValid ~= true then return false, "CAREER_NOT_VALID" end
        if career.savegameDirectory ~= nil then return false, "CAREER_PATH_BOUND" end
        if mission.missionInfo ~= career then return false, "MISSION_CAREER_CHANGED" end
        if identity == nil or identity.info ~= career or identity.index ~= career.savegameIndex
            or normalPath(identity.directory) ~= final then return false, "CAREER_IDENTITY_SCOPE" end
        if g_currentMission ~= mission or g_server ~= server then return false, "MISSION_SERVER_SCOPE" end
        if not participantOk then return false, "PARTICIPANT_CHECK_ERROR" end
        if participantActive ~= true then return false, "PARTICIPANT_NOT_ACTIVE" end
        local freshOk, fresh = false, false
        if type(freshBoot.freshCurrent) == "function" then
            freshOk, fresh = pcall(freshBoot.freshCurrent, true, context)
        end
        local currentOk, currentLive = false, false
        if type(freshBoot.current) == "function" then
            currentOk, currentLive = pcall(freshBoot.current, true, context)
        end
        if not freshOk or fresh ~= true then return false, "FRESH_SOURCE_WITNESS" end
        if not currentOk or currentLive ~= true then return false, "OWNER_SCOPE_WITNESS" end
        if pending.fresh ~= true or legacyBoot[soil] ~= freshBoot then return false, "FRESH_BOOT_CHANGED" end
        if boundary.careerIdentity ~= identity or identity.info ~= career
            or identity.index ~= career.savegameIndex or normalPath(identity.directory) ~= final then
            return false, "CAREER_IDENTITY_CHANGED"
        end
        if g_currentMission ~= mission or g_server ~= server or mission.missionInfo ~= career then
            return false, "MISSION_SERVER_CHANGED"
        end
        if career.isValid ~= true or career.savegameDirectory ~= nil then return false, "CAREER_STATE_CHANGED" end
        if context.mission ~= mission or context.careerSave ~= career
            or context.controller ~= controller or context.ownBoundary == true then return false, "CONTEXT_CHANGED" end
        if rawget(controller, "currentSavegame") ~= career or rawget(controller, "isSavingGame") ~= true then
            return false, "CONTROLLER_CHANGED"
        end
        return true, "FRESH_ADMISSION"
    end
    local function logFreshBeginDiagnostic(context, activeBefore, idleReady, freshReady, enrolled, resultCode)
        if session.freshBeginDiagnosticEmitted or pending == nil or pending.fresh ~= true
            or career.isValid ~= true or career.savegameDirectory ~= nil then return end
        session.freshBeginDiagnosticEmitted = true
        local identity = boundary.careerIdentity
        local controller = type(context) == "table" and context.controller or nil
        local guardHandle, guardMatch = nil, false
        if type(boundary.stockGuardHandle) == "function" then
            local ok, value = pcall(boundary.stockGuardHandle, boundary)
            if ok then guardHandle = value end
        end
        guardMatch = guardHandle ~= nil and mission.stockGuard == guardHandle
        local logger = SoilLogger
        if type(logger) == "table" and type(logger.info) == "function" then
            pcall(logger.info, "[SoilFineGridSave] fresh StockGuard begin callback (entered=true enrolled=%s result=%s activeBefore=%s idle=%s freshAdmission=%s mode=%s nativeOwnerMatch=%s boundaryMissionMatch=%s guardIdentityMatch=%s participantActiveType=%s careerValid=%s pathBound=%s identityPresent=%s identityCareer=%s identitySlot=%s resolverBound=%s controllerMatch=%s saving=%s attemptType=%s resultsType=%s)",
                tostring(enrolled == true), tostring(resultCode or "UNAVAILABLE"), tostring(activeBefore == true),
                tostring(idleReady == true), tostring(freshReady == true), tostring(boundary.mode),
                tostring(SoilNativeSave == native and native.current == boundary),
                tostring(boundary.mission == mission and g_currentMission == mission),
                tostring(guardMatch), type(boundary.isParticipantActive),
                tostring(career.isValid == true), tostring(career.savegameDirectory ~= nil),
                tostring(type(identity) == "table"), tostring(type(identity) == "table" and identity.info == career),
                tostring(type(identity) == "table" and identity.index == career.savegameIndex),
                tostring(type(FSCareerMissionInfo) == "table"
                    and type(FSCareerMissionInfo.getSavegameDirectory) == "function"
                    and career.getSavegameDirectory == FSCareerMissionInfo.getSavegameDirectory),
                tostring(type(controller) == "table" and rawget(controller, "currentSavegame") == career),
                tostring(type(controller) == "table" and rawget(controller, "isSavingGame") == true),
                type(context) == "table" and type(context.attemptId) or "missing",
                type(context) == "table" and type(context.results) or "missing")
        end
    end
    session.pinEffectAuthority = function()
        local pinParticipant = boundary.pinDirectParticipant
        if type(pinParticipant) ~= "function" or not idle() or active ~= nil then return nil end
        local participant = pinParticipant(boundary, PARTICIPANT, spec)
        if type(participant) ~= "function" then return nil end
        local pinnedRegistry = registry
        return function()
            return registry == pinnedRegistry and active == nil and pending == nil and ownsRegistry()
                and soil.fineGridRegistry == pinnedRegistry and boundary.pinDirectParticipant == pinParticipant
                and normalPath(career.savegameDirectory) == final and participant() and not scalarLatched(soil)
        end
    end
    session.ownsCheckpoint = function(info, context, finalDirectory)
        return info == career and active ~= nil and active.career == career
            and normalPath(finalDirectory) == final and ownsAttempt(context, false)
            and checkpointCallback(active.mode, context, "STAGING", context.stagingDirectory)
    end
    session.enrollmentSaveStatus = function()
        if session.firstEnrollmentFailure == nil then return nil end
        if active ~= nil then
            if not ownsAttempt(active.context, true) then return nil end
        elseif not idle() then
            return nil
        end
        return session.firstEnrollmentFailure
    end
    session.pendingCurrent = function(candidate)
        if candidate ~= boundary then return false, "SESSION_BOUNDARY_MISMATCH" end
        if pending == nil then return false, "SESSION_PENDING_MISSING" end
        if active ~= nil then
            if ownsAttempt(active.context, true) then return true, "SESSION_ACTIVE_ATTEMPT_CURRENT" end
            -- StockGuard sorts participants and can call the fine-grid begin
            -- first. That attempt sees the still-unbound fresh path; accept it
            -- only after the other Soil participant supplies the exact native
            -- PINNING context for this same attempt.
            return freshJoinedPinCurrent(candidate)
        end
        if idle() then return true, "SESSION_IDLE_CURRENT" end
        -- A fresh NEW migration remains pending while StockGuard temporarily
        -- redirects the exact career into its staged directory. Accept only
        -- the native boundary's read-only proof for that same pinned attempt;
        -- this does not expose or publish the candidate registry.
        if pending.fresh ~= true or freshBoot == nil or legacyBoot[soil] ~= freshBoot
            or freshBoot.boundary ~= boundary or freshBoot.directory ~= final
            or career.isValid ~= true then return false, "SESSION_NO_ACTIVE_FRESH_SCOPE" end
        if boundary.mode ~= "JOINED" then return false, "SESSION_BOUNDARY_NOT_JOINED" end
        if type(boundary.isJoinedCareerXMLStageContextCurrent) ~= "function" then
            return false, "SESSION_JOINED_WITNESS_UNAVAILABLE"
        end
        local ok, live, original, staging, _, phase = pcall(boundary.isJoinedCareerXMLStageContextCurrent, boundary, career)
        if not ok then return false, "SESSION_JOINED_WITNESS_ERROR" end
        if live ~= true then
            local witnessReason = type(original) == "string" and original:match("^[A-Z_]+$") and original
                or "WITNESS_FALSE"
            return false, "SESSION_JOINED_" .. witnessReason
        end
        if normalPath(original) ~= final then return false, "SESSION_ORIGINAL_SCOPE" end
        local pinning = phase == "PINNING" and career.savegameDirectory == nil
        if not pinning and normalPath(staging) ~= normalPath(career.savegameDirectory) then
            return false, "SESSION_STAGING_SCOPE"
        end
        if normalPath(staging) == nil then return false, "SESSION_STAGING_MISSING" end
        if freshBoot.fresh ~= true or freshBoot.winner ~= "NEW" then return false, "SESSION_FRESH_WINNER" end
        local identity = boundary.careerIdentity
        if identity == nil then return false, "SESSION_IDENTITY_MISSING" end
        if identity.info ~= career or identity.index ~= career.savegameIndex
            or normalPath(identity.directory) ~= final then return false, "SESSION_IDENTITY_SCOPE" end
        if g_currentMission ~= mission or g_server ~= server or mission.missionInfo ~= career
            or not ownsRegistry() or not current() then return false, "SESSION_OWNER_SCOPE_CHANGED" end
        return true, "SESSION_JOINED_PIN_CURRENT"
    end
    local function unavailable(reason)
        session.state, session.reason = "UNAVAILABLE", reason
        if SoilLogger ~= nil and type(SoilLogger.warning) == "function" then
            SoilLogger.warning("[SoilFineGridSave] Career snapshot unavailable (%s)", reason)
        end
        return { state = "UNAVAILABLE", reason = reason }
    end
    local function pendingValid()
        if pending == nil then return true end
        local ok, valid = pcall(pending.check)
        return ok and valid == true
    end
    local function originalStillPresent()
        if pending == nil then return true end
        local ok, valid = pcall(pending.checkOriginal)
        return ok and valid == true
    end
    local function standaloneWindow(info, reserve)
        local attempt = active
        if info ~= career or attempt == nil or attempt.mode ~= "OWN" or attempt.frozen or attempt.upgrade ~= nil
            or attempt.standaloneClaimed or session.state ~= "PENDING" or not isStandaloneSoil(mission)
            or type(pinCareerXMLStage) ~= "function" or native ~= SoilNativeSave or native.current ~= boundary
            or native.pinCareerXMLStage ~= pinCareerXMLStage then
            return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE"
        end
        local lease, id, original, staging = pinCareerXMLStage(boundary, info)
        if type(lease) ~= "function" or id ~= attempt.attemptId or normalPath(original) ~= final
            or normalPath(staging) ~= attempt.staging then
            return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE"
        end
        -- Only an authentic writer entry can spend the reservation. If the
        -- fine or scalar owner then refuses, freeze cannot fall back to a
        -- companion-only save, even if the participant has been restored.
        if reserve then attempt.standaloneClaimed = true end
        local participants = boundary.participants
        if type(participants) ~= "table" then return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE" end
        local groundParticipant = rawget(participants, "soilGroundCondition")
        local function withinWindow()
            return native == SoilNativeSave and native.current == boundary
                and native.pinCareerXMLStage == pinCareerXMLStage and lease()
                and sessions[soil] == session and ownsAttemptScope(attempt, attempt.context, false)
                and not attempt.frozen and session.state == "PENDING" and isStandaloneSoil(mission)
                and boundary.participants == participants and rawget(participants, PARTICIPANT) == spec
                and rawget(participants, "soilGroundCondition") == groundParticipant
        end
        local function authorized()
            return withinWindow() and attempt.scalarCurrent() and withinWindow()
        end
        if not authorized() then return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE" end
        return attempt, authorized, groundParticipant, participants
    end
    session.standaloneRequired = standaloneWindow
    session.canDeferStandalone = function()
        local function outsideWindow()
            return native == SoilNativeSave and native.current == boundary and boundary.mode == "OWN"
                and boundary.attempt == nil and active == nil and pending == nil and sessions[soil] == session
                and isStandaloneSoil(mission) and normalPath(career.savegameDirectory) == final
        end
        return native ~= nil and outsideWindow() and S.isLiveRegistry(mission, soil, registry) and outsideWindow()
    end
    local function pairedDailyCurrent()
        local run = dailyRuns[registry]
        return run == nil or run.roster == nil or run.frontier == SoilFineGrid.cellCount(registry.geom)
            or currentDailyRoster(run, soil)
    end
    session.prepareStandalone = function(info)
        local attempt, authorized, groundParticipant, participants = standaloneWindow(info, true)
        if attempt == nil then return nil, authorized end
        local consumed = false
        return function(xml, scalarGeneration)
            if consumed then return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE" end
            consumed = true
            if not authorized() then return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE" end
            if type(xml) ~= "table" or type(xml.getFilename) ~= "function" then
                return nil, "BUNDLE_STANDALONE_DOCUMENT_MISMATCH"
            end
            local getFilename = xml.getFilename
            local opened, filename = pcall(getFilename, xml)
            if not opened or xml.getFilename ~= getFilename or normalPath(filename) ~= attempt.staging .. "/soilData.xml" then
                return nil, "BUNDLE_STANDALONE_DOCUMENT_MISMATCH"
            end
            if not pendingValid() or not originalStillPresent() or not authorized() then
                return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE"
            end
            local scalar, failure, raw = readStandaloneScalarContent(xml)
            if scalar == nil then return nil, failure end
            if not authorized() then return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE" end
            local function readerCurrent()
                return type(captureJournal) == "function" and rawequal(SoilSpotIncidentJournal, standaloneJournal)
                    and rawget(standaloneJournal, "captureStandaloneCheckpoint") == captureJournal
            end
            if not readerCurrent() then return nil, "CHECKPOINT_STANDALONE_UNAVAILABLE" end
            local captured, embedded, absence = captureJournal(mission, career, soil, final, attempt.attemptId, authorized)
            if captured ~= true then return nil, embedded end
            if embedded ~= nil and groundParticipant == nil or embedded == nil and type(absence) ~= "function" then
                return nil, "CHECKPOINT_STANDALONE_UNAVAILABLE"
            end
            local function journalCurrent()
                return readerCurrent() and (absence == nil or absence() == true) and readerCurrent()
            end
            local function canPersist()
                return authorized() and pairedDailyCurrent() and journalCurrent()
                    and native == SoilNativeSave and rawget(native, "current") == boundary
                    and sessions[soil] == session and not attempt.frozen and isStandaloneSoil(mission)
                    and ownsAttemptScope(attempt, attempt.context, false) and rawget(boundary, "participants") == participants
                    and rawget(participants, PARTICIPANT) == spec and rawget(participants, "soilGroundCondition") == groundParticipant
            end
            if not journalCurrent() then return nil, "CHECKPOINT_STANDALONE_UNAVAILABLE" end
            if not pairedDailyCurrent() then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
            local version = embedded ~= nil and STANDALONE_VERSION.journal or STANDALONE_VERSION.owned
            local ok, witness, bundle = appendStandaloneFineSnapshot(xml, registry, scalarGeneration,
                pending ~= nil and FIRST_MIGRATION or nil, organicSchema, version, standaloneJournal, embedded)
            if not ok then return nil, witness end
            local after, readbackFailure, afterRaw = readStandaloneScalarContent(xml)
            if after == nil then return nil, readbackFailure end
            if afterRaw ~= raw or xml.getFilename ~= getFilename then
                return nil, "BUNDLE_STANDALONE_DOCUMENT_MISMATCH"
            end
            if after ~= scalar then return nil, "SCALAR_CONTENT_CHANGED" end
            if not authorized() or (pending ~= nil and not pending.isCurrent()) then
                return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE"
            end
            if not pairedDailyCurrent() then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
            if not journalCurrent() then return nil, "CHECKPOINT_STANDALONE_UNAVAILABLE" end
            attempt.standalone = { fine = witness, scalar = scalar, bundle = bundle,
                stageCurrent = canPersist, journalCurrent = journalCurrent,
                groundParticipant = groundParticipant, journal = standaloneJournal, embedded = embedded }
            return true, witness, canPersist
        end
    end
    local function verifyStandaloneAt(expected, xml, scalarGeneration, stamp, directory, authorized, verifyGround)
        if type(xml) ~= "table" or type(xml.getFilename) ~= "function" or type(xml.getHandle) ~= "function"
            or not authorized() then return false end
        local getFilename = xml.getFilename
        local read, filename = pcall(getFilename, xml)
        if not read or xml.getFilename ~= getFilename or normalPath(filename) ~= directory .. "/soilData.xml"
            or not authorized() then return false end
        local getHandle = xml.getHandle
        local bound, raw = pcall(getHandle, xml)
        if not bound or not authorized() then return false end
        local scalar, _, projectedRaw = readJointStandaloneContent(xml, expected.fine, scalarGeneration, stamp,
            active.attemptId, expected.groundParticipant ~= nil, verifyGround)
        return scalar == expected.scalar and projectedRaw == raw and xml.getHandle == getHandle
            and xml.getFilename == getFilename and authorized()
    end
    local function readStandaloneAtPath(directory, verify)
        if type(XMLFile) ~= "table" or type(XMLFile.load) ~= "function" then return false end
        local opened, xml = pcall(XMLFile.load, "soilStandaloneReadback", directory .. "/soilData.xml")
        if not opened or type(xml) ~= "table" then return false end
        local checked, matches = pcall(verify, xml)
        local closed, result = pcall(function() return xml:delete() end)
        return checked and matches == true and closed and result ~= false
    end
    session.verifyStandaloneStage = function(scalarGeneration, stamp)
        local attempt = active
        local expected = attempt and attempt.standalone
        if expected == nil or expected.stageSampled or type(stamp) ~= "table" or not expected.stageCurrent() then return false end
        -- This is the one post-save readback of the real staging image. A
        -- refused sample cannot be replaced by another read this attempt.
        expected.stageSampled = true
        local parse, matches = stamp.parseLabel, stamp.matchesContent
        local verified = readStandaloneAtPath(attempt.staging, function(xml)
            return verifyStandaloneAt(expected, xml, scalarGeneration, stamp, attempt.staging, expected.stageCurrent)
        end)
        if not verified or not expected.stageCurrent()
            or stamp.parseLabel ~= parse or stamp.matchesContent ~= matches then return false end
        expected.stagedGeneration = scalarGeneration
        expected.stamp, expected.parseLabel, expected.matchesContent = stamp, parse, matches
        return true
    end
    session.verifyStandaloneFinal = function(xml, scalarGeneration, stamp)
        local attempt = active
        local expected = attempt and attempt.standalone
        if expected == nil or attempt.mode ~= "OWN" then return false end
        local ground = GroundConditionSave
        local completedGround = ground and ground.completedStandaloneAttempt
        local groundOwner, readGround = ground and ground.current, ground and ground.readVerdict
        local function authorized()
            return sessions[soil] == session and isStandaloneSoil(mission) and ownsAttemptScope(attempt, attempt.context, true)
                and checkpointCallback("OWN", attempt.context, "FINAL", final) and attempt.scalarCurrent()
                and boundary.participants.soilGroundCondition == expected.groundParticipant
                and (stamp == nil or expected.stagedGeneration == scalarGeneration and expected.stamp == stamp
                    and expected.parseLabel == stamp.parseLabel and expected.matchesContent == stamp.matchesContent)
                and (expected.groundParticipant == nil or stamp ~= nil and GroundConditionSave == ground
                    and ground.current == groundOwner and groundOwner ~= nil
                    and groundOwner.spec == expected.groundParticipant
                    and ground.readVerdict == readGround and type(readGround) == "function"
                    and type(completedGround) == "function" and ground.completedStandaloneAttempt == completedGround
                    and completedGround(mission, expected.groundParticipant, attempt.attemptId, scalarGeneration))
        end
        local verifyGround
        if expected.groundParticipant ~= nil then
            verifyGround = function(raw)
                if not authorized() then return false end
                local verdict = readGround(raw, final, authorized)
                return type(verdict) == "table" and verdict.state == "PAIRED" and verdict.pairedSchema == true
                    and verdict.attemptId == attempt.attemptId and verdict.completeAttemptId == attempt.attemptId
                    and authorized()
            end
        end
        return verifyStandaloneAt(expected, xml, scalarGeneration, stamp, final, authorized, verifyGround)
    end
    spec = {
        beginAttempt = function(context)
            if active ~= nil or type(context) ~= "table"
                or (context.careerSave ~= nil and context.careerSave ~= career)
                or (context.mission ~= nil and context.mission ~= mission) then
                logFreshBeginDiagnostic(context, active ~= nil, false, false, false, "BEGIN_CONTEXT")
                return
            end
            local idleReady = idle()
            local freshReady = false
            local freshReason = nil
            if not idleReady then freshReady, freshReason = freshUnboundJoinedBegin(context) end
            if not idleReady and not freshReady then
                logFreshBeginDiagnostic(context, false, idleReady, freshReady, false, freshReason)
                return
            end
            if not checkpointCallback(boundary.mode, context, "BEGIN", context.stagingDirectory) then
                logFreshBeginDiagnostic(context, false, idleReady, freshReady, false, "CHECKPOINT_BEGIN")
                return
            end
            local upgrade = organicUpgrades[soil]
            -- A deployed paired scalar writer makes the receipt mandatory
            -- even if its career callback exits before reserving an append.
            local paired = boundary.mode == "OWN" and isStandaloneSoil(mission)
                and (pairedProducerInstalled or hasPairedScalarProducer())
            local scalarCurrent, directScalar = pinScalarLoad(soil)
            active = { context = context, career = context.careerSave, scalarCurrent = scalarCurrent, directScalar = directScalar,
                pairedScalarRequired = paired,
                readOnlyRegistryAtBegin = soil.fineGridRegistry == registry and registry.sc.committed == true
                    and pending == nil,
                careerSlot = career.savegameIndex, careerIdentity = boundary.careerIdentity,
                mission = context.mission, controller = context.controller, attemptId = context.attemptId,
                ownBoundary = context.ownBoundary, mode = boundary.mode,
                staging = normalPath(context.stagingDirectory),
                upgrade = upgrade ~= nil and upgrade.ready and upgrade.live == registry and upgrade or nil }
            logFreshBeginDiagnostic(context, false, idleReady, freshReady, true, "ENROLLED")
            session.state, session.reason = "PENDING", nil
            if session.firstEnrollmentFailure == "GENESIS_RETRY_SAVE" then session.firstEnrollmentFailure = nil end
            local journal = SoilSpotIncidentJournal
            if journal ~= nil and type(journal.hasGenesisEnrollment) == "function"
                and journal.hasGenesisEnrollment(mission) then active.firstEnrollment = journal end
        end,
        freezeAfterCareerXML = function(context)
            if active == nil or active.context ~= context or active.frozen then
                return { state = "UNAVAILABLE", reason = "BUNDLE_ATTEMPT_UNAVAILABLE" }
            end
            if not checkpointCallback(active.mode, context, "STAGING", context.stagingDirectory) then
                return { state = "UNAVAILABLE", reason = "BUNDLE_ATTEMPT_UNAVAILABLE" }
            end
            if not ownsAttempt(context, false) then return unavailable("BUNDLE_ATTEMPT_UNAVAILABLE") end
            active.frozen = true
            if not active.scalarCurrent() then return unavailable("SCALAR_LATCHED") end
            local standalone = active.standalone
            if (active.pairedScalarRequired or active.standaloneClaimed)
                and (standalone == nil or standalone.stagedGeneration == nil) then
                return unavailable("SCALAR_CHECKPOINT_UNVERIFIED")
            end
            if active.firstEnrollment ~= nil and session.firstEnrollmentFailure == "GENESIS_PRESTAGE_UNVERIFIED" then
                return unavailable(session.firstEnrollmentFailure)
            end
            if standalone ~= nil and not pairedDailyCurrent() then return unavailable("DAILY_COLLECTION_FIELD_CHANGED") end
            local directory = context.stagingDirectory
            local staging = normalPath(directory)
            local redirected = context.careerSave
                and normalPath(context.careerSave.savegameDirectory)
            if staging == nil or staging == final
                or (context.careerSave ~= nil and redirected ~= staging) then
                return unavailable("BUNDLE_STAGING_UNVERIFIED")
            end
            local journal = SoilSpotIncidentJournal
            local enrolling = journal ~= nil and type(journal.hasGenesisEnrollment) == "function"
                and journal.hasGenesisEnrollment(mission)
            if enrolling and active.upgrade ~= nil then return unavailable("GENESIS_GRID_UPGRADE_PENDING") end
            local bound = journal ~= nil and journal.requiresReservation(mission)
            local includeCheckpoint = bound or enrolling
            if standalone ~= nil and (not standalone.journalCurrent() or journal ~= standalone.journal
                or includeCheckpoint ~= (standalone.embedded ~= nil)) then
                return unavailable("CHECKPOINT_STANDALONE_CHANGED")
            end
            if includeCheckpoint and (not journal.ownsCareerDestination(mission, career, final)
                or not ownsAttempt(context, false)) then
                return unavailable("CHECKPOINT_CAREER_MISMATCH")
            end
            local payloadPresent = exists(directory .. "/" .. FILE)
            local sealPresent = exists(directory .. "/" .. SEAL_FILE)
            if payloadPresent ~= false or sealPresent ~= false then
                return unavailable("BUNDLE_STAGING_NOT_EMPTY")
            end
            local upgrade = active.upgrade
            local snapshot = upgrade and upgrade.candidate or registry
            local daily, run = dailyPages[registry], dailyRuns[registry]
            if dailyBusy[registry] then return unavailable("DAILY_STEP_IN_PROGRESS") end
            if (daily ~= nil or run ~= nil) and upgrade ~= nil then
                return unavailable("DAILY_BUNDLE_SCOPE_CHANGED")
            end
            local hold = SoilFineGrid.holdState(snapshot)
            if type(directory) ~= "string" or directory == "" or hold == nil
                or hold.held or not snapshot.sc.committed then
                return unavailable("BUNDLE_NOT_COMMITTED")
            end
            if not pendingValid() or not originalStillPresent() or not ownsAttempt(context, false) then
                return unavailable("LEGACY_MIGRATION_CHANGED")
            end
            if upgrade ~= nil and (organicUpgrades[soil] ~= upgrade or not upgrade.originalStillPresent()
                or not upgrade.verifyReady() or not ownsAttempt(context, false)) then
                return unavailable("ORGANIC_UPGRADE_CHANGED")
            end
            local origin = upgrade ~= nil and FIRST_ORGANIC_UPGRADE or pending ~= nil and FIRST_MIGRATION or nil
            local schema = upgrade ~= nil and ORGANIC_SCHEMA or organicSchema
            local bundle, bundleWhy = captureCareerBundle(snapshot, daily, run, origin, schema)
            if bundle == nil then return unavailable(bundleWhy) end
            local generation
            if active.mode == "JOINED" then
                generation = generationFor(mission, final, active.attemptId)
                if generation == nil then return unavailable("BUNDLE_GENERATION_SCOPE_UNAVAILABLE") end
                generation.digest = careerGenerationDigest(snapshot, bundle, generation)
                generation.bundle = bundle
            end
            -- A newer live edit may stay in memory, but it must not create a
            -- second fine generation alongside the verified scalar document.
            if standalone ~= nil and not sameBundle(standalone.bundle, bundle) then
                return unavailable("BUNDLE_STANDALONE_GRID_CHANGED")
            end
            if not ownsAttempt(context, false) or not checkpointCallback(active.mode, context, "STAGING", directory) then
                return unavailable("BUNDLE_ATTEMPT_UNAVAILABLE")
            end
            if not active.scalarCurrent() then return unavailable("SCALAR_LATCHED") end
            if standalone ~= nil and not pairedDailyCurrent() then return unavailable("DAILY_COLLECTION_FIELD_CHANGED") end
            local wrote, reason = write(directory .. "/" .. FILE, snapshot, bundle, generation)
            if not wrote or not ownsAttempt(context, false) then
                return unavailable(reason or "BUNDLE_AUTHORITY_CHANGED")
            end
            if standalone ~= nil and not pairedDailyCurrent() then return unavailable("DAILY_COLLECTION_FIELD_CHANGED") end
            local digest = generation ~= nil and generation.digest or checksum(snapshot, bundle)
            if generation == nil then
                if accessSeal(directory, digest) ~= true or accessSeal(directory) ~= digest then
                    return unavailable("BUNDLE_SEAL_FAILED")
                end
            elseif not matchesCareerGeneration(directory, snapshot, generation) then
                return unavailable("BUNDLE_GENERATION_READBACK_FAILED")
            end
            if not originalStillPresent() or not ownsAttempt(context, false) then
                return unavailable("BUNDLE_AUTHORITY_CHANGED")
            end
            if includeCheckpoint then
                if SoilSpotIncidentJournal ~= journal then return unavailable("BUNDLE_AUTHORITY_CHANGED") end
                active.journal = journal
                local checkpoint, problem = journal.onCareerSave(mission, career, soil, context,
                    standalone and standalone.embedded)
                if checkpoint == nil then return unavailable(problem or "CHECKPOINT_STAGE_FAILED") end
                if not ownsAttempt(context, false) then return unavailable("BUNDLE_AUTHORITY_CHANGED") end
            end
            if upgrade ~= nil and (organicUpgrades[soil] ~= upgrade or not upgrade.originalStillPresent()
                or not upgrade.verifyReady() or not ownsAttempt(context, false)) then
                return unavailable("ORGANIC_UPGRADE_CHANGED")
            end
            if not checkpointCallback(active.mode, context, "STAGING", directory) then return unavailable("BUNDLE_ATTEMPT_UNAVAILABLE") end
            if not active.scalarCurrent() then return unavailable("SCALAR_LATCHED") end
            if standalone ~= nil and not pairedDailyCurrent() then return unavailable("DAILY_COLLECTION_FIELD_CHANGED") end
            active.digest, active.bundle, active.generation = digest, bundle, generation
            session.state, session.reason = "STAGED", nil
            return { state = "READY", payloadFile = FILE, images = {} }
        end,
        finishAttempt = function(context, errorCode, destination)
            if active == nil or active.context ~= context or active.finishing
                or not checkpointCallback(active.mode, context, "FINISH", destination) then return end
            active.finishing = true
            local finishing = active
            local digest, upgrade = finishing.digest, finishing.upgrade
            local snapshot = upgrade and upgrade.candidate or registry
            local function retireUpgrade()
                if upgrade ~= nil and organicUpgrades[soil] == upgrade then organicUpgrades[soil] = nil end
            end
            local function reportFailureBeforeJournal()
                local journal = finishing.firstEnrollment
                if journal == nil or finishing.journal ~= nil
                    or session.firstEnrollmentFailure == "GENESIS_PRESTAGE_UNVERIFIED" then return end
                local retry = journal.canRetryFirstEnrollment
                local ok, intact
                if journal == SoilSpotIncidentJournal and type(retry) == "function"
                    and ownsAttempt(context, true) and normalPath(career.savegameDirectory) == final then
                    ok, intact = pcall(retry, mission, soil)
                end
                local canRetry = ok and intact == true and journal == SoilSpotIncidentJournal
                    and journal.canRetryFirstEnrollment == retry
                    and ownsAttempt(context, true) and normalPath(career.savegameDirectory) == final
                session.firstEnrollmentFailure = canRetry and "GENESIS_RETRY_SAVE" or "GENESIS_PRESTAGE_UNVERIFIED"
            end
            if session.state == "UNAVAILABLE" then
                if active.journal ~= nil then
                    active.journal.finishCareerSave(mission, context, destination, false)
                end
                reportFailureBeforeJournal()
                retireUpgrade()
                active = nil
                return
            end
            local result = context.results and context.results[PARTICIPANT]
            local function finalMatches()
                if not checkpointCallback(finishing.mode, context, "FINAL", destination) then return false end
                if finishing.generation ~= nil then
                    return matchesCareerGeneration(destination, snapshot, finishing.generation)
                end
                local actual = read(destination .. "/" .. FILE, snapshot)
                return sameBundle(finishing.bundle, actual) and accessSeal(destination) == digest
            end
            if not finishing.scalarCurrent() or digest == nil or Savegame == nil or errorCode ~= Savegame.ERROR_OK
                or type(result) ~= "table" or result.state ~= "READY"
                or not ownsAttempt(context, true) or normalPath(destination) ~= final
                or normalPath(destination) == normalPath(context.stagingDirectory)
                or not checkpointCallback(finishing.mode, context, "FINAL", destination) then
                unavailable("BUNDLE_CAREER_COMMIT_UNVERIFIED")
            else
                if not finalMatches() or not ownsAttempt(context, true) then
                    unavailable("BUNDLE_PROMOTION_READBACK_FAILED")
                end
            end
            local standalone = finishing.standalone
            local function standaloneFinalMatches()
                return readStandaloneAtPath(destination, function(xml)
                    return session.verifyStandaloneFinal(xml, standalone.stagedGeneration, standalone.stamp)
                end)
            end
            if session.state ~= "UNAVAILABLE" and standalone ~= nil and standalone.stagedGeneration ~= nil
                and not standaloneFinalMatches() then
                unavailable("SCALAR_CHECKPOINT_UNVERIFIED")
            end
            if session.state ~= "UNAVAILABLE" and not finishing.scalarCurrent() then unavailable("SCALAR_LATCHED") end
            local journalRead, journalCurrent
            if active.journal ~= nil then
                local verified, reason
                verified, reason, journalRead, journalCurrent = active.journal.finishCareerSave(mission, context,
                    destination, session.state ~= "UNAVAILABLE", finishing.scalarCurrent)
                if verified ~= true then unavailable(reason or "CHECKPOINT_PROMOTION_UNVERIFIED") end
            end
            if session.state ~= "UNAVAILABLE"
                and (not ownsAttempt(context, true) or not checkpointCallback(finishing.mode, context, "FINAL", destination)
                    or not finishing.scalarCurrent()) then
                unavailable("BUNDLE_CAREER_COMMIT_UNVERIFIED")
            end
            if session.state == "UNAVAILABLE" then reportFailureBeforeJournal() end
            if session.state ~= "UNAVAILABLE" and upgrade ~= nil then
                local pinParticipant = boundary.pinDirectParticipant
                if organicUpgrades[soil] ~= upgrade or not upgrade.verifyReady() or not ownsAttempt(context, true)
                    or type(pinParticipant) ~= "function" then
                    unavailable("ORGANIC_UPGRADE_CHANGED")
                else
                    local participant = pinParticipant(boundary, PARTICIPANT, spec)
                    local stable, directGeneration
                    if finishing.generation ~= nil then
                        stable = finalMatches
                        directGeneration = finalMatches
                    else
                        stable, directGeneration = pinVerifiedFinalPair(boundary, final, standalone, finishing.journal)
                    end
                    -- Membership and journal callbacks may run after the first final read.
                    -- Hold the generation while the destination is reopened and verified.
                    if stable == nil then
                        unavailable(finalMatches() and "BUNDLE_FINAL_STORAGE_UNVERIFIED" or "BUNDLE_PROMOTION_READBACK_FAILED")
                    elseif not finalMatches() or not stable() then
                        unavailable("BUNDLE_PROMOTION_READBACK_FAILED")
                    elseif not upgrade.sourceUnchanged() or not finishing.scalarCurrent()
                        or type(participant) ~= "function" or not participant()
                        or not ownsAttemptScope(finishing, context, true)
                        or context.results[PARTICIPANT] ~= result or result.state ~= "READY"
                        or normalPath(career.savegameDirectory) ~= final or not ownsRegistry()
                        or organicUpgrades[soil] ~= upgrade
                        or boundary.pinDirectParticipant ~= pinParticipant
                        or not finishing.directScalar() then
                        unavailable("ORGANIC_UPGRADE_CHANGED")
                    elseif not upgrade.editsCurrent() then
                        unavailable("ORGANIC_UPGRADE_CHANGED")
                    elseif not directGeneration() then
                        unavailable("BUNDLE_PROMOTION_READBACK_FAILED")
                    else
                        registry, session.registry = snapshot, snapshot
                        rawset(soil, "fineGridRegistry", snapshot)
                        organicSchema, session.organicImported = ORGANIC_SCHEMA, true
                    end
                end
            end
            retireUpgrade()
            if session.state ~= "UNAVAILABLE" and pending ~= nil then
                if not pendingValid() or not ownsAttempt(context, true) then
                    unavailable("LEGACY_MIGRATION_CHANGED")
                else
                    local stable, directGeneration
                    if finishing.generation ~= nil then
                        stable = finalMatches
                        directGeneration = finalMatches
                    else
                        stable, directGeneration = pinVerifiedFinalPair(boundary, final, standalone, finishing.journal)
                    end
                    local pairedJournal = standalone ~= nil and finishing.journal ~= nil
                    if stable == nil then
                        unavailable("BUNDLE_FINAL_STORAGE_UNVERIFIED")
                    elseif not finalMatches() or standalone ~= nil and not standaloneFinalMatches() then
                        unavailable("BUNDLE_PROMOTION_READBACK_FAILED")
                    elseif pairedJournal and (type(journalRead) ~= "function" or type(journalCurrent) ~= "function"
                        or not journalRead()) then
                        unavailable("CHECKPOINT_PROMOTION_UNVERIFIED")
                    elseif not stable() then
                        unavailable("BUNDLE_PROMOTION_READBACK_FAILED")
                    elseif not pending.isCurrent() or not finishing.scalarCurrent() then
                        unavailable("LEGACY_MIGRATION_CHANGED")
                    elseif pairedJournal and (not rawequal(SoilSpotIncidentJournal, finishing.journal) or not journalCurrent()) then
                        unavailable("CHECKPOINT_PROMOTION_UNVERIFIED")
                    elseif not ownsAttemptScope(finishing, context, true)
                        or not checkpointCallback(finishing.mode, context, "FINAL", destination)
                        or context.results[PARTICIPANT] ~= result or result.state ~= "READY"
                        or soil.fineGridRegistry ~= nil or not finishing.directScalar()
                        or standalone ~= nil and (not rawequal(SoilNativeSave, native)
                            or not rawequal(native.ownsCheckpointCallback, verifyCheckpoint)
                            or not rawequal(sessions[soil], session)) then
                        unavailable("LEGACY_MIGRATION_CHANGED")
                    elseif directGeneration ~= nil and not directGeneration() then
                        unavailable("BUNDLE_PROMOTION_READBACK_FAILED")
                    else
                        rawset(soil, "fineGridRegistry", registry)
                        pending = nil
                        session.state = "COMMITTED"
                    end
                end
            end
            if session.state ~= "UNAVAILABLE" and session.state ~= "COMMITTED" then
                if finishing.scalarCurrent() then session.state = "COMMITTED" else unavailable("SCALAR_LATCHED") end
            end
            active = nil
        end,
    }
    local ok, reason = boundary:registerActive(PARTICIPANT, spec)
    if ok ~= true then return nil, reason end
    session.spec = spec
    return session
end

function S.register(mission, soil, boundary)
    local session, reason = register(mission, soil, boundary, soil and soil.fineGridRegistry)
    if session == nil then return nil, reason end
    sessions[soil] = session
    return true
end

local function pinJoinedGroundOwner(mission, boundary)
    local id = "soilGroundCondition"
    local participants, joined = boundary.participants, boundary.joined
    if boundary.mode ~= "JOINED" or type(participants) ~= "table" or type(joined) ~= "table" then return nil end
    local spec, owner = rawget(participants, id), rawget(joined, id)
    if type(spec) ~= "table" or type(owner) ~= "table" then return nil end
    local function current()
        return boundary.mode == "JOINED" and boundary.participants == participants and boundary.joined == joined
            and rawget(participants, id) == spec and rawget(joined, id) == owner and rawget(mission, "stockGuard") == owner
    end
    if current() then return current end
end

-- An original-path observation in JOINED mode carries no permission to
-- write the redirected directory. StockGuard owns that invocation.
local function joinedLegacyOriginal(mission, soil, native, boundary, boot)
    local info = mission.missionInfo
    local path = info and info.savegameDirectory
    if type(path) ~= "string" or boot == nil or boot.boundary ~= boundary or boot.joinedGroundCurrent == nil
        or (boot.winner ~= "XML" and boot.winner ~= "NEW") then return false end
    local function current()
        return SoilNativeSave == native and native.current == boundary and not boundary.closed
            and mission.missionInfo == info and info.savegameDirectory == path and boot.joinedGroundCurrent()
            and legacyBoot[soil] == boot and boot.current(true) and isStandaloneSoil(mission)
            and sessions[soil] == nil and migrations[soil] == nil and organicUpgrades[soil] == nil
            and soil.fineGridRegistry == nil and soil._fineDailyNpkOwned ~= true
    end
    if not current() then return false end
    local directory = boot.directory
    local scalarPath = directory .. "/soilData.xml"
    local present = exists(scalarPath)
    if not current() then return false end
    if boot.winner == "NEW" then
        local manager = SoilFertilityManager
        local companions = manager and manager.probeOriginalSoilCompanions
        if present ~= false or type(companions) ~= "function" then return false end
        local prior, companionsCurrent = companions(mission, soil, directory)
        return prior == false and exists(scalarPath) == false and companionsCurrent()
            and SoilFertilityManager == manager and manager.probeOriginalSoilCompanions == companions and current()
    else
        local open, has, close = loadXMLFile, hasXMLProperty, delete
        if present ~= true or type(open) ~= "function" or type(has) ~= "function" or type(close) ~= "function" then
            return false
        end
        local opened, raw = pcall(open, "soilJoinedLegacyOriginal", scalarPath)
        if not opened or not integer(raw, 1, MAX_RECORD_COUNTER) then return false end
        local checked, legacy = pcall(function()
            return current() and has(raw, "soilData") == true
                and has(raw, STANDALONE_ROOT) == false and has(raw, SNAPSHOT_STAMP) == false
        end)
        local released, result = pcall(close, raw)
        if not checked or legacy ~= true or not released or result == false or not current()
            or loadXMLFile ~= open or hasXMLProperty ~= has or delete ~= close then return false end
    end
    local payload, seal = S.fineSidecarPresence(directory)
    return payload == false and seal == false and exists(scalarPath) == present and current()
end

-- Only positively classified legacy/new careers may omit a standalone bundle.
-- A registered, pending or already published registry is never treated as absence.
function S.standaloneRequirement(mission, soil)
    if type(mission) ~= "table" or type(soil) ~= "table" or g_server == nil
        or g_currentMission ~= mission then return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE" end
    local native = SoilNativeSave
    local boundary = native and native.current
    local boot = legacyBoot[soil]
    local function legacyCurrent()
        if boundary == nil or boot == nil or boot.boundary ~= boundary or boot.winner == nil then return false end
        local info = mission.missionInfo
        if normalPath(info and info.savegameDirectory) == boot.directory then return boot.current() end
        if type(boundary.pinCareerXMLStage) ~= "function" then return false end
        local lease, _, original, staging = boundary:pinCareerXMLStage(info)
        return type(lease) == "function" and normalPath(original) == boot.directory
            and normalPath(staging) == normalPath(info.savegameDirectory) and lease() and boot.current(true)
    end
    local function joinedStageCurrent()
        if boundary == nil or boot == nil or boot.boundary ~= boundary or boot.winner == nil
            or boundary.mode ~= "JOINED" or type(boundary.pinJoinedCareerXMLStage) ~= "function" then return false end
        local info = mission.missionInfo
        local lease, _, original, staging = boundary:pinJoinedCareerXMLStage(info)
        return type(lease) == "function" and normalPath(original) == boot.directory
            and normalPath(staging) == normalPath(info.savegameDirectory) and lease() and boot.current(true)
    end
    if not isStandaloneSoil(mission) then
        if (legacyCurrent() or joinedStageCurrent()) and boot.joined ~= nil and boot.joined() then
            return "NONE", "LEDGER_JOINED"
        end
        return nil, "BUNDLE_LEDGER_UNVERIFIED"
    end
    local session = sessions[soil]
    if session ~= nil then
        if session.mission == mission then
            if session.standaloneRequired(mission.missionInfo) ~= nil then return "REQUIRED" end
            if session.canDeferStandalone() then return nil, "OUT_OF_BOUNDARY" end
        end
        return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE"
    end
    if soil.fineGridRegistry ~= nil or migrations[soil] ~= nil or organicUpgrades[soil] ~= nil
        or soil._fineDailyNpkOwned == true then return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE" end
    if boundary ~= nil and boundary.mode == "JOINED"
        and (boot == nil or normalPath(mission.missionInfo and mission.missionInfo.savegameDirectory) ~= boot.directory) then
        if joinedLegacyOriginal(mission, soil, native, boundary, boot) then
            return nil, "BUNDLE_JOINED_ORIGINAL_LEGACY_ONLY"
        end
        return nil, "BUNDLE_JOINED_ORIGINAL_UNVERIFIED"
    end
    if not legacyCurrent() or boot.winner ~= "NEW" and boot.winner ~= "XML" then
        return nil, "BUNDLE_LEGACY_UNVERIFIED"
    end
    if exists(boot.directory .. "/" .. FILE) ~= false or exists(boot.directory .. "/" .. SEAL_FILE) ~= false
        or sessions[soil] ~= nil or migrations[soil] ~= nil or organicUpgrades[soil] ~= nil
        or soil.fineGridRegistry ~= nil or soil._fineDailyNpkOwned == true
        or not isStandaloneSoil(mission) or not legacyCurrent() then
        return nil, "BUNDLE_LEGACY_UNVERIFIED"
    end
    return "NONE", "LEGACY_ONLY"
end

-- The prospective scalar writer reserves the registered fine participant
-- inside its owned career XML window. This does not register an active writer
-- or mark a staged document as saved.
function S.prepareOwnedStandaloneFineSnapshot(mission, soil, career)
    local session = sessions[soil]
    if session == nil or session.mission ~= mission or g_currentMission ~= mission then
        return nil, "BUNDLE_STANDALONE_SCOPE_UNAVAILABLE"
    end
    return session.prepareStandalone(career)
end

-- Called by the scalar owner after its successful save, before the career
-- XML chain returns. Open the real STAGING path here, never a caller's handle.
function S.verifyOwnedStandaloneFineStage(mission, soil, scalarGeneration, stamp)
    local session = sessions[soil]
    return session ~= nil and session.mission == mission and g_currentMission == mission
        and session.verifyStandaloneStage(scalarGeneration, stamp)
end

-- The scalar owner supplies its independently verified generation from the
-- same final document. Outside the actual successful participant callback this
-- query cannot certify the append, even if the file is present and readable.
function S.verifyOwnedStandaloneFineSnapshot(mission, soil, xml, scalarGeneration, stamp)
    local session = sessions[soil]
    return session ~= nil and session.mission == mission and g_currentMission == mission
        and session.verifyStandaloneFinal(xml, scalarGeneration, stamp)
end

function S.status(soil)
    local session = sessions[soil]
    if session == nil or session.registry ~= soil.fineGridRegistry then
        return "UNAVAILABLE", "BUNDLE_SESSION_UNAVAILABLE"
    end
    if not session.current() or sessions[soil] ~= session then
        return "UNAVAILABLE", "SAVE_PARTICIPANT_INACTIVE"
    end
    return session.state or "REGISTERED", session.reason
end

function S.firstEnrollmentSaveStatus(mission, soil)
    local session = sessions[soil]
    if session ~= nil and session.mission == mission and session.registry == soil.fineGridRegistry then
        local state = session.enrollmentSaveStatus()
        if sessions[soil] == session and session.registry == soil.fineGridRegistry then return state end
    end
end

function S.ownsCheckpointStage(mission, soil, info, context, finalDirectory)
    local session = sessions[soil]
    return session ~= nil and session.mission == mission
        and session.ownsCheckpoint(info, context, finalDirectory) == true and sessions[soil] == session
end

-- The planner must use the same published registry the current career owner
-- can save. A failed promotion or a displaced save boundary blocks new work.
function S.isLiveRegistry(mission, soil, registry)
    local session = sessions[soil]
    if session == nil or session.mission ~= mission or session.registry ~= registry
        or not session.current() or sessions[soil] ~= session
        or (session.state ~= nil and session.state ~= "COMMITTED") or scalarLatched(soil) then return false end
    local hold = SoilFineGrid.holdState(registry)
    return hold ~= nil and not hold.held and registry.sc.committed == true
        and SoilFineGrid.permissionRevision(registry) ~= nil
end

-- The map owner may keep displaying an already committed registry during the
-- exact joined StockGuard save that temporarily marks the save session pending.
-- This read-only lifetime check does not grant planner, treatment, or write
-- authority; those callers continue to use isLiveRegistry above.
function S.isOwnerReadableRegistry(mission, soil, registry)
    local session = sessions[soil]
    if session == nil or session.mission ~= mission or session.registry ~= registry
        or sessions[soil] ~= session or soil.fineGridRegistry ~= registry or scalarLatched(soil) then return false end
    local committed = (session.state == nil or session.state == "COMMITTED") and session.current()
    local joinedSave = (session.state == "PENDING" or session.state == "STAGED")
        and type(session.readOnlyJoinedSaveCurrent) == "function"
        and session.readOnlyJoinedSaveCurrent() == true
    if not committed and not joinedSave then return false end
    local hold = SoilFineGrid.holdState(registry)
    return hold ~= nil and not hold.held and registry.sc.committed == true
        and SoilFineGrid.permissionRevision(registry) ~= nil
        and sessions[soil] == session and soil.fineGridRegistry == registry
end

-- A first-migration candidate may be fully scanned and registered with the
-- elected career writer before the first ordinary save publishes it. This is
-- preparation status only: callers must not expose the candidate as a live
-- registry until finishAttempt has verified the promoted career bundle.
function S.pendingFirstMigrationRegistry(mission, soil, boundary)
    local session = sessions[soil]
    if mission == nil or mission ~= g_currentMission or g_server == nil or type(soil) ~= "table"
        then return nil, "PENDING_MISSION_SCOPE" end
    if type(boundary) ~= "table" or boundary.mission ~= mission or boundary.closed
        then return nil, "PENDING_BOUNDARY_SCOPE" end
    if session == nil or sessions[soil] ~= session or session.mission ~= mission
        then return nil, "PENDING_SESSION_SCOPE" end
    if session.registry == nil or soil.fineGridRegistry ~= nil
        then return nil, "PENDING_REGISTRY_SCOPE" end
    if session.state == "UNAVAILABLE" or session.state == "COMMITTED"
        then return nil, "PENDING_SESSION_STATE" end
    if type(session.pendingCurrent) ~= "function" then return nil, "PENDING_CURRENT_UNAVAILABLE" end
    local registry = session.registry
    local called, valid, reason = pcall(session.pendingCurrent, boundary)
    if not called then return nil, "PENDING_CURRENT_ERROR" end
    if valid ~= true then
        if type(reason) == "string" and reason:match("^[A-Z_]+$") then
            return nil, reason
        end
        return nil, "PENDING_CURRENT_FALSE"
    end
    if sessions[soil] ~= session or session.registry ~= registry
        then return nil, "PENDING_SESSION_CHANGED_AFTER_READ" end
    if soil.fineGridRegistry ~= nil then return nil, "PENDING_ALREADY_PUBLISHED" end
    if boundary.mission ~= mission or boundary.closed then return nil, "PENDING_BOUNDARY_CHANGED_AFTER_READ" end
    return registry, "PENDING_CURRENT"
end

function S.pinEffectAuthority(mission, soil, registry)
    local session, grid = sessions[soil], SoilFineGrid
    if session == nil or type(session.pinEffectAuthority) ~= "function"
        or not S.isLiveRegistry(mission, soil, registry) then return nil end
    local owner = session.pinEffectAuthority()
    local sidecar = registry.sc
    if owner == nil then return nil end
    return function()
        local hold = grid.holdState(registry)
        return SoilFineGridSave == S and SoilFineGrid == grid and sessions[soil] == session
            and registry.sc == sidecar and sidecar.committed == true and hold ~= nil and not hold.held
            and (session.state == nil or session.state == "COMMITTED") and owner()
    end
end

-- These entry points are for a server daily compiler with its own authority
-- over each cell and day. The mission update does not yet commission one.
local function withDailyAuthority(mission, soil, action)
    local registry = type(soil) == "table" and soil.fineGridRegistry
    if type(registry) ~= "table" or dailyBusy[registry] then return nil, "DAILY_UNAVAILABLE" end
    local grid, sidecar = SoilFineGrid, registry.sc
    local members = grid.membershipVersion(sidecar)
    local mutation = grid.membershipGeneration(sidecar)
    local permission = grid.permissionRevision(registry)
    dailyBusy[registry] = true
    local called, ok, result = pcall(function()
        local scalarCurrent = pinScalarLoad(soil, true)
        if not scalarCurrent() then return nil, "DAILY_AUTHORITY_CHANGED" end
        local _, displayCurrent, displayExact = S.pinDisplayGeneration(mission, soil)
        local owner = S.pinEffectAuthority(mission, soil, registry)
        local function current()
            return owner ~= nil and displayExact ~= nil and displayExact() and owner() and registry.sc == sidecar
                and grid.membershipVersion(sidecar) == members
                and grid.membershipGeneration(sidecar) == mutation
                and grid.permissionRevision(registry) == permission and scalarCurrent()
        end
        if displayCurrent == nil or not current() then return nil, "DAILY_AUTHORITY_CHANGED" end
        return action(registry, dailyPages[registry], current)
    end)
    dailyBusy[registry] = nil
    if called then return ok, result end
    return nil, "DAILY_CALLBACK_FAILED"
end

do
local function dailyHandoverFailure(soil)
    if rawget(soil, "_dailyFieldUnresolved") ~= nil then return "DAILY_FIELD_INTERRUPTION_UNVERIFIED" end
    if rawget(soil, "_legacyDailyNpkIncomplete") ~= nil then return "DAILY_LEGACY_BATCH_UNVERIFIED" end
    if rawget(soil, "_dailyCatchupMissingFrom") ~= nil then return "DAILY_CATCHUP_BACKLOG_UNVERIFIED" end
end

local function dailyClock(mission, soil, day)
    local environment = mission.environment
    local today = type(environment) == "table" and rawget(environment, "currentMonotonicDay")
    local horizon = rawget(soil, "lastUpdateMonotonicDay")
    if not integer(today, 1, MAX_DAY) or day > today
        or (horizon ~= nil and not integer(horizon, 0, today)) then return nil end
    return environment, today, horizon
end

local function queueDailyPage(mission, soil, day, number, last, operationsFor, authorized)
    if not integer(day, 1, MAX_DAY) or not integer(number, 1, MAX_DAY) or type(last) ~= "boolean"
        or type(authorized) ~= "function" then return nil, "DAILY_PAGE_INVALID" end
    return withDailyAuthority(mission, soil, function(registry, previous, current)
        if dailyRuns[registry] ~= nil then return nil, "DAILY_RUN_OWNS_REGISTRY" end
        local handoverFailure = dailyHandoverFailure(soil)
        if handoverFailure ~= nil then return nil, handoverFailure end
        if previous == nil and number ~= 1 or previous ~= nil and
            (previous.next <= #previous.ops or
                not (previous.last and day > previous.day and number == 1
                    or not previous.last and day == previous.day and number == previous.number + 1)) then
            return nil, "DAILY_PAGE_OUT_OF_ORDER"
        end
        local environment, today, horizon = dailyClock(mission, soil, day)
        if environment == nil then return nil, "DAILY_LOGICAL_DAY_UNVERIFIED" end
        local legacyThrough = rawget(soil, "_legacyDailyNpkThrough")
        if previous == nil and soil._fineDailyNpkOwned == true then return nil, "DAILY_FINE_HISTORY_UNVERIFIED" end
        if previous == nil and not integer(legacyThrough, 1, MAX_DAY) then
            return nil, "DAILY_LEGACY_HISTORY_UNVERIFIED"
        end
        local legacy = legacyDaily[soil]
        if legacyThrough == -1 or (integer(legacyThrough, 1, MAX_DAY) and legacyThrough >= day)
            or (legacy ~= nil and legacy.mission == mission and legacy.day >= day) then
            return nil, "DAILY_LEGACY_ALREADY_OWNS_DAY"
        end
        local through = previous and previous.day or legacyThrough
        if number == 1 and day ~= through + 1 then return nil, "DAILY_COLLECTION_DAY_GAP" end
        local operations, compileFailure = operationsFor(registry, current)
        if type(operations) ~= "table" or #operations < 1 or #operations > MAX_DAILY_OPS then
            return nil, compileFailure or "DAILY_PAGE_INVALID"
        end
        if not current() then return nil, "DAILY_AUTHORITY_CHANGED" end
        local ops = {}
        for i, row in pairs(operations) do
            if not integer(i, 1, #operations) or type(row) ~= "table" or dailyCodes[row.layer] == nil
                or not SoilFineGrid.onGrid(registry.geom, row.gx, row.gz)
                or not integer(row.fieldId, 1, MAX_DAY) or not nutrient(row.before) or not nutrient(row.after) then
                return nil, "DAILY_PAGE_INVALID"
            end
            ops[i] = { layer = row.layer, gx = row.gx, gz = row.gz, fieldId = row.fieldId,
                value = row.after, expected = { value = row.before } }
        end
        for i = 1, #operations do
            if ops[i] == nil then return nil, "DAILY_PAGE_INVALID" end
        end
        table.sort(ops, dailyBefore)
        local members = SoilFineGrid.membershipVersion(registry.sc)
        local mutation = SoilFineGrid.membershipGeneration(registry.sc)
        if previous ~= nil and day == previous.day and (members ~= previous.plannedMembership
            or mutation ~= previous.plannedMutation
            or not dailyBefore(previous.ops[#previous.ops], ops[1])) then
            return nil, "DAILY_PAGE_OUT_OF_ORDER"
        end
        local page = { day = day, number = number, next = 1, last = last, ops = ops,
            plannedMembership = members, plannedMutation = mutation }
        page = decodeDaily(registry, encodeDaily(page, registry.sc.generation, members, mutation))
        if page == nil then return nil, "DAILY_PAGE_INVALID" end
        for _, op in ipairs(page.ops) do
            if authorized(day, op.fieldId, op.gx, op.gz) ~= true or not current() then
                return nil, "DAILY_CELL_UNAUTHORIZED"
            end
        end
        local actualEnvironment, actualDay, actualHorizon = dailyClock(mission, soil, day)
        if actualEnvironment ~= environment or actualDay ~= today or actualHorizon ~= horizon
            or rawget(soil, "_legacyDailyNpkThrough") ~= legacyThrough then
            return nil, "DAILY_LOGICAL_DAY_CHANGED"
        end
        handoverFailure = dailyHandoverFailure(soil)
        if handoverFailure ~= nil then return nil, handoverFailure end
        if not SoilFineGrid.reserveCareerBytes(registry, page.bytes) then
            return nil, "DAILY_BUNDLE_OVER_BUDGET"
        end
        soil._fineDailyNpkOwned = true
        dailyPages[registry] = page
        return true
    end)
end

local function compileDailyCell(registry, cell, deltas, operations)
    local grid = SoilFineGrid
    for layer, delta in pairs(deltas) do
        if dailyCodes[layer] == nil or not dailyDelta(delta) then return nil, "DAILY_DELTA_INVALID" end
        if delta ~= 0 then
            local store = registry.stores[layer]
            local before = grid.get(store, cell.gx, cell.gz)
            if not nutrient(before) or not grid.isMeasured(store, cell.gx, cell.gz) then
                return nil, "DAILY_CELL_UNMEASURED"
            end
            local after = math.max(0, math.min(100, before + delta))
            if after ~= before then
                operations[#operations + 1] = { layer = layer, fieldId = cell.fieldId,
                    gx = cell.gx, gz = cell.gz, before = before, after = after }
            end
        end
    end
    return true
end

function S.queueDailyPage(mission, soil, day, number, last, operations, authorized)
    return queueDailyPage(mission, soil, day, number, last, function() return operations end, authorized)
end

-- Compile measured N/P/K for a bounded set of cells using the scheduler's
-- fixed field deltas for the day. This neither samples the legacy raster nor
-- turns an inherited coarse value into a new measurement.
function S.queueDailyNutrientCells(mission, soil, day, number, last, cells, fieldDeltas, authorized)
    if type(cells) ~= "table" or type(fieldDeltas) ~= "table" or #cells == 0 or #cells * 3 > MAX_DAILY_OPS then
        return nil, "DAILY_CELLS_INVALID"
    end
    return queueDailyPage(mission, soil, day, number, last, function(registry, current)
        local grid, operations, seen, requested = SoilFineGrid, {}, {}, {}
        local membership = registry.stores[registry.layers[1]]
        for i, cell in pairs(cells) do
            if not integer(i, 1, #cells) or type(cell) ~= "table"
                or not grid.onGrid(registry.geom, cell.gx, cell.gz)
                or not integer(cell.fieldId, 1, MAX_DAY) then return nil, "DAILY_CELLS_INVALID" end
            local key = cell.gz * registry.geom.dim + cell.gx
            if seen[key] then return nil, "DAILY_CELLS_INVALID" end
            seen[key] = true
            requested[i] = { gx = cell.gx, gz = cell.gz, fieldId = cell.fieldId }
        end
        for i = 1, #cells do
            local cell = requested[i]
            if cell == nil then return nil, "DAILY_CELLS_INVALID" end
            if authorized(day, cell.fieldId, cell.gx, cell.gz) ~= true or not current() then
                return nil, "DAILY_CELL_UNAUTHORIZED"
            end
        end
        for _, cell in ipairs(requested) do
            local deltas = fieldDeltas[cell.fieldId]
            if type(deltas) ~= "table" or grid.membershipOf(membership, cell.gx, cell.gz) ~= cell.fieldId then
                return nil, "DAILY_CELL_SCOPE_CHANGED"
            end
            local compiled, why = compileDailyCell(registry, cell, deltas, operations)
            if not compiled then return nil, why end
        end
        if #operations == 0 then return nil, "DAILY_NO_EFFECT" end
        return operations
    end, authorized)
end

local function beginDailyRun(mission, soil, day, fieldDeltas, repeats, producer)
    local collection = producer ~= nil
    if not integer(day, collection and 1 or 0, MAX_DAY) or type(fieldDeltas) ~= "table" then
        return nil, "DAILY_INPUT_INVALID"
    end
    if repeats == nil then repeats = 1 end
    if not integer(repeats, 1, day + (collection and 0 or 1)) then return nil, "DAILY_INPUT_INVALID" end
    local firstDay = day - repeats + 1
    return withDailyAuthority(mission, soil, function(registry, previousPage, current)
        local handoverFailure = dailyHandoverFailure(soil)
        if handoverFailure ~= nil then return nil, handoverFailure end
        local environment, today, horizon = dailyClock(mission, soil, day)
        if environment == nil or (collection and day ~= today) then
            return nil, "DAILY_LOGICAL_DAY_UNVERIFIED"
        end
        local legacyThrough = rawget(soil, "_legacyDailyNpkThrough")
        local fieldData = collection and soil.fieldData
        local previous = dailyRuns[registry]
        if soil._fineDailyNpkOwned == true and previous == nil and previousPage == nil then
            return nil, "DAILY_FINE_HISTORY_UNVERIFIED"
        end
        local count = SoilFineGrid.cellCount(registry.geom)
        if previous ~= nil and (previous.frontier ~= count or firstDay <= previous.day)
            or previousPage ~= nil and (not previousPage.last or previousPage.next <= #previousPage.ops
                or firstDay <= previousPage.day) then return nil, "DAILY_RUN_OUT_OF_ORDER" end
        local membership = SoilFineGrid.membershipVersion(registry.sc)
        local mutation = SoilFineGrid.membershipGeneration(registry.sc)
        local permission = SoilFineGrid.permissionRevision(registry)
        local run = { day = day, firstDay = firstDay, frontier = 0, fields = {}, deltas = {},
            collection = collection, collecting = collection, effectBound = collection,
            plannedMembership = membership, plannedMutation = mutation, plannedPermission = permission }
        for id, deltas in pairs(fieldDeltas) do
            if not integer(id, 1, MAX_DAY) or #run.fields == MAX_DAILY_FIELDS then
                return nil, "DAILY_INPUT_INVALID"
            end
            local row = false
            if not collection then
                if type(deltas) ~= "table" then return nil, "DAILY_INPUT_INVALID" end
                row = { nitrogen = 0, phosphorus = 0, potassium = 0 }
                for layer, delta in pairs(deltas) do
                    if dailyCodes[layer] == nil or not dailyDelta(delta) then return nil, "DAILY_DELTA_INVALID" end
                    row[layer] = delta
                end
            end
            run.fields[#run.fields + 1], run.deltas[id] = id, row
        end
        table.sort(run.fields)
        run = decodeDailyRun(registry, encodeDailyRun(run, registry.sc.generation, membership, mutation, permission))
        if run == nil then return nil, "DAILY_INPUT_INVALID" end
        if not current() then return nil, "DAILY_AUTHORITY_CHANGED" end
        local actualEnvironment, actualDay, actualHorizon = dailyClock(mission, soil, day)
        if actualEnvironment ~= environment or actualDay ~= today or actualHorizon ~= horizon
            or rawget(soil, "_legacyDailyNpkThrough") ~= legacyThrough then
            return nil, "DAILY_LOGICAL_DAY_CHANGED"
        end
        handoverFailure = dailyHandoverFailure(soil)
        if handoverFailure ~= nil then return nil, handoverFailure end
        if collection then
            if soil.fieldData ~= fieldData then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
            for id, field in pairs(fieldDeltas) do
                if rawget(fieldData, id) ~= field then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
            end
            run.roster, run.fieldData, run.producer = fieldDeltas, fieldData, producer
        end
        local legacy = legacyDaily[soil]
        if legacyThrough == -1 then return nil, "DAILY_LEGACY_CLOCK_UNVERIFIED" end
        if previous == nil and previousPage == nil and not integer(legacyThrough, 1, MAX_DAY) then
            return nil, "DAILY_LEGACY_HISTORY_UNVERIFIED"
        end
        if (legacy ~= nil and legacy.mission == mission and legacy.day >= firstDay)
            or (integer(legacyThrough, 1, MAX_DAY) and legacyThrough >= firstDay) then
            return nil, "DAILY_LEGACY_ALREADY_OWNS_DAY"
        end
        local through = previous and previous.day or previousPage and previousPage.day or legacyThrough
        if not integer(through, 1, MAX_DAY) or firstDay ~= through + 1 then
            return nil, "DAILY_COLLECTION_DAY_GAP"
        end
        if not SoilFineGrid.reserveCareerBytes(registry, run.bytes) then return nil, "DAILY_BUNDLE_OVER_BUDGET" end
        soil._fineDailyNpkOwned = true
        dailyPages[registry], dailyRuns[registry] = nil, run
        return true
    end)
end

-- A producer with complete, previously captured inputs can commit a run in
-- one step. The collector below keeps an unfinished roster separately.
function S.beginDailyNutrientRun(mission, soil, day, fieldDeltas, repeats)
    return beginDailyRun(mission, soil, day, fieldDeltas, repeats)
end

-- Reserve a declared ordered roster before collecting any rows. A saved
-- collector owns the logical day but cannot advance the nutrient frontier.
function S.beginDailyNutrientCollection(mission, soil, day, fields, repeats, producer)
    local fieldData = type(soil) == "table" and soil.fieldData
    if type(fields) ~= "table" or type(fieldData) ~= "table" or #fields > MAX_DAILY_FIELDS
        or type(producer) ~= "function" then
        return nil, "DAILY_INPUT_INVALID"
    end
    local roster, count, previous = {}, 0, 0
    for i, id in pairs(fields) do
        if not integer(i, 1, #fields) or not integer(id, 1, MAX_DAY)
            or type(fieldData[id]) ~= "table" then return nil, "DAILY_INPUT_INVALID" end
        count = count + 1
    end
    if count ~= #fields then return nil, "DAILY_INPUT_INVALID" end
    for _, id in ipairs(fields) do
        if id <= previous then return nil, "DAILY_INPUT_INVALID" end
        roster[id], previous = fieldData[id], id
    end
    return beginDailyRun(mission, soil, day, roster, repeats, producer)
end

local function updateDailyCollection(mission, soil, day, accept)
    return withDailyAuthority(mission, soil, function(registry, _, current)
        local grid, run = SoilFineGrid, dailyRuns[registry]
        if run == nil or not run.collecting or run.day ~= day then return nil, "DAILY_COLLECTION_UNAVAILABLE" end
        if run.interrupted then return nil, "DAILY_COLLECTION_INTERRUPTED" end
        if not run.effectBound then return nil, "DAILY_COLLECTION_FORMAT_UNVERIFIED" end
        if grid.membershipVersion(registry.sc) ~= run.plannedMembership
            or grid.membershipGeneration(registry.sc) ~= run.plannedMutation then
            return nil, "DAILY_BUNDLE_SCOPE_CHANGED"
        end
        if grid.permissionRevision(registry) ~= run.plannedPermission then return nil, "DAILY_OWNERSHIP_CHANGED" end
        if not current() or rawget(soil, "_fineDailyNpkOwned") ~= true then
            return nil, "DAILY_AUTHORITY_CHANGED"
        end
        local _, today = dailyClock(mission, soil, day)
        if today ~= day then
            return nil, "DAILY_LOGICAL_DAY_CHANGED"
        end
        if not grid.canAdvanceCareerMetadata(registry, run.bytes) then return nil, "DAILY_BUNDLE_OVER_BUDGET" end
        if run.roster == nil then return nil, "DAILY_COLLECTION_SCALAR_CHECKPOINT_UNVERIFIED" end
        if not currentDailyRoster(run, soil) then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
        return accept(run, current)
    end)
end

-- The owned producer supplies a single field step. Snapshot the actual field
-- before calling it. If an effect could have landed, the interrupted row is
-- saved as evidence and cannot be silently replayed or sealed.
function S.collectDailyNutrientField(mission, soil, day, id, field)
    if type(field) ~= "table" then return nil, "DAILY_INPUT_INVALID" end
    return updateDailyCollection(mission, soil, day, function(run, current)
        local fields = soil.fieldData
        if id ~= run.fields[run.collected + 1] or type(fields) ~= "table" or rawget(fields, id) ~= field then
            return nil, "DAILY_COLLECTION_FIELD_CHANGED"
        end
        local before = {}
        for _, layer in pairs(dailyLayers) do
            local value = rawget(field, layer)
            if not nutrient(value) then return nil, "DAILY_INPUT_INVALID" end
            before[layer] = value
        end
        local environment, _, horizon = dailyClock(mission, soil, day)
        local legacyThrough = rawget(soil, "_legacyDailyNpkThrough")
        run.interrupted = true
        local called, settled = pcall(run.producer, id, field, day, run.day - run.firstDay + 1)
        if not called or settled ~= true then return nil, "DAILY_COLLECTION_INTERRUPTED" end
        if not current() then return nil, "DAILY_COLLECTION_INTERRUPTED" end
        local actualEnvironment, today, actualHorizon = dailyClock(mission, soil, day)
        if actualEnvironment ~= environment or today ~= day or actualHorizon ~= horizon
            or rawget(soil, "_legacyDailyNpkThrough") ~= legacyThrough or rawget(soil, "_fineDailyNpkOwned") ~= true
            or not currentDailyRoster(run, soil) then
            return nil, "DAILY_COLLECTION_INTERRUPTED"
        end
        local row = {}
        for _, layer in pairs(dailyLayers) do
            local value = rawget(field, layer)
            if not nutrient(value) then return nil, "DAILY_COLLECTION_INTERRUPTED" end
            row[layer] = value - before[layer]
        end
        run.collected = run.collected + 1
        run.deltas[id] = row
        run.interrupted = false
        return true
    end)
end

function S.sealDailyNutrientCollection(mission, soil, day)
    return updateDailyCollection(mission, soil, day, function(run)
        if run.collected ~= #run.fields then return nil, "DAILY_COLLECTION_INCOMPLETE" end
        run.collecting = false
        return true
    end)
end

-- Advance the pinned day across a bounded portion of the actual stored mask.
-- A committed frontier includes inspected empty positions as well as effects.
function S.advanceDailyNutrientRun(mission, soil, authorized)
    if type(authorized) ~= "function" then return nil, "DAILY_STEP_INVALID" end
    return withDailyAuthority(mission, soil, function(registry, _, current)
        local grid, run = SoilFineGrid, dailyRuns[registry]
        if run == nil or run.frontier == grid.cellCount(registry.geom) then return nil, "DAILY_NO_PENDING_WORK" end
        if run.interrupted then return nil, "DAILY_COLLECTION_INTERRUPTED" end
        if run.collecting then return nil, "DAILY_COLLECTION_INCOMPLETE" end
        local function rosterCurrent()
            return run.roster == nil or currentDailyRoster(run, soil)
        end
        if not rosterCurrent() then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
        local environment, today, horizon = dailyClock(mission, soil, run.day)
        if environment == nil then return nil, "DAILY_LOGICAL_DAY_UNVERIFIED" end
        if grid.membershipVersion(registry.sc) ~= run.plannedMembership
            or grid.membershipGeneration(registry.sc) ~= run.plannedMutation then
            return nil, "DAILY_BUNDLE_SCOPE_CHANGED"
        end
        if grid.permissionRevision(registry) ~= run.plannedPermission then return nil, "DAILY_OWNERSHIP_CHANGED" end
        local cells, frontier = grid.scanMembershipCells(registry, run.frontier, DAY_STEP_PROBES, DAY_STEP_CELLS)
        if cells == nil then return nil, "DAILY_TRAVERSAL_UNAVAILABLE" end
        local compiled = {}
        for _, cell in ipairs(cells) do
            if authorized(run.day, cell.fieldId, cell.gx, cell.gz) ~= true or not current() then
                return nil, "DAILY_CELL_UNAUTHORIZED"
            end
            if not rosterCurrent() then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
        end
        for _, cell in ipairs(cells) do
            local deltas = run.deltas[cell.fieldId]
            if deltas == nil then return nil, "DAILY_FIELD_INPUT_UNAVAILABLE" end
            local ok, why = compileDailyCell(registry, cell, deltas, compiled)
            if not ok then return nil, why end
        end
        if not current() then return nil, "DAILY_AUTHORITY_CHANGED" end
        local actualEnvironment, actualDay, actualHorizon = dailyClock(mission, soil, run.day)
        if actualEnvironment ~= environment or actualDay ~= today or actualHorizon ~= horizon then
            return nil, "DAILY_LOGICAL_DAY_CHANGED"
        end
        if grid.careerReservedBytes(registry) ~= run.bytes then return nil, "DAILY_BUNDLE_OVER_BUDGET" end
        if not rosterCurrent() then return nil, "DAILY_COLLECTION_FIELD_CHANGED" end
        if #compiled == 0 then
            if not grid.canAdvanceCareerMetadata(registry, run.bytes) then return nil, "DAILY_BUNDLE_OVER_BUDGET" end
        else
            local ops = {}
            for i, row in ipairs(compiled) do
                ops[i] = { kind = "value", layer = row.layer, gx = row.gx, gz = row.gz, fieldId = row.fieldId,
                    value = row.after, expected = { owner = row.fieldId, value = row.before } }
            end
            local applied, why = grid.applyBatch(registry, ops)
            if not applied then return nil, why end
        end
        run.frontier = frontier
        return true, #compiled
    end)
end

end

-- The ordinary daily N/P/K writer calls this before touching its value maps.
-- A restored fine run still owns the daily route while held or complete. The
-- first cutover also needs proof of legacy ownership through the prior save.
local function legacyProbeFor(mission, soil, server, info, path)
    local index = info.savegameIndex
    local probe = legacyDailyProbe[soil]
    if probe == nil or probe.server ~= server or probe.mission ~= mission
        or probe.info ~= info or probe.path ~= path or probe.index ~= index then
        probe = { server = server, mission = mission, info = info, path = path, index = index }
        legacyDailyProbe[soil] = probe
    end
    return probe
end

local function legacyDailyPairAbsent(mission, soil)
    local server, info = g_server, mission.missionInfo
    local path = type(info) == "table" and normalPath(info.savegameDirectory)
    if sessions[soil] ~= nil then return false end
    local owner = SoilNativeSave and SoilNativeSave.current
    local boot = legacyBoot[soil]
    if path == nil and type(boot) == "table" and boot.fresh == true and info.savegameDirectory == nil
        and info.isValid == false and type(boot.freshCurrent) == "function" and boot.freshCurrent() == true then
        path = boot.directory
    end
    if type(path) ~= "string" or path == "" or sessions[soil] ~= nil then return false end
    if type(owner) ~= "table" or owner.attempt ~= nil or boot == nil or boot.boundary ~= owner
        or boot.winner == nil or not boot.scope() then
        return false
    end
    local probe = legacyProbeFor(mission, soil, server, info, path)
    if probe.busy or probe.present then return false end
    probe.busy = true
    local payload, seal = S.fineSidecarPresence(path)
    probe.busy = false
    local pathCurrent = normalPath(info.savegameDirectory) == path
        or boot.fresh == true and info.savegameDirectory == nil and info.isValid == false
            and type(boot.freshCurrent) == "function" and boot.freshCurrent() == true
    if g_server ~= server or g_currentMission ~= mission or mission.missionInfo ~= info
        or not pathCurrent or info.savegameIndex ~= probe.index
        or soil.fineGridRegistry ~= nil or sessions[soil] ~= nil or legacyDailyProbe[soil] ~= probe
        or boot.boundary ~= owner or not boot.scope() then return false end
    if payload == true or seal == true then probe.present = true end
    return payload == false and seal == false
end

-- Parcel genesis must remain on the legacy side of the same cutover as
-- ordinary nutrient writers. A pending grid may exist before publication.
function S.canDiscoverLegacyParcel(mission, soil)
    if type(soil) ~= "table" or mission == nil or mission ~= g_currentMission or g_server == nil then return false end
    local function noPendingGrid()
        return soil.fineGridRegistry == nil and sessions[soil] == nil and migrations[soil] == nil
            and organicUpgrades[soil] == nil and soil._fineDailyNpkOwned ~= true
    end
    return noPendingGrid() and legacyDailyPairAbsent(mission, soil) and noPendingGrid()
end

-- FieldSentry's contract reconciliation changes only legacy field averages.
-- A held or detached fine generation cannot be reconciled with that estimate.
function S.canDrainLegacyField(mission, soil, fieldId, field)
    local server, manager = g_server, g_SoilFertilityManager
    if server == nil or mission == nil or g_currentMission ~= mission or type(manager) ~= "table"
        or rawget(manager, "soilSystem") ~= soil or type(soil) ~= "table" or type(field) ~= "table" then return false end
    local fields, info = rawget(soil, "fieldData"), rawget(mission, "missionInfo")
    if type(fields) ~= "table" or rawget(fields, fieldId) ~= field or type(info) ~= "table" then return false end
    local native, boot = SoilNativeSave, legacyBoot[soil]
    local owner = native and rawget(native, "current")
    if type(owner) ~= "table" or boot == nil or boot.boundary ~= owner or boot.winner == nil then return false end
    local attempt, mode, identity = owner.nextAttemptId, owner.mode, owner.careerIdentity
    local slot, directory, stockGuard = info.savegameIndex, info.savegameDirectory, rawget(mission, "stockGuard")
    local snapshot = rawget(manager, "scalarSnapshot")
    local snapshotState = type(snapshot) == "table" and rawget(snapshot, "state")
    local scalarCurrent, directScalar = pinScalarLoad(soil, true)
    return scalarCurrent() and S.canDiscoverLegacyParcel(mission, soil)
        and SoilFineGridSave == S and g_server == server and g_currentMission == mission and SoilNativeSave == native
        and rawget(native, "current") == owner and rawget(owner, "attempt") == nil and not rawget(owner, "closed")
        and rawget(owner, "nextAttemptId") == attempt and rawget(owner, "mode") == mode
        and rawget(owner, "careerIdentity") == identity and rawget(mission, "missionInfo") == info
        and rawget(info, "savegameIndex") == slot and rawget(info, "savegameDirectory") == directory
        and rawget(mission, "stockGuard") == stockGuard and legacyBoot[soil] == boot
        and rawget(manager, "scalarSnapshot") == snapshot
        and (type(snapshot) ~= "table" or rawget(snapshot, "state") == snapshotState)
        and rawget(soil, "fieldData") == fields and rawget(fields, fieldId) == field and directScalar()
end

function S.noteDailyBootOwnership(mission, soil, farmland)
    if mission ~= nil and g_currentMission == mission and g_server ~= nil
        and type(soil) == "table" and soil.fineGridRegistry == nil
        and integer(farmland, 1, MAX_DAY) then
        bootOwnership[soil] = { mission = mission, server = g_server, farmland = farmland }
    end
end

-- A transient scalar hold delays an ordinary field before it invokes its processor.
-- Known fine ownership leaves independent ordinary duties eligible.
function S.legacyDailyWaitingForScalar(mission, soil)
    if type(soil) ~= "table" or mission == nil or g_currentMission ~= mission or g_server == nil then return false end
    local registry = soil.fineGridRegistry
    return soil._fineDailyNpkOwned ~= true and dailyRuns[registry] == nil and dailyPages[registry] == nil
        and not pinScalarLoad(soil, true)()
end

do
-- A legacy field row is keyed by its farmland ID. Only a directly
-- identified parcel and its current owner can qualify for local carry.
local function pinLegacyCarryParcel(grid, registry, soil, id, field)
    if type(grid) ~= "table" or type(grid.pinParcelPermission) ~= "function"
        or not integer(id, 1, MAX_DAY) or type(field) ~= "table" then return nil end
    local land, records = g_farmlandManager, soil.fieldData
    if type(land) ~= "table" or type(records) ~= "table" or rawget(records, id) ~= field then return nil end
    local parcels, mapping = rawget(land, "farmlands"), rawget(land, "farmlandMapping")
    if type(parcels) ~= "table" or type(mapping) ~= "table" then return nil end
    local parcel, farm = rawget(parcels, id), rawget(mapping, id)
    local maxOwner = FarmlandManager and FarmlandManager.NOT_BUYABLE_FARM_ID or 255
    if type(parcel) ~= "table" or rawget(parcel, "id") ~= id or not integer(maxOwner, 2, MAX_DAY)
        or not integer(farm, 1, maxOwner - 1) then return nil end
    local pin = grid.pinParcelPermission
    local currentPermission = pin(registry, id)
    if type(currentPermission) ~= "function" then return nil end
    return function()
        return SoilFineGrid == grid and grid.pinParcelPermission == pin and g_farmlandManager == land
            and rawget(land, "farmlands") == parcels and rawget(land, "farmlandMapping") == mapping
            and rawget(parcels, id) == parcel and rawget(parcel, "id") == id and rawget(mapping, id) == farm
            and soil.fieldData == records and rawget(records, id) == field and currentPermission()
    end
end

function S.claimLegacyDailyNutrients(mission, soil, day, monotonicDay, sameOwnership, fieldId, field)
    if type(soil) ~= "table" or mission == nil or mission ~= g_currentMission or g_server == nil then return true end
    if soil._fineDailyNpkOwned == true then return false end
    local server, native, info = g_server, SoilNativeSave, mission.missionInfo
    local owner = native and native.current
    local mode, careerIdentity, attemptId
    if type(owner) == "table" then mode, careerIdentity, attemptId = owner.mode, owner.careerIdentity, owner.nextAttemptId end
    local slot, directory = info and info.savegameIndex, info and normalPath(info.savegameDirectory)
    local session, registry = sessions[soil], soil.fineGridRegistry
    local scalarCurrent = pinScalarLoad(soil, true)
    if not scalarCurrent() then return false, "DAILY_SCALAR_WAITING" end
    if sameOwnership ~= nil and not sameOwnership() then return false end
    if monotonicDay == nil and mission.environment ~= nil then
        monotonicDay = mission.environment.currentMonotonicDay
    end
    local grid = SoilFineGrid
    local sidecar = registry and registry.sc
    local geom, stores = registry and registry.geom, registry and registry.stores
    if registry ~= nil and (type(geom) ~= "table" or type(stores) ~= "table") then return false end
    local nitrogen, phosphorus, potassium
    if stores ~= nil then nitrogen, phosphorus, potassium = stores.nitrogen, stores.phosphorus, stores.potassium end
    local parcelCurrent = registry ~= nil and pinLegacyCarryParcel(grid, registry, soil, fieldId, field)
    local allowed, exactDisplay, displayScope
    if registry == nil then
        allowed = legacyDailyPairAbsent(mission, soil)
    else
        local scope, _, exact = S.pinDisplayGeneration(mission, soil)
        allowed, exactDisplay, displayScope = scope ~= nil, exact, scope
    end
    if not scalarCurrent() then return false, "DAILY_SCALAR_WAITING" end
    if not allowed then return false end
    -- Earned sub-step carry may cross a verified save. Its original field
    -- and ownership scope must still match a fresh legacy claim before use.
    local function sameCareerSite()
        return (sameOwnership == nil or sameOwnership())
            and g_server == server and g_currentMission == mission and SoilFineGridSave == S
            and type(owner) == "table" and not owner.closed and owner.attempt == nil
            and SoilNativeSave == native and native.current == owner and owner.mission == mission
            and owner.mode == mode and owner.careerIdentity == careerIdentity
            and info ~= nil and mission.missionInfo == info and info.savegameIndex == slot
            and directory ~= nil and normalPath(info.savegameDirectory) == directory
            and soil.fineGridRegistry == registry and sessions[soil] == session
            and rawget(soil, "_fineDailyNpkOwned") ~= true
            and dailyRuns[registry] == nil and dailyPages[registry] == nil
    end
    local function sameMembership()
        return SoilFineGrid == grid and registry.sc == sidecar and registry.geom == geom and registry.stores == stores
            and geom.fingerprint == displayScope.geometry and geom.dim == displayScope.dim
            and stores.nitrogen == nitrogen and stores.phosphorus == phosphorus and stores.potassium == potassium
            and grid.membershipVersion(sidecar) == displayScope.membership
            and grid.membershipGeneration(sidecar) == displayScope.mutation
    end
    local function sameSite()
        return sameCareerSite() and (registry == nil or sameMembership()
            and grid.permissionRevision(registry) == displayScope.permission
            and (parcelCurrent == nil or parcelCurrent()))
    end
    -- A previous day's remainder can use a local parcel witness only after a
    -- fresh, registry-wide claim authorizes today's actual writes.
    local carryLoad = pinScalarLoad(soil)
    local carryRetired = false
    local function sameCarry()
        if carryRetired then return false end
        if not carryLoad() or not sameCareerSite() then
            carryRetired = true
        elseif registry ~= nil then
            carryRetired = not sameMembership()
                or (parcelCurrent ~= nil and not parcelCurrent())
                or (parcelCurrent == nil and grid.permissionRevision(registry) ~= displayScope.permission)
        end
        return not carryRetired
    end
    local retired = false
    local function current()
        if retired then return false end
        retired = not (scalarCurrent() and (exactDisplay == nil or exactDisplay())
            and sameSite() and owner.nextAttemptId == attemptId)
        return not retired
    end
    if not current() then return false, not scalarCurrent() and "DAILY_SCALAR_WAITING" or nil end
    if integer(monotonicDay, 1, MAX_DAY) then
        local through = soil._legacyDailyNpkThrough
        if integer(through, 1, MAX_DAY) and monotonicDay < through then
            soil._legacyDailyNpkThrough = -1
        elseif through ~= -1 then
            soil._legacyDailyNpkThrough = monotonicDay
        end
        day = monotonicDay
    elseif monotonicDay == false then
        soil._legacyDailyNpkThrough = -1
    elseif not integer(day, 0, MAX_DAY) then
        return true, current, sameCarry
    end
    if not integer(day, 0, MAX_DAY) then return true, current, sameCarry end
    local previous = legacyDaily[soil]
    if previous == nil or previous.mission ~= mission or previous.day < day then
        legacyDaily[soil] = { mission = mission, day = day }
    end
    return true, current, sameCarry
end
end

-- Observe the ordinary field simulation at its actual daily dispatch. The
-- result describes the computed inputs and the writer that already owned them.
-- It is never itself a grant to repeat that day on the fine grid.
function S.openDailyInputObservation(mission, soil, day, fields, members, repeats)
    if type(soil) ~= "table" then return nil end
    observedDaily[soil] = nil
    if type(soil.fieldData) ~= "table" or not integer(day, 1, MAX_DAY) or not integer(repeats, 1, MAX_DAY)
        or type(fields) ~= "table" or type(members) ~= "table" or #fields > MAX_DAILY_FIELDS then return nil end
    local scope, _, exact = S.pinDisplayGeneration(mission, soil)
    if scope == nil then return nil end
    local roster = {}
    for i, id in pairs(fields) do
        if not integer(i, 1, #fields) or not integer(id, 1, MAX_DAY)
            or roster[id] ~= nil or type(members[id]) ~= "table" then return nil end
        roster[id] = members[id]
    end
    for i = 1, #fields do
        if roster[fields[i]] == nil then return nil end
    end
    local fieldData, expected = soil.fieldData, #fields
    local row = { mission = mission, day = day, repeats = repeats, count = 0, fields = {}, state = "CAPTURING" }
    observedDaily[soil] = row
    local function current()
        return observedDaily[soil] == row and soil.fieldData == fieldData and exact()
    end
    row.current = current
    local function refuse()
        row.state = "REFUSED"
        row.fields = nil
        return false
    end
    return {
        record = function(id, field, before, deltas, legacy)
            if row.state ~= "CAPTURING" then return false end
            if type(before) ~= "table" or type(deltas) ~= "table" or type(legacy) ~= "boolean"
                or not current() or roster[id] == nil or roster[id] ~= field or fieldData[id] ~= field
                or members[id] ~= field or row.fields[id] ~= nil
                or (row.legacy ~= nil and row.legacy ~= legacy) then return refuse() end
            local copy = {}
            for _, layer in pairs(dailyLayers) do
                local from, to = before[layer], field[layer]
                if not nutrient(from) or not nutrient(to) or (deltas[layer] or 0) ~= to - from then
                    return refuse()
                end
                if from ~= to then copy[layer] = to - from end
            end
            row.legacy, row.fields[id], row.count = legacy, copy, row.count + 1
            return true
        end,
        finish = function()
            if row.state ~= "CAPTURING" then return false end
            if not current() or row.count ~= expected then return refuse() end
            for id, field in pairs(roster) do
                if members[id] ~= field or fieldData[id] ~= field then return refuse() end
            end
            row.state = "COMPLETE"
            return true
        end,
        discard = refuse,
    }
end

function S.dailyInputObservation(mission, soil, day)
    local row = observedDaily[soil]
    if row == nil or row.mission ~= mission or row.day ~= day or row.state ~= "COMPLETE"
        or not row.current() then return nil end
    local fields = {}
    for id, deltas in pairs(row.fields) do
        local copy = {}
        for layer, delta in pairs(deltas) do copy[layer] = delta end
        fields[id] = copy
    end
    return fields, row.legacy, row.repeats
end

function S.advanceDailyPage(mission, soil, limit, authorized)
    if not integer(limit, 1, MAX_DAILY_STEP) or type(authorized) ~= "function" then
        return nil, "DAILY_STEP_INVALID"
    end
    return withDailyAuthority(mission, soil, function(registry, page, current)
        if page == nil or page.next > #page.ops then return nil, "DAILY_NO_PENDING_WORK" end
        if SoilFineGrid.membershipVersion(registry.sc) ~= page.plannedMembership
            or SoilFineGrid.membershipGeneration(registry.sc) ~= page.plannedMutation then
            return nil, "DAILY_BUNDLE_SCOPE_CHANGED"
        end
        local ops = {}
        local stop = math.min(#page.ops, page.next + limit - 1)
        for i = page.next, stop do
            local op = page.ops[i]
            if authorized(page.day, op.fieldId, op.gx, op.gz) ~= true or not current() then
                return nil, "DAILY_CELL_UNAUTHORIZED"
            end
            ops[#ops + 1] = op
        end
        if SoilFineGrid.careerReservedBytes(registry) ~= page.bytes then
            return nil, "DAILY_BUNDLE_OVER_BUDGET"
        end
        local applied, reason = SoilFineGrid.applyBatch(registry, ops)
        if not applied then return nil, reason end
        page.next = stop + 1
        return true, #ops
    end)
end

function S.dailyProgress(mission, soil)
    local scope = S.pinDisplayGeneration(mission, soil)
    if scope == nil then return nil, "DAILY_AUTHORITY_CHANGED" end
    local registry = soil.fineGridRegistry
    local run = dailyRuns[registry]
    if run ~= nil then
        local total = SoilFineGrid.cellCount(registry.geom)
        local state = "PENDING"
        if run.frontier == total then state = "DAY_COMPLETE"
        elseif run.plannedMembership ~= scope.membership or run.plannedMutation ~= scope.mutation then
            state = "MEMBERSHIP_CHANGED"
        elseif run.plannedPermission ~= scope.permission then
            state = "OWNERSHIP_CHANGED"
        elseif run.interrupted then
            state = "COLLECTION_INTERRUPTED"
        elseif run.collecting and run.roster == nil then
            state = "SCALAR_CHECKPOINT_UNVERIFIED"
        elseif run.collecting then
            state = "COLLECTING"
        end
        return { day = run.day, firstDay = run.firstDay, frontier = run.frontier, total = total, state = state,
            collectedFields = run.collection and run.collected or nil,
            nextField = run.collecting and run.fields[run.collected + 1] or nil }
    end
    local page = dailyPages[registry]
    if page == nil then return nil, "DAILY_NO_PENDING_WORK" end
    local state = "PENDING"
    if page.next > #page.ops then
        state = page.last and "DAY_COMPLETE" or "PAGE_COMPLETE"
    elseif page.plannedMembership ~= scope.membership or page.plannedMutation ~= scope.mutation then
        state = "MEMBERSHIP_CHANGED"
    end
    return { day = page.day, number = page.number, applied = page.next - 1, total = #page.ops, state = state }
end

-- Shared version metadata for a display window. The subscription owner still
-- has to authorize every disclosed row for its actual recipient.
function S.pinDisplayGeneration(mission, soil)
    local native, grid, server = SoilNativeSave, SoilFineGrid, g_server
    local boundary = native and native.current
    local session = type(soil) == "table" and sessions[soil]
    local registry = session and session.registry
    if type(boundary) ~= "table" or boundary.mission ~= mission or server == nil
        or type(registry) ~= "table" or soil.fineGridRegistry ~= registry then return nil end
    local career = mission.missionInfo
    local path = career and normalPath(career.savegameDirectory)
    local identity, index = boundary.careerIdentity, career and career.savegameIndex
    local identityInfo, identityIndex, identityPath
    if identity ~= nil then
        if type(identity) ~= "table" then return nil end
        identityInfo, identityIndex, identityPath = identity.info, identity.index, identity.directory
        if identityInfo ~= career or identityIndex ~= index or normalPath(identityPath) ~= path then return nil end
    end
    local geom, sidecar, stores = registry.geom, registry.sc, registry.stores
    local generation, geometry, dim = sidecar.generation, geom.fingerprint, geom.dim
    local permission, membership = grid.permissionRevision(registry), grid.membershipVersion(sidecar)
    local mutation = grid.membershipGeneration(sidecar)
    local mode, attemptId, stock = boundary.mode, boundary.nextAttemptId, mission.stockGuard
    local participants, joined = boundary.participants, boundary.joined
    local joinedOwner = joined and joined[PARTICIPANT]
    local owns = S.isLiveRegistry
    local retired = false
    local function exact()
        return path ~= nil and permission ~= nil and membership ~= nil and mutation ~= nil
            and g_server == server and g_currentMission == mission and mission.missionInfo == career
            and career.savegameIndex == index and boundary.careerIdentity == identity
            and (identity == nil or identity.info == identityInfo and identity.index == identityIndex
                and identity.directory == identityPath)
            and normalPath(career.savegameDirectory) == path and mission.stockGuard == stock
            and SoilNativeSave == native and native.current == boundary and not boundary.closed
            and boundary.mission == mission and boundary.mode == mode and boundary.attempt == nil
            and boundary.nextAttemptId == attemptId and boundary.participants == participants
            and type(participants) == "table" and participants[PARTICIPANT] == session.spec
            and boundary.joined == joined and (joined == nil or joined[PARTICIPANT] == joinedOwner)
            and SoilFineGridSave == S and SoilFineGrid == grid and S.isLiveRegistry == owns
            and sessions[soil] == session and session.registry == registry and soil.fineGridRegistry == registry
            and (session.state == nil or session.state == "COMMITTED")
            and registry.geom == geom and registry.sc == sidecar and registry.stores == stores
            and sidecar.committed == true and sidecar.generation == generation
            and geom.fingerprint == geometry and geom.dim == dim
            and grid.permissionRevision(registry) == permission and grid.membershipVersion(sidecar) == membership
            and grid.membershipGeneration(sidecar) == mutation
    end
    local function current()
        if retired then return false end
        retired = not (exact() and owns(mission, soil, registry) and exact())
        return not retired
    end
    if not current() then return nil end
    return { generation = generation, geometry = geometry, dim = dim, permission = permission,
        membership = membership, mutation = mutation }, current, function() return not retired and exact() end
end

-- The subscription owner must supply a server-owned audience lease whose
-- revision changes on discovery, connection or entitlement changes.
-- No network request may construct this lease from its packet fields.
function S.pinDisplayWindow(mission, soil, lease)
    if type(lease) ~= "table" or type(lease.allows) ~= "function" or lease.connection == nil
        or lease.active ~= true or not integer(lease.revision, 1, MAX_DAY)
        or not integer(lease.epoch, 1, MAX_DAY) or not integer(lease.farm, 1, 255)
        or not integer(lease.field, 1, MAX_DAY) then return nil end
    local grid = SoilFineGrid
    local connection, epoch, revision = lease.connection, lease.epoch, lease.revision
    local farm, field, allows = lease.farm, lease.field, lease.allows
    local scope, current, exact = S.pinDisplayGeneration(mission, soil)
    if scope == nil then return nil end
    local registry = soil.fineGridRegistry
    local retired = false
    local function authorized()
        if retired then return false end
        retired = not (exact() and lease.active == true and lease.connection == connection
            and lease.epoch == epoch and lease.revision == revision and lease.farm == farm
            and lease.field == field and lease.allows == allows)
        return not retired
    end
    if not authorized() then return nil end
    scope.epoch, scope.farm, scope.field, scope.discovery = epoch, farm, field, revision
    scope.membership = scope.mutation
    return scope, function(cells)
        if not authorized() or type(cells) ~= "table" then return nil, "VIEW_SCOPE_CHANGED" end
        local rows, count, seen = {}, 0, {}
        for i, cell in pairs(cells) do
            if not integer(i, 1, 2048) or type(cell) ~= "table"
                or not grid.onGrid(registry.geom, cell.gx, cell.gz) then return nil, "VIEW_WINDOW_INVALID" end
            local key = cell.gz * registry.geom.dim + cell.gx
            if seen[key] then return nil, "VIEW_WINDOW_INVALID" end
            rows[i], seen[key], count = { gx = cell.gx, gz = cell.gz }, true, count + 1
        end
        for i = 1, count do
            if rows[i] == nil then return nil, "VIEW_WINDOW_INVALID" end
        end
        for _, row in ipairs(rows) do
            local ok, allow = pcall(allows, lease, field, row.gx, row.gz)
            if not authorized() then return nil, "VIEW_SCOPE_CHANGED" end
            if not ok or allow ~= true then return nil, "VIEW_CELL_UNAUTHORIZED" end
        end
        if not current() or not authorized() then return nil, "VIEW_SCOPE_CHANGED" end
        local stores = registry.stores
        local membershipStore = stores[registry.layers[1]]
        for _, row in ipairs(rows) do
            if grid.membershipOf(membershipStore, row.gx, row.gz) ~= field then
                return nil, "VIEW_CELL_UNAUTHORIZED"
            end
            for key, layer in pairs(displayLayers) do
                local store = stores[layer]
                if grid.isMeasured(store, row.gx, row.gz) then row[key] = grid.get(store, row.gx, row.gz) end
            end
        end
        if not authorized() then return nil, "VIEW_SCOPE_CHANGED" end
        return rows
    end, function()
        return authorized() and current() and authorized()
    end, authorized
end

-- The kit may read a legacy spot only when no fine career or owned
-- migration is pending. This query never starts or recovers a migration.
function S.kitSource(mission, soil)
    local server, info = g_server, mission and mission.missionInfo
    if server == nil or mission ~= g_currentMission or type(info) ~= "table" then return nil end
    local registry, session, migration = soil.fineGridRegistry, sessions[soil], migrations[soil]
    local native = SoilNativeSave
    local boundary = native and native.current
    local directory, mapId = info.savegameDirectory, info.mapId
    if type(boundary) ~= "table" or boundary.mission ~= mission or boundary.closed then return nil end
    local owner = SoilSpotMission
    local status = owner and owner.status
    local attempt = boundary.attempt
    local function sameScope()
        return g_server == server and g_currentMission == mission and mission.missionInfo == info
            and info.savegameDirectory == directory and info.mapId == mapId and SoilFineGridSave == S
            and SoilNativeSave == native and native.current == boundary and boundary.mission == mission
            and not boundary.closed and boundary.attempt == attempt
            and soil.fineGridRegistry == registry and sessions[soil] == session and migrations[soil] == migration
    end
    if registry ~= nil then
        if not S.isLiveRegistry(mission, soil, registry) or not sameScope() then return nil end
        local grid, sc = SoilFineGrid, registry.sc
        local mode, participants, joined = boundary.mode, boundary.participants, boundary.joined
        local spec, joinedOwner = participants and participants[PARTICIPANT], joined and joined[PARTICIPANT]
        local stockGuard = mission.stockGuard
        return "FINE", function()
            if not sameScope() or SoilFineGrid ~= grid or registry.sc ~= sc or sc.committed ~= true
                or boundary.mode ~= mode or boundary.participants ~= participants or boundary.joined ~= joined
                or mission.stockGuard ~= stockGuard or (participants and participants[PARTICIPANT]) ~= spec
                or (joined and joined[PARTICIPANT]) ~= joinedOwner
                or session ~= nil and (spec ~= session.spec or session.state ~= nil and session.state ~= "COMMITTED") then
                return false
            end
            local hold = grid.holdState(registry)
            return hold ~= nil and not hold.held and grid.permissionRevision(registry) ~= nil
        end
    end
    local career = boundary.careerIdentity
    local slot = info.savegameIndex
    local path = normalPath(directory)
    if path == nil or type(career) ~= "table" or career.info ~= info or career.index ~= slot
        or normalPath(career.directory) ~= path then return nil end
    local function stillLegacy()
        -- status() reads the mission owner's in-memory phase. No filesystem
        -- or engine call is made here after the final player-position check.
        if owner ~= SoilSpotMission or owner ~= nil and (owner.status ~= status
            or type(status) ~= "function" or status(mission) ~= nil) then return false end
        return session == nil and migration == nil and sameScope()
            and boundary.careerIdentity == career and career.info == info and career.index == slot
            and info.savegameIndex == slot and normalPath(career.directory) == path
    end
    if type(mapId) ~= "string" or mapId == "" or not stillLegacy()
        or exists(path .. "/" .. FILE) ~= false or exists(path .. "/" .. SEAL_FILE) ~= false then return nil end
    local marker = path .. "/careerSavegame.xml"
    if exists(marker) ~= true or type(XMLFile) ~= "table" or type(XMLFile.load) ~= "function" then return nil end
    local loaded, xml = pcall(XMLFile.load, "soilKitCareerIdentity", marker)
    if not loaded or xml == nil then return nil end
    local readable, actualMap = pcall(function() return xml:getString("careerSavegame.settings.mapId") end)
    local closed, result = pcall(function() return xml:delete() end)
    if readable and actualMap == mapId and closed and result ~= false and stillLegacy() then
        return "LEGACY", stillLegacy
    end
end

function S.captureLegacyRoster(fields, applied)
    if type(fields) ~= "table" or (applied ~= nil and type(applied) ~= "table") then return nil end
    local rows, count = {}, 0
    for id, row in next, applied or fields do
        if not integer(id, 1, MAX_DAY) or type(row) ~= "table" then return nil end
        rows[id], count = row, count + 1
    end
    local proof = {}
    legacyRosters[proof] = { fields = fields, rows = rows, count = count }
    return proof, count
end

function S.isLegacyRosterCurrent(proof, fields, expectedCount)
    local snapshot = legacyRosters[proof]
    if snapshot == nil or not rawequal(snapshot.fields, fields)
        or (expectedCount ~= nil and snapshot.count ~= expectedCount) then return false end
    local count = 0
    for id, row in next, fields do
        if not rawequal(snapshot.rows[id], row) then return false end
        count = count + 1
    end
    return count == snapshot.count
end

-- Record the completed server legacy load before fine migration can use it.
-- The decoded value-map measurements are still verified at their native grain.
function S.beginLegacyLoad(mission, soil, freshDirectory, freshCurrent)
    if type(soil) ~= "table" or g_server == nil or g_currentMission ~= mission then return nil end
    legacyBoot[soil] = nil
    local native, server, info = SoilNativeSave, g_server, mission and mission.missionInfo
    local boundary = native and native.current
    local directory = info and normalPath(info.savegameDirectory)
    local fresh = false
    if directory == nil and type(freshDirectory) == "string" and type(freshCurrent) == "function"
        and info ~= nil and info.savegameDirectory == nil and info.isValid == false then
        directory = normalPath(freshDirectory)
        fresh = directory ~= nil
    end
    if directory == nil or type(boundary) ~= "table" or boundary.mission ~= mission or boundary.closed then return nil end
    local index, identity = info.savegameIndex, boundary.careerIdentity
    if identity ~= nil and (type(identity) ~= "table" or identity.info ~= info
        or identity.index ~= index or normalPath(identity.directory) ~= directory) then return nil end
    if fresh and (identity == nil or freshCurrent() ~= true) then return nil end
    local joinedGroundCurrent = pinJoinedGroundOwner(mission, boundary)
    local ledger = SoilStateLedgerBridge
    local ledgerOwner = mission.stateLedger or g_stateLedger
    local joined = ledger and ledger.pinLoadOwner and ledger.pinLoadOwner(mission)
    local active, delivered, pending = ledger and ledger.active, ledger and ledger.delivered, ledger and ledger.pendingState
    local block = type(pending) == "table" and pending.soil or nil
    local blockFields = type(block) == "table" and rawget(block, "fields")
    local blockRoster = S.captureLegacyRoster(blockFields)
    local entry = { boundary = boundary, directory = directory, joinedGroundCurrent = joinedGroundCurrent,
        fresh = fresh, freshCurrent = fresh and freshCurrent or nil }
    legacyBoot[soil] = entry
    local retired = false
    local function directoryCurrent()
        return normalPath(info.savegameDirectory) == directory
            or entry.fresh == true and info.savegameDirectory == nil and info.isValid == false
                and type(entry.freshCurrent) == "function" and entry.freshCurrent() == true
    end
    local function scope(allowSave)
        if retired then return false end
        local stable = legacyBoot[soil] == entry and g_server == server and g_currentMission == mission
            and mission.missionInfo == info and info.savegameIndex == index
            and SoilNativeSave == native and native.current == boundary
            and boundary.mission == mission and not boundary.closed and boundary.careerIdentity == identity
            and (identity == nil or identity.info == info and identity.index == index
                and normalPath(identity.directory) == directory)
            and SoilStateLedgerBridge == ledger and (mission.stateLedger or g_stateLedger) == ledgerOwner
            and (ledger == nil or ledger.active == active and ledger.delivered == delivered and ledger.pendingState == pending)
            and (type(pending) ~= "table" or rawequal(pending.soil, block))
            and (type(block) ~= "table" or rawequal(rawget(block, "fields"), blockFields))
            and (entry.winner == nil or rawequal(soil.fieldData, entry.fields))
        if not stable then retired = true; return false end
        if allowSave == true or directoryCurrent() then return true end
        -- A fresh career's first native save temporarily points the mission at
        -- its staging directory. Hide the legacy source during that window but
        -- keep its exact career witness alive for the final-directory bind.
        local joinedStageLive = false
        if entry.fresh == true and boundary.mode == "JOINED"
            and type(boundary.isJoinedCareerXMLStageContextCurrent) == "function"
            and info.savegameDirectory ~= nil then
            local ok, live, original, staging = pcall(boundary.isJoinedCareerXMLStageContextCurrent, boundary, info)
            joinedStageLive = ok and live == true and normalPath(original) == directory
                and normalPath(staging) == normalPath(info.savegameDirectory)
        end
        if entry.fresh == true and (boundary.attempt ~= nil or joinedStageLive) and info.savegameDirectory ~= nil
            and type(identity) == "table" and identity.info == info and identity.index == index
            and normalPath(identity.directory) == directory then return false end
        retired = true
        return false
    end
    entry.scope = scope
    local function rosterCurrent(winner, proof)
        return (winner == "NEW" and soil.fieldData == nil) or S.isLegacyRosterCurrent(proof, soil.fieldData)
    end
    local rosterRetired = false
    local function current(allowSave)
        if rosterRetired or not scope(allowSave) then return false end
        rosterRetired = not rosterCurrent(entry.winner, entry.roster)
            or (entry.winner == "LEDGER" and not S.isLegacyRosterCurrent(blockRoster, blockFields))
        return not rosterRetired
    end
    entry.current = current
    return function(winner, appliedBlock, appliedRoster)
        if entry.winner ~= nil or not scope() then return end
        if winner == "LEDGER" then
            if not active or not delivered or type(block) ~= "table" or not rawequal(appliedBlock, block)
                or not S.isLegacyRosterCurrent(blockRoster, blockFields) then return end
        elseif winner == "XML" or winner == "NEW" then
            if active and (not delivered or pending ~= nil) then return end
            if winner == "NEW" and appliedRoster == nil then appliedRoster = S.captureLegacyRoster(soil.fieldData) end
        else
            return
        end
        if not rosterCurrent(winner, appliedRoster) then return end
        if joined ~= nil then
            local freshPath = entry.fresh == true and winner == "NEW" and directory or nil
            if winner ~= "LEDGER" and not ledger.emptyReadVerified(mission, freshPath) then return end
            if not scope() or not rosterCurrent(winner, appliedRoster) or not joined() then return end
            -- The NEW winner is published only after the empty-master check
            -- at the same native-pinned path that admitted the fresh load.
            -- Recheck after the owner callback so a master appearing during
            -- field enumeration cannot be hidden by a successful scan.
            if freshPath ~= nil and not ledger.emptyReadVerified(mission, freshPath) then return end
            if not scope() or not rosterCurrent(winner, appliedRoster) then return end
            entry.joined = joined
        end
        entry.fields, entry.winner, entry.roster = soil.fieldData, winner, appliedRoster
        return true
    end, scope
end

function S.legacyLoadSource(mission, soil, boundary)
    local entry = legacyBoot[soil]
    if entry == nil or entry.boundary ~= boundary or boundary.mission ~= mission
        or entry.winner == nil or not entry.current() then return nil end
    return entry.winner, entry.current
end

-- Copy one bounded selection into an unpublished generation. Membership must
-- already be verified by the migration owner. A missing sample in any chosen
-- layer leaves the whole cell unknown to this staging operation.
local function stageLegacyFertility(mission, soil, registry, cells, includeOrganicMatter)
    local grid, server = SoilFineGrid, g_server
    local maps = type(soil) == "table" and soil.valueMaps
    local hold = grid.holdState(registry)
    if mission == nil or g_currentMission ~= mission or server == nil
        or type(maps) ~= "table" or type(maps.openLegacyNutrientRead) ~= "function"
        or soil.fineGridRegistry ~= nil or hold == nil or hold.held
        or registry.sc.committed then return nil, "LEGACY_NUTRIENT_AUTHORITY" end
    local geom, stores, sidecar = registry.geom, registry.stores, registry.sc
    local permission = grid.permissionRevision(registry)
    if type(geom) ~= "table" or permission == nil then
        return nil, "LEGACY_NUTRIENT_AUTHORITY"
    end
    local layers = includeOrganicMatter and FERTILITY_LAYERS or LEGACY_LAYERS
    local pinnedStores = {}
    for _, key in ipairs(layers) do
        if stores[key] == nil then return nil, "LEGACY_NUTRIENT_AUTHORITY" end
        pinnedStores[key] = stores[key]
    end
    local membershipVersion = grid.membershipVersion(pinnedStores.nitrogen)
    if type(cells) ~= "table" then return nil, "LEGACY_NUTRIENT_CELLS" end
    local count, extent = 0, 0
    for key in pairs(cells) do
        if type(key) ~= "number" or key < 1 or key > 1024 or key % 1 ~= 0 then
            return nil, "LEGACY_NUTRIENT_CELLS"
        end
        count, extent = count + 1, math.max(extent, key)
    end
    if count == 0 or count ~= extent then return nil, "LEGACY_NUTRIENT_CELLS" end
    local read = legacyReads[registry]
    if read ~= nil and (read.soil ~= soil or read.maps ~= maps or read.sidecar ~= sidecar
        or read.stores ~= stores or read.geom ~= geom
        or (read.includeOrganicMatter == true) ~= includeOrganicMatter) then return nil, "LEGACY_NUTRIENT_CHANGED" end
    if read == nil then
        local source, reason = maps:openLegacyNutrientRead(geom, includeOrganicMatter)
        if source == nil then return nil, reason end
        read = { source = source, soil = soil, maps = maps, sidecar = sidecar,
            stores = stores, geom = geom, includeOrganicMatter = includeOrganicMatter }
    end
    local source = read.source
    local available, unavailableWhy = source.verify()
    if not available then return nil, unavailableWhy end
    local ops, visited, unknown = {}, {}, {}
    for i = 1, extent do
        local cell = cells[i]
        if type(cell) ~= "table" or not grid.onGrid(geom, cell.gx, cell.gz) then
            return nil, "LEGACY_NUTRIENT_CELLS"
        end
        local gx, gz = cell.gx, cell.gz
        local cellKey = gx * geom.dim + gz
        if visited[cellKey] then return nil, "LEGACY_NUTRIENT_CELLS" end
        visited[cellKey] = true
        local field = grid.membershipOf(pinnedStores.nitrogen, gx, gz)
        if field == nil then return nil, "LEGACY_NUTRIENT_MEMBERSHIP" end
        local values, failure = source.read(gx, gz)
        if values == nil then return nil, failure end
        if values.nitrogen == nil or values.phosphorus == nil or values.potassium == nil
            or includeOrganicMatter and values.organicMatter == nil then
            unknown[#unknown + 1] = { gx = gx, gz = gz }
        else
            for _, key in ipairs(layers) do
                ops[#ops + 1] = { kind = "value", layer = key, gx = gx, gz = gz,
                    fieldId = field, value = values[key] }
            end
        end
    end
    local verified, why = source.verify()
    if not verified then return nil, why end
    local currentHold = grid.holdState(registry)
    if g_currentMission ~= mission or g_server ~= server or soil.valueMaps ~= maps
        or soil.fineGridRegistry ~= nil or registry.sc ~= sidecar or sidecar.committed
        or registry.geom ~= geom or registry.stores ~= stores
        or grid.permissionRevision(registry) ~= permission
        or grid.membershipVersion(pinnedStores.nitrogen) ~= membershipVersion
        or currentHold == nil or currentHold.held then return nil, "LEGACY_NUTRIENT_CHANGED" end
    for _, layer in ipairs(layers) do
        if stores[layer] ~= pinnedStores[layer] then return nil, "LEGACY_NUTRIENT_CHANGED" end
        for _, cell in ipairs(unknown) do
            if grid.isMeasured(stores[layer], cell.gx, cell.gz) then
                return nil, "LEGACY_NUTRIENT_CONFLICT"
            end
        end
    end
    for _, op in ipairs(ops) do
        local store = stores[op.layer]
        if grid.isMeasured(store, op.gx, op.gz) and grid.get(store, op.gx, op.gz) ~= op.value then
            return nil, "LEGACY_NUTRIENT_CONFLICT"
        end
    end
    if #ops > 0 then
        local writer = registry.migration.legacyImport == true
            and grid.applyUnpublishedMigrationBatch or grid.applyBatch
        local written, failed = writer(registry, ops)
        if not written then return nil, failed end
    end
    legacyReads[registry] = read
    return true, { measuredCells = count - #unknown, unknownCells = #unknown }
end

function S.stageLegacyNutrients(mission, soil, registry, cells)
    return stageLegacyFertility(mission, soil, registry, cells, false)
end

-- The existing career migration still owns its three-layer source. A future
-- four-layer generation must explicitly opt in while it is still unpublished.
function S.stageLegacyFertilityWithOrganicMatter(mission, soil, registry, cells)
    return stageLegacyFertility(mission, soil, registry, cells, true)
end

-- Work on a successor to the live career without reading legacy NPK again.
-- The live registry remains the player and save authority throughout staging.
local function verifyOrganicValues(grid, registry, source)
    local store = registry.stores.organicMatter
    local matches, why = grid.checkMembership(registry, function(gx, gz)
        local values, sourceError = source.read(gx, gz)
        if values == nil then return nil, sourceError end
        local known = values.organicMatter ~= nil
        if grid.isMeasured(store, gx, gz) ~= known
            or known and grid.get(store, gx, gz) ~= values.organicMatter then return nil, "ORGANIC_UPGRADE_CHANGED" end
        return true
    end)
    if not matches then return nil, why or "ORGANIC_UPGRADE_CHANGED" end
    return true
end

local function buildOrganicUpgrade(mission, soil)
    local grid, authority, live = SoilFineGrid, SoilSpotAuthority, soil.fineGridRegistry
    local maps, session, server = soil.valueMaps, sessions[soil], g_server
    local info = mission and mission.missionInfo
    local final = info and normalPath(info.savegameDirectory)
    local owner = final ~= nil and live ~= nil and S.pinEffectAuthority(mission, soil, live)
    if type(owner) ~= "function" or session.organicImported or type(maps) ~= "table"
        or type(maps.openLegacyOrganicMatterRead) ~= "function" then
        return nil, "ORGANIC_UPGRADE_UNAVAILABLE"
    end
    local permission = grid.permissionRevision(live)
    local store = live.stores.nitrogen
    if store == nil or permission == nil then return nil, "ORGANIC_UPGRADE_UNAVAILABLE" end
    local version = grid.membershipVersion(store)
    local function ownsSource()
        local hold = grid.holdState(live)
        return g_currentMission == mission and g_server == server and mission.missionInfo == info
            and SoilFineGrid == grid and SoilSpotAuthority == authority and soil.valueMaps == maps
            and sessions[soil] == session and session.registry == live and soil.fineGridRegistry == live
            and live.stores.nitrogen == store and grid.permissionRevision(live) == permission
            and grid.membershipVersion(store) == version and hold ~= nil and not hold.held and live.sc.committed
    end
    local function current() return owner() and ownsSource() end
    local oldFiles = read(final .. "/" .. FILE, live)
    local oldDigest = oldFiles ~= nil and checksum(live, oldFiles)
    if type(oldDigest) ~= "string" or accessSeal(final) ~= oldDigest or not current() then
        return nil, "ORGANIC_UPGRADE_ORIGINAL_UNAVAILABLE"
    end
    local function originalStillPresent()
        local found = read(final .. "/" .. FILE, live)
        return found ~= nil and checksum(live, found) == oldDigest and accessSeal(final) == oldDigest and ownsSource()
    end
    -- Pin the live data copied to the upgrade. A storage grant only covers
    -- the saved files. It cannot fence a value edit in a later callback.
    local stores, sidecar, layers = live.stores, live.sc, live.layers
    local membership = sidecar.mg
    local migration = live.migration
    local edits = {}
    for _, key in ipairs(layers) do
        local layer = stores[key]
        edits[#edits + 1] = { key = key, layer = layer, revision = layer.valueRevision, generation = layer.generation }
    end
    local function editsCurrent()
        if rawget(soil, "fineGridRegistry") ~= live or rawget(live, "stores") ~= stores or rawget(live, "sc") ~= sidecar
            or rawget(live, "layers") ~= layers or rawget(layers, #edits + 1) ~= nil
            or rawget(live, "perm") ~= permission or rawget(live, "permissionFault") ~= nil
            or rawget(sidecar, "mg") ~= membership or rawget(sidecar, "membershipVersion") ~= version
            or rawget(sidecar, "committed") ~= true or rawget(sidecar, "hold") ~= 0
            or rawget(live, "migration") ~= migration or rawget(migration, "reopened") == true then return false end
        for i = 1, #edits do
            local edit = edits[i]
            if rawget(layers, i) ~= edit.key or rawget(stores, edit.key) ~= edit.layer
                or rawget(edit.layer, "valueRevision") ~= edit.revision
                or rawget(edit.layer, "generation") ~= edit.generation or rawget(edit.layer, "committed") ~= true then return false end
        end
        return true
    end
    local baseline = grid.serialiseBundle(live)
    local candidate, why = grid.newAuthorityStores(live.geom, nil, { membershipChannels = live.sc.ch })
    if candidate == nil then return nil, why end
    if not grid.setAggregateBudget(candidate, grid.aggregateBudget(live)) then return nil, "ORGANIC_UPGRADE_BUDGET" end
    local restored, failure = grid.recoverBundle(candidate, baseline)
    if not restored then return nil, failure end
    local opened, problem = grid.beginBundle(candidate)
    if not opened then return nil, problem end
    local source, sourceWhy = maps:openLegacyOrganicMatterRead(candidate.geom)
    if source == nil then return nil, sourceWhy end
    local scan, scanWhy = grid.openMembershipScan(live)
    if scan == nil then return nil, scanWhy end
    if not current() then return nil, "ORGANIC_UPGRADE_CHANGED" end
    local sourceIsCurrent = source.isCurrent
    local serialise = grid.serialiseBundle
    local function sourceUnchanged()
        if not ownsSource() or source.isCurrent ~= sourceIsCurrent or grid.serialiseBundle ~= serialise
            or not sourceIsCurrent() then return false end
        local now = serialise(live)
        if now == nil or now.membership ~= baseline.membership then return false end
        for _, key in ipairs(candidate.layers) do
            if now.layers[key] ~= baseline.layers[key] then return false end
        end
        return ownsSource() and sourceIsCurrent() and editsCurrent()
    end
    local function verifyReady()
        if not ownsSource() or not source.verify() then return nil, "ORGANIC_UPGRADE_CHANGED" end
        local matches, dataFailure = verifyOrganicValues(grid, candidate, source)
        if not matches then return nil, dataFailure end
        local covered, failure = authority.checkMigratedMembership(candidate)
        if not covered then return nil, failure or "MIGRATION_FIELD_CHANGED" end
        if not sourceUnchanged() then return nil, "ORGANIC_UPGRADE_CHANGED" end
        return true
    end
    return { mission = mission, live = live, candidate = candidate, source = source, scan = scan,
        current = current, verifyReady = verifyReady, originalStillPresent = originalStillPresent,
        sourceUnchanged = sourceUnchanged, editsCurrent = editsCurrent,
        authority = authority, measured = 0, unknown = 0 }
end

function S.beginOrganicUpgrade(mission, soil)
    if type(soil) ~= "table" or organicUpgrades[soil] ~= nil then return nil, "ORGANIC_UPGRADE_UNAVAILABLE" end
    organicUpgrades[soil] = { busy = true }
    local ok, run, why = pcall(buildOrganicUpgrade, mission, soil)
    organicUpgrades[soil] = ok and run or nil
    if not ok or run == nil then return nil, ok and why or "ORGANIC_UPGRADE_FAILED" end
    return true
end

function S.stepOrganicUpgrade(mission, soil)
    local run = organicUpgrades[soil]
    if run == nil or run.busy or run.mission ~= mission then return nil, "ORGANIC_UPGRADE_UNAVAILABLE" end
    run.busy = true
    local function step()
        if not run.current() or not run.source.verify() then return nil, "ORGANIC_UPGRADE_CHANGED" end
        if run.ready then
            local verified, failure = run.verifyReady()
            return verified and "READY" or nil, failure
        end
        local cells, done = run.scan()
        if cells == nil then return nil, done end
        local byField = {}
        for _, cell in ipairs(cells) do
            local field = byField[cell.fieldId]
            if field == nil then field = {}; byField[cell.fieldId] = field end
            field[#field + 1] = cell
        end
        local candidate, grid = run.candidate, SoilFineGrid
        for id, field in pairs(byField) do
            local checked, rejected = run.authority.stageMembership(candidate, id, field, true)
            if checked == nil then return nil, rejected end
            if #checked ~= #field then return nil, "MIGRATION_FIELD_CHANGED" end
        end
        local ops, known, unknown = {}, 0, 0
        local store = candidate.stores.organicMatter
        for _, cell in ipairs(cells) do
            local values, failed = run.source.read(cell.gx, cell.gz)
            if values == nil then return nil, failed end
            local value = values.organicMatter
            if value ~= nil then
                ops[#ops + 1] = { kind = "value", layer = "organicMatter", gx = cell.gx, gz = cell.gz,
                    fieldId = cell.fieldId, value = value }
                known = known + 1
            else
                unknown = unknown + 1
            end
            if grid.isMeasured(store, cell.gx, cell.gz) and grid.get(store, cell.gx, cell.gz) ~= value then
                return nil, "ORGANIC_UPGRADE_CONFLICT"
            end
        end
        if not run.current() or not run.source.verify() then return nil, "ORGANIC_UPGRADE_CHANGED" end
        if #ops > 0 then
            local applied, failed = grid.applyBatch(candidate, ops)
            if not applied then return nil, failed end
        end
        run.measured, run.unknown = run.measured + known, run.unknown + unknown
        if not done then return "STAGING" end
        local verified, readinessWhy = run.verifyReady()
        if not verified then return nil, readinessWhy end
        if run.measured == 0 then return nil, "ORGANIC_UPGRADE_NO_MEASURED_CELLS" end
        local sealed, failed = grid.commitBundle(candidate)
        if not sealed then return nil, failed end
        run.ready = true
        return "READY"
    end
    local ok, phase, reason = pcall(step)
    run.busy = nil
    if not ok or phase == nil then
        organicUpgrades[soil] = nil
        return nil, ok and reason or "ORGANIC_UPGRADE_FAILED"
    end
    return phase, { measured = run.measured, unknown = run.unknown }
end

-- Build the initial candidate in bounded server-owned batches. Keep the
-- registry private until every field is rescanned against the staged result.
local validateFirstMigration
local function freshBootDirectory(mission, soil, boundary)
    local boot = type(soil) == "table" and legacyBoot[soil] or nil
    local career = mission and mission.missionInfo
    local identity = type(boundary) == "table" and boundary.careerIdentity or nil
    if boot == nil or boot.boundary ~= boundary or boot.fresh ~= true or boot.winner ~= "NEW"
        or type(career) ~= "table" or type(identity) ~= "table"
        or identity.info ~= career or identity.index ~= career.savegameIndex
        or normalPath(identity.directory) ~= boot.directory then return nil end
    local path = normalPath(career.savegameDirectory)
    local freshOk, freshLive = false, false
    if type(boot.freshCurrent) == "function" then freshOk, freshLive = pcall(boot.freshCurrent) end
    local currentOk, currentLive = false, false
    if type(boot.current) == "function" then currentOk, currentLive = pcall(boot.current) end
    local unbound = career.savegameDirectory == nil and career.isValid == false
        and freshOk and freshLive == true
    if (path ~= boot.directory and not unbound) or not currentOk or currentLive ~= true
        or legacyBoot[soil] ~= boot or SoilNativeSave == nil or SoilNativeSave.current ~= boundary then return nil end
    return boot.directory, boot
end

local function pinMigrationOwner(mission, boundary)
    if type(mission) ~= "table" or type(boundary) ~= "table" or boundary.mission ~= mission or boundary.closed
        or boundary.attempt ~= nil then return nil end
    local native, stock = SoilNativeSave, mission.stockGuard
    local owner, mode, attemptId = native and native.current, boundary.mode, boundary.nextAttemptId
    local identity, participants, joined = boundary.careerIdentity, boundary.participants, boundary.joined
    local retired = false
    return function(allowSave)
        if retired then return false end
        retired = not (SoilNativeSave == native and (native and native.current) == owner
            and mission.stockGuard == stock and boundary.mission == mission and not boundary.closed
            and boundary.mode == mode and boundary.careerIdentity == identity
            and boundary.participants == participants and boundary.joined == joined
            and (allowSave == true or boundary.attempt == nil and boundary.nextAttemptId == attemptId))
        return not retired
    end
end

local function buildLegacyMigration(mission, soil, includeOrganicMatter, boundary, ownerCurrent)
    local server = g_server
    local career = mission and mission.missionInfo
    local land, grid, membership = g_farmlandManager, SoilFineGrid, SoilSpotAuthority
    local maps = type(soil) == "table" and soil.valueMaps
    local directory = career and normalPath(career.savegameDirectory)
    local freshBoot
    if directory == nil then directory, freshBoot = freshBootDirectory(mission, soil, boundary) end
    if mission == nil or g_currentMission ~= mission or server == nil or directory == nil
        or type(maps) ~= "table" or type(maps.openLegacyNutrientRead) ~= "function"
        or soil.fineGridRegistry ~= nil or type(membership) ~= "table" or type(land) ~= "table" then
        return nil, "LEGACY_MIGRATION_UNAVAILABLE"
    end
    local terrain, channels = mission.terrainSize, land.numberOfBits
    local geom, reason = grid.resolveGeometry(terrain)
    if geom == nil then return nil, reason end
    local registry, failure = grid.newAuthorityStores(geom, nil, { membershipChannels = channels })
    if registry == nil then return nil, failure end
    registry.migration.legacyImport = true
    local function unchanged(allowRedirection)
        local currentDirectory = normalPath(career.savegameDirectory)
        local freshUnbound = freshBoot ~= nil and legacyBoot[soil] == freshBoot
            and career.savegameDirectory == nil and career.isValid == false
            and type(freshBoot.freshCurrent) == "function"
            and freshBoot.freshCurrent() == true
        local directoryCurrent = currentDirectory == directory or freshUnbound
        return g_currentMission == mission and g_server == server and g_farmlandManager == land
            and mission.missionInfo == career
            and (allowRedirection == true or directoryCurrent)
            and mission.terrainSize == terrain and land.numberOfBits == channels
            and SoilSpotAuthority == membership and SoilFineGrid == grid
            and soil.fineGridRegistry == nil and soil.valueMaps == maps
            and (ownerCurrent == nil or ownerCurrent(allowRedirection))
    end
    local function freshSeedCurrent()
        if freshBoot == nil or legacyBoot[soil] ~= freshBoot or freshBoot.fresh ~= true
            or freshBoot.winner ~= "NEW" or freshBoot.boundary ~= boundary
            or freshBoot.directory ~= directory or type(freshBoot.current) ~= "function" then return false end
        local path = normalPath(career.savegameDirectory)
        local unbound = career.savegameDirectory == nil and career.isValid == false
        local attempt = boundary.attempt
        local redirect = type(attempt) == "table" and path ~= nil
            and path == normalPath(attempt.stagingDirectory)
        if not redirect and path ~= nil and type(boundary.pinJoinedCareerXMLStage) == "function" then
            local ok, lease, _, original, staging = pcall(boundary.pinJoinedCareerXMLStage, boundary, career)
            if ok and type(lease) == "function" and original == directory and staging ~= nil
                and path == normalPath(staging) then
                local liveOk, live = pcall(lease)
                redirect = liveOk and live == true
            end
        end
        if not redirect and path ~= nil and type(boundary.isJoinedCareerXMLStageCurrent) == "function" then
            local ok, live, original, staging = pcall(boundary.isJoinedCareerXMLStageCurrent, boundary, career)
            redirect = ok and live == true and original == directory
                and staging ~= nil and path == normalPath(staging)
        end
        if path ~= directory and not unbound and not redirect then return false end
        if unbound then
            if type(freshBoot.freshCurrent) ~= "function" then return false end
            local ok, current = pcall(freshBoot.freshCurrent)
            if not ok or current ~= true then return false end
        end
        local currentContext = type(attempt) == "table" and attempt.context or nil
        local ok, current = pcall(freshBoot.current, redirect, currentContext)
        return ok and current == true and unchanged(redirect) == true
    end
    local schema = includeOrganicMatter and ORGANIC_SCHEMA or nil
    local found, bundleState, origin, originalDigest, originalSchema = S.load(mission, registry, directory)
    if found then
        if origin ~= FIRST_MIGRATION or originalSchema ~= schema then return nil, "BUNDLE_EXISTS" end
        local valid, why = validateFirstMigration(soil, registry, includeOrganicMatter,
            freshBoot ~= nil and freshSeedCurrent or nil)
        if valid then return nil, "BUNDLE_EXISTS" end
        if why ~= "MIGRATION_FIELD_CHANGED" and why ~= "LEGACY_NUTRIENT_CHANGED" then return nil, why end
        registry, failure = grid.newAuthorityStores(geom, nil, { membershipChannels = channels })
        if registry == nil then return nil, failure end
        registry.migration.legacyImport = true
    elseif bundleState ~= "BUNDLE_ABSENT" then
        return nil, bundleState
    end
    local function checkOriginal()
        if originalDigest == nil then
            return exists(directory .. "/" .. FILE) == false
                and exists(directory .. "/" .. SEAL_FILE) == false
        end
        local original = read(directory .. "/" .. FILE, registry)
        return original ~= nil and original.origin == FIRST_MIGRATION and original.organicSchema == schema
            and checksum(registry, original) == originalDigest and accessSeal(directory) == originalDigest
    end
    if not checkOriginal() or not unchanged() then return nil, "LEGACY_MIGRATION_CHANGED" end
    local source, unavailable = maps:openLegacyNutrientRead(geom, includeOrganicMatter,
        freshBoot ~= nil and freshSeedCurrent or nil)
    if source == nil then return nil, unavailable end
    local scanner, problem = membership.membershipScanner(registry)
    if scanner == nil then return nil, problem end
    if not unchanged() then return nil, "LEGACY_MIGRATION_CHANGED" end
    legacyReads[registry] = { source = source, soil = soil, maps = maps, geom = geom,
        sidecar = registry.sc, stores = registry.stores, includeOrganicMatter = includeOrganicMatter }
    return { registry = registry, mission = mission, scanner = scanner, source = source,
        includeOrganicMatter = includeOrganicMatter, organicSchema = schema,
        boundary = boundary, directory = directory, freshBoot = freshBoot,
        unchanged = unchanged, checkOriginal = checkOriginal, phase = "STAGING", measured = 0, unknown = 0,
        timing = { startedAt = S._migrationClock(), stage = { steps = 0, candidates = 0, accepted = 0, seconds = 0 },
            verify = { steps = 0, candidates = 0, accepted = 0, seconds = 0 },
            registrationSeconds = 0, worstUpdate = 0, reported = false } }
end

-- Four-layer bootstrapping is explicit while organic application remains held.
-- The normal production preparer continues to start a three-layer migration.
function S.beginLegacyMigration(mission, soil, includeOrganicMatter, boundary, legacyCurrent)
    if type(soil) ~= "table" or sessions[soil] ~= nil then return nil, "LEGACY_MIGRATION_UNAVAILABLE" end
    if migrations[soil] ~= nil then return nil, "LEGACY_MIGRATION_IN_PROGRESS" end
    local ownerCurrent
    if boundary ~= nil then
        local owner = pinMigrationOwner(mission, boundary)
        if owner == nil then return nil, "LEGACY_MIGRATION_CHANGED" end
        ownerCurrent = function(allowSave)
            return owner(allowSave) and (legacyCurrent == nil or legacyCurrent(allowSave))
        end
    end
    migrations[soil] = { busy = true }
    local ok, run, reason = pcall(buildLegacyMigration, mission, soil, includeOrganicMatter == true, boundary, ownerCurrent)
    if not ok or run == nil then
        migrations[soil] = nil
        return nil, ok and reason or "LEGACY_MIGRATION_FAILED"
    end
    migrations[soil] = run
    return true
end

function S.stepLegacyMigration(mission, soil)
    local run = migrations[soil]
    if run == nil or run.mission ~= mission or run.busy then return nil, "LEGACY_MIGRATION_UNAVAILABLE" end
    run.busy = true
    local timing = run.timing
    local measuredPhase = run.phase
    local startedAt = S._migrationClock()
    local candidates, acceptedCount = 0, 0
    local function step()
        if not run.unchanged() then return nil, "LEGACY_MIGRATION_CHANGED" end
        local membershipStore = run.registry.stores[run.registry.layers[1]]
        if run.phase == "VERIFYING" and (run.verifyMembershipVersion == nil
            or SoilFineGrid.membershipVersion(membershipStore) ~= run.verifyMembershipVersion) then
            return nil, "MIGRATION_FIELD_CHANGED"
        end
        local verified, failure = run.source.verify()
        if not verified then return nil, failure end
        if run.phase ~= "READY" then
            local parcel, cells = run.scanner.nextBatchForMigration()
            if parcel == nil and cells ~= nil then return nil, cells end
            if parcel ~= nil then
                candidates = #cells
                local verifying = run.phase == "VERIFYING"
                local accepted, reason = SoilSpotAuthority.stageMembership(run.registry, parcel, cells, verifying)
                if accepted == nil then return nil, reason end
                acceptedCount = #accepted
                if verifying then
                    if SoilFineGrid.membershipVersion(membershipStore) ~= run.verifyMembershipVersion then
                        return nil, "MIGRATION_FIELD_CHANGED"
                    end
                    run.verifiedMembershipCount = run.verifiedMembershipCount + #accepted
                end
                if not verifying and #accepted > 0 then
                    local staged, counts = stageLegacyFertility(
                        mission, soil, run.registry, accepted, run.includeOrganicMatter)
                    if not staged then return nil, counts end
                    run.measured = run.measured + counts.measuredCells
                    run.unknown = run.unknown + counts.unknownCells
                end
            elseif run.phase == "STAGING" then
                local reset, reason = run.scanner.reset()
                if not reset then return nil, reason end
                run.verifyMembershipVersion = SoilFineGrid.membershipVersion(membershipStore)
                run.verifiedMembershipCount = 0
                run.phase = "VERIFYING"
            elseif run.measured > 0 then
                run.phase = "READY"
                if run.verifiedMembershipCount ~= run.registry.sc.ownedCount then
                    return nil, "MIGRATION_FIELD_CHANGED"
                end
            else
                return nil, "LEGACY_MIGRATION_NO_MEASURED_CELLS"
            end
        end
        if not run.unchanged() or not run.source.verify() or not run.scanner.verify() or not run.unchanged() then
            return nil, "LEGACY_MIGRATION_CHANGED"
        end
        return run.phase, { measured = run.measured, unknown = run.unknown }
    end
    local ok, phase, result = pcall(step)
    local finishedAt = S._migrationClock()
    if timing ~= nil then
        local stats = measuredPhase == "VERIFYING" and timing.verify or timing.stage
        stats.steps = stats.steps + 1
        stats.candidates = stats.candidates + candidates
        stats.accepted = stats.accepted + acceptedCount
        if startedAt ~= nil and finishedAt ~= nil and finishedAt >= startedAt then
            local elapsed = finishedAt - startedAt
            stats.seconds = stats.seconds + elapsed
            timing.worstUpdate = math.max(timing.worstUpdate, elapsed)
        end
    end
    run.busy = nil
    if not ok or phase == nil then
        S._migrationTimingSummary(run, ok and result or "LEGACY_MIGRATION_FAILED")
        migrations[soil], legacyReads[run.registry] = nil, nil
        return nil, ok and result or "LEGACY_MIGRATION_FAILED"
    end
    return phase, result
end

-- Install the existing career save participant with a sealed candidate.
-- It becomes planner authority only after the actual final path is read back.
function S.registerLegacyMigration(mission, soil, boundary)
    local run = migrations[soil]
    if run == nil or run.mission ~= mission or run.phase ~= "READY" or run.busy
        or sessions[soil] ~= nil then return nil, "LEGACY_MIGRATION_NOT_READY" end
    if type(boundary) ~= "table" or type(boundary.unregister) ~= "function" then
        return nil, "BUNDLE_AUTHORITY_UNAVAILABLE"
    end
    if run.boundary ~= nil and run.boundary ~= boundary then
        migrations[soil], legacyReads[run.registry] = nil, nil
        return nil, "LEGACY_MIGRATION_CHANGED"
    end
    local function check(allowRedirection)
        return run.unchanged(allowRedirection) and run.source.verify()
            and run.scanner.checkStaged(run.verifiedMembershipCount, run.verifyMembershipVersion)
            and run.unchanged(allowRedirection)
    end
    local registrationStartedAt = S._migrationClock()
    run.busy = true
    local function install()
        if not check(false) or not run.checkOriginal() or not run.unchanged() then return nil, "LEGACY_MIGRATION_CHANGED" end
        local sealed, problem = SoilFineGrid.commitBundle(run.registry)
        if not sealed then return nil, problem end
        local session, reason
        session, reason = register(mission, soil, boundary, run.registry,
            { checkOriginal = run.checkOriginal, check = function()
                return session ~= nil and sessions[soil] == session and check(true)
            end, isCurrent = function()
                return session ~= nil and sessions[soil] == session and run.unchanged(true) and run.source.isCurrent()
                    and run.scanner.isCurrent()
            end, directory = run.directory, fresh = run.freshBoot ~= nil,
                freshBoot = run.freshBoot }, run.organicSchema)
        if session == nil then return nil, reason end
        if not check(false) or not run.checkOriginal() or not run.unchanged() then
            local cleaned, removed = pcall(boundary.unregister, boundary, PARTICIPANT, session.spec)
            return nil, cleaned and removed == true and "LEGACY_MIGRATION_CHANGED"
                or "BUNDLE_REGISTER_CLEANUP_FAILED"
        end
        sessions[soil] = session
        return true
    end
    local ok, installed, reason = pcall(install)
    local finishedAt = S._migrationClock()
    if run.timing ~= nil and registrationStartedAt ~= nil and finishedAt ~= nil
        and finishedAt >= registrationStartedAt then
        run.timing.registrationSeconds = finishedAt - registrationStartedAt
        run.timing.worstUpdate = math.max(run.timing.worstUpdate, run.timing.registrationSeconds)
    end
    migrations[soil], legacyReads[run.registry] = nil, nil
    local result = ok and installed or nil
    S._migrationTimingSummary(run, result and "REGISTERED" or (ok and reason or "LEGACY_MIGRATION_FAILED"))
    return result, ok and reason or "LEGACY_MIGRATION_FAILED"
end

validateFirstMigration = function(soil, registry, includeOrganicMatter, freshSeedCurrent)
    local authority, maps, grid = SoilSpotAuthority, soil.valueMaps, SoilFineGrid
    if type(authority) ~= "table" or type(maps) ~= "table"
        or type(maps.openLegacyNutrientRead) ~= "function" then
        return nil, "LEGACY_MIGRATION_UNAVAILABLE"
    end
    local member, membershipWhy = authority.checkMigratedMembership(registry)
    if not member then return nil, membershipWhy end
    local source, sourceWhy = maps:openLegacyNutrientRead(registry.geom, includeOrganicMatter == true,
        freshSeedCurrent)
    local layers = includeOrganicMatter and FERTILITY_LAYERS or LEGACY_LAYERS
    if source == nil then return nil, sourceWhy end
    local valuesMatch, dataWhy = grid.checkMembership(registry, function(gx, gz)
        local values, failure = source.read(gx, gz)
        if values == nil then return nil, failure end
        local complete = values.nitrogen ~= nil and values.phosphorus ~= nil and values.potassium ~= nil
            and (not includeOrganicMatter or values.organicMatter ~= nil)
        for _, layer in ipairs(layers) do
            local store = registry.stores[layer]
            if grid.isMeasured(store, gx, gz) ~= complete
                or complete and grid.get(store, gx, gz) ~= values[layer] then
                return nil, "LEGACY_NUTRIENT_CHANGED"
            end
        end
        return true
    end)
    if not valuesMatch then return nil, dataWhy or "LEGACY_NUTRIENT_CHANGED" end
    if not source.verify() then return nil, "LEGACY_NUTRIENT_CHANGED" end
    member, membershipWhy = authority.checkMigratedMembership(registry)
    if not member then return nil, membershipWhy end
    local function sameSources()
        return soil.valueMaps == maps and SoilSpotAuthority == authority and SoilFineGrid == grid
    end
    if not sameSources() or not source.verify() or not sameSources() then return nil, "LEGACY_MIGRATION_CHANGED" end
    return true
end

local function validateOrganicUpgrade(soil, registry)
    local authority, maps, grid = SoilSpotAuthority, soil.valueMaps, SoilFineGrid
    if type(authority) ~= "table" or type(maps) ~= "table"
        or type(maps.openLegacyOrganicMatterRead) ~= "function" then return nil, "ORGANIC_UPGRADE_UNAVAILABLE" end
    local source, sourceWhy = maps:openLegacyOrganicMatterRead(registry.geom)
    if source == nil then return nil, sourceWhy end
    local owned, parcelWhy = authority.checkMigratedMembership(registry)
    if not owned then return nil, parcelWhy end
    local matches, why = verifyOrganicValues(grid, registry, source)
    if not matches then return nil, why end
    owned, parcelWhy = authority.checkMigratedMembership(registry)
    if not owned then return nil, parcelWhy end
    if not source.isCurrent() or SoilSpotAuthority ~= authority or SoilFineGrid ~= grid or soil.valueMaps ~= maps then
        return nil, "ORGANIC_UPGRADE_CHANGED"
    end
    return true
end

-- Both cold formats carry the same legacy migration provenance.
validateColdProvenance = function(soil, registry, origin, organicSchema)
    if origin == FIRST_MIGRATION then
        return validateFirstMigration(soil, registry, organicSchema == ORGANIC_SCHEMA)
    elseif origin == FIRST_ORGANIC_UPGRADE then
        return validateOrganicUpgrade(soil, registry)
    end
    return true
end

-- The activation owner can recover an existing committed bundle and bind
-- ownership invalidation to that live registry. An absent file requires
-- the separate migration path. It must never publish an empty replacement.
function S.restoreForMission(mission, soil, boundary)
    -- An explicit recovery attempt invalidates any earlier absence decision.
    if type(soil) == "table" and mission == g_currentMission then
        local previous = legacyDailyProbe[soil]
        if previous ~= nil then previous.absentOn = nil end
    end
    local server = g_server
    local info = mission and mission.missionInfo
    local land = g_farmlandManager
    if server == nil or g_currentMission ~= mission or type(info) ~= "table"
        or type(soil) ~= "table" or soil.fineGridRegistry ~= nil or sessions[soil] ~= nil
        or type(land) ~= "table" or type(land.numberOfBits) ~= "number"
        or type(boundary) ~= "table" or boundary.mission ~= mission or boundary.closed
        or boundary.attempt ~= nil then
        return nil, "BUNDLE_AUTHORITY_UNAVAILABLE"
    end
    local scalarCurrent, directScalar = pinScalarLoad(soil)
    if not scalarCurrent() then return nil, "SCALAR_LATCHED" end
    local directory, terrain, channels = info.savegameDirectory,
        mission.terrainSize, land.numberOfBits
    local native = SoilNativeSave
    local grid = SoilFineGrid
    local owner = native and native.current
    local mode, attemptId = boundary.mode, boundary.nextAttemptId
    local participants, joined = boundary.participants, boundary.joined
    local stockGuard = mission.stockGuard
    local identity, index = boundary.careerIdentity, info.savegameIndex
    local final = normalPath(directory)
    local freshBoot
    if final == nil then final, freshBoot = freshBootDirectory(mission, soil, boundary) end
    local function freshUnboundCurrent()
        if freshBoot == nil or legacyBoot[soil] ~= freshBoot or freshBoot.boundary ~= boundary
            or freshBoot.directory ~= final or info.savegameDirectory ~= nil or info.isValid ~= false then return false end
        local okFresh, fresh = pcall(freshBoot.freshCurrent)
        local okCurrent, live = pcall(freshBoot.current)
        return okFresh and fresh == true and okCurrent and live == true
            and legacyBoot[soil] == freshBoot and boundary.careerIdentity == identity
            and normalPath(identity and identity.directory) == final
    end
    local function careerCurrent()
        return boundary.careerIdentity == identity and info.savegameIndex == index
            and (identity == nil or type(identity) == "table" and identity.info == info and identity.index == index
                and normalPath(identity.directory) == final)
            and (normalPath(info.savegameDirectory) == final or freshUnboundCurrent())
    end
    if final == nil or not careerCurrent() then return nil, "BUNDLE_AUTHORITY_CHANGED" end
    local function sameScope()
        return g_server == server and g_currentMission == mission
            and g_farmlandManager == land and land.numberOfBits == channels
            and mission.terrainSize == terrain and mission.missionInfo == info
            and (info.savegameDirectory == directory or freshUnboundCurrent())
            and soil.fineGridRegistry == nil and sessions[soil] == nil
            and SoilNativeSave == native and (native and native.current) == owner
            and SoilFineGridSave == S and SoilFineGrid == grid
            and boundary.mission == mission and not boundary.closed and boundary.attempt == nil
            and boundary.mode == mode and boundary.nextAttemptId == attemptId and mission.stockGuard == stockGuard
            and boundary.participants == participants and boundary.joined == joined and careerCurrent() and directScalar()
    end
    local function unchanged()
        return scalarCurrent() and sameScope()
    end
    local geom, geomWhy = SoilFineGrid.resolveGeometry(terrain)
    if geom == nil then return nil, geomWhy end
    local registry, why = SoilFineGrid.newAuthorityStores(geom, nil,
        { membershipChannels = channels })
    if registry == nil then return nil, why end
    local probe = legacyProbeFor(mission, soil, server, info, final)
    if probe.busy then return nil, "BUNDLE_PROBE_UNAVAILABLE" end
    probe.busy = true
    local loaded, loadWhy, origin, digest, organicSchema, generation = S.load(mission, registry, final)
    probe.busy = false
    if not unchanged() then return nil, not scalarCurrent() and "SCALAR_LATCHED" or "BUNDLE_AUTHORITY_CHANGED" end
    if loaded == true or loadWhy ~= "BUNDLE_ABSENT" then probe.present = true end
    if loaded ~= true then return nil, loadWhy end
    local hold = SoilFineGrid.holdState(registry)
    if hold == nil or hold.held then return nil, "BUNDLE_HELD" end
    local function recoverable()
        if origin == nil then return unchanged(), "BUNDLE_AUTHORITY_CHANGED" end
        local called, verified, failure = pcall(validateColdProvenance, soil, registry, origin, organicSchema)
        if not called or verified ~= true or not unchanged() then return nil, failure or "LEGACY_MIGRATION_CHANGED" end
        return true
    end
    local valid, invalid = recoverable()
    if not valid then return nil, invalid end

    local ok, session, reason = pcall(register, mission, soil, boundary, registry, nil, organicSchema)
    if not ok or session == nil then
        return nil, ok and reason or "BUNDLE_REGISTER_FAILED"
    end
    local joinedOwner = joined and joined[PARTICIPANT]
    local directGeneration
    valid, invalid = recoverable()
    if valid then
        -- Registration and the legacy scanner can run other save callbacks.
        -- Reopen the complete career image before making it visible.
        local stable
        if generation ~= nil then
            stable = function() return matchesCareerGeneration(final, registry, generation) end
            directGeneration = stable
        elseif origin ~= nil then
                stable, directGeneration = pinVerifiedFinalPair(boundary, final)
        end
        if origin ~= nil and stable == nil then
            valid, invalid = nil, "BUNDLE_FINAL_STORAGE_UNVERIFIED"
        else
            local checked, matches = pcall(matchesDigest, directory, registry, digest, generation)
            local storageCurrent = stable == nil or stable()
            if not unchanged() or (participants ~= nil and participants[PARTICIPANT] ~= session.spec)
                or (joined ~= nil and joined[PARTICIPANT] ~= joinedOwner) then
                valid, invalid = nil, "BUNDLE_AUTHORITY_CHANGED"
            elseif not checked or not matches or not storageCurrent then
                valid, invalid = nil, "BUNDLE_COLD_GENERATION_CHANGED"
            end
        end
    end
    if valid then
        local observedOwnership = bootOwnership[soil]
        if dailyRuns[registry] ~= nil and observedOwnership ~= nil
            and observedOwnership.server == server and observedOwnership.mission == mission
            and SoilFineGrid.notePermissionChange(registry, observedOwnership.farmland) ~= true then
            SoilFineGrid.markPermissionFault(registry, "BOOT_OWNERSHIP_HISTORY_UNVERIFIED")
        end
        if not unchanged() or (participants ~= nil and participants[PARTICIPANT] ~= session.spec)
            or (joined ~= nil and joined[PARTICIPANT] ~= joinedOwner) then
            valid, invalid = nil, "BUNDLE_AUTHORITY_CHANGED"
        elseif directGeneration ~= nil and not directGeneration() then
            valid, invalid = nil, "BUNDLE_COLD_GENERATION_CHANGED"
        end
    end
    if not valid then
        local cleaned, removed = pcall(boundary.unregister, boundary, PARTICIPANT, session.spec)
        if not cleaned or removed ~= true then return nil, "BUNDLE_REGISTER_CLEANUP_FAILED" end
        return nil, not scalarCurrent() and "SCALAR_LATCHED" or invalid
    end
    if dailyRuns[registry] ~= nil or dailyPages[registry] ~= nil then rawset(soil, "_fineDailyNpkOwned", true) end
    bootOwnership[soil] = nil
    sessions[soil] = session
    rawset(soil, "fineGridRegistry", registry)
    return registry, loadWhy
end

-- Entry used while the mission owner prepares the controller. A call does a
-- single migration step. First activation waits for the normal native save.
function S.prepareForMission(mission, soil, boundary)
    if mission == nil or g_currentMission ~= mission or g_server == nil
        or type(soil) ~= "table" or type(boundary) ~= "table" or boundary.mission ~= mission then
        return nil, "BUNDLE_AUTHORITY_UNAVAILABLE"
    end
    if scalarLatched(soil) then return nil, "SCALAR_LATCHED" end
    if soil.fineGridRegistry ~= nil then
        if S.isLiveRegistry(mission, soil, soil.fineGridRegistry) then return soil.fineGridRegistry end
        return nil, "BUNDLE_HELD"
    end
    local session = sessions[soil]
    if session ~= nil then
        if session.mission ~= mission then return nil, "BUNDLE_AUTHORITY_CHANGED" end
        if session.state == "UNAVAILABLE" then return nil, session.reason end
        if not session.pendingCurrent(boundary) or sessions[soil] ~= session then
            return nil, "LEGACY_MIGRATION_SAVE_OWNER_LOST"
        end
        return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE"
    end
    local migration = migrations[soil]
    if migration ~= nil then
        if migration.boundary ~= nil and migration.boundary ~= boundary and not migration.busy then
            migrations[soil], legacyReads[migration.registry] = nil, nil
            return nil, "LEGACY_MIGRATION_CHANGED"
        end
        local phase, result = S.stepLegacyMigration(mission, soil)
        if phase == nil then return nil, result end
        if phase == "READY" then
            local registered, failure = S.registerLegacyMigration(mission, soil, boundary)
            if not registered then return nil, failure end
            return nil, "LEGACY_MIGRATION_WAITING_FOR_SAVE"
        end
        return nil, "LEGACY_MIGRATION_" .. phase
    end
    local restored, reason = S.restoreForMission(mission, soil, boundary)
    if restored ~= nil then return restored end
    if reason ~= "BUNDLE_ABSENT" and reason ~= "MIGRATION_FIELD_CHANGED"
        and reason ~= "LEGACY_NUTRIENT_CHANGED" then return nil, reason end
    local winner, legacyCurrent = S.legacyLoadSource(mission, soil, boundary)
    if winner == nil then return nil, "LEGACY_LOAD_UNVERIFIED" end
    local started, failure = S.beginLegacyMigration(mission, soil, false, boundary, legacyCurrent)
    if not started then return nil, failure end
    return nil, "LEGACY_MIGRATION_STAGING"
end
end
