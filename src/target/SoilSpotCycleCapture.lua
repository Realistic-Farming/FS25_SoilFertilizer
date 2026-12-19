-- Server-private processing-time WorkArea witness for the dormant 2 m spot path.
-- HookManager does not install a consumer yet; this module cannot paint or debit.
SoilSpotCycleCapture = {}
SoilSpotCycleCapture.__index = SoilSpotCycleCapture

local function integer(n)
    return type(n) == "number" and n >= 1 and n % 1 == 0 and n < math.huge
end

local function finite(n)
    return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

-- Shared source-level classification for a native pass that used the last
-- available local/connected product. This is only a meter classification;
-- the receipt must still bind source, product, command, WorkAreas and CAS.
function SoilSpotCycleCapture.verifiedDryShort(meter, requested, sourceKind)
    return type(meter) == "table"
        and (sourceKind == "tank" or sourceKind == "connected")
        and finite(requested) and requested > 0
        and finite(meter.before) and finite(meter.after)
        and finite(meter.delta) and meter.delta > 0
        and meter.delta < requested - 1e-9
        and meter.after == 0 and meter.clampResidual == 0
        and meter.nativeActive == true
        and math.abs(meter.before - meter.delta) <= 1e-6
end

local function pack(...) return { n = select("#", ...), ... } end
local finishedTokens = setmetatable({}, { __mode = "k" })
local suppressionGrants = setmetatable({}, { __mode = "k" })
local commandSeals = setmetatable({}, { __mode = "k" })
commandSeals.late = setmetatable({}, { __mode = "k" })
local endFinalizers = setmetatable({}, { __mode = "k" })
local endOutcomes = setmetatable({}, { __mode = "k" })
local endMeters = setmetatable({}, { __mode = "k" })
local unresolvedPhysical = setmetatable({}, { __mode = "k" })
local tokenMeta = { __metatable = "SoilSpotEndedToken" }

local function copyArea(area)
    return { index = area.index, type = area.type,
        nativeResult = area.nativeResult and {
            changedArea = area.nativeResult.changedArea,
            totalArea = area.nativeResult.totalArea,
            nativePath = area.nativeResult.nativePath,
            unprovedPositive = area.nativeResult.unprovedPositive,
            suppressed = area.nativeResult.suppressed,
        } or nil,
        sweep = { start = { x = area.sweep.start.x, z = area.sweep.start.z },
            width = { x = area.sweep.width.x, z = area.sweep.width.z },
            height = { x = area.sweep.height.x, z = area.sweep.height.z } } }
end

local function snapshotPoint(node)
    if node == nil or type(getWorldTranslation) ~= "function" then return nil end
    local ok, x, _, z = pcall(getWorldTranslation, node)
    if not ok or not finite(x) or not finite(z) then return nil end
    return { x = x, z = z }
end

local function samePoint(a, b)
    return type(a) == "table" and type(b) == "table"
        and finite(a.x) and finite(a.z) and finite(b.x) and finite(b.z)
        and a.x == b.x and a.z == b.z
end

local function sameSweep(a, b)
    return type(a) == "table" and type(b) == "table"
        and samePoint(a.start, b.start)
        and samePoint(a.width, b.width) and samePoint(a.height, b.height)
end

local function currentSweep(area)
    if type(area) ~= "table" then return nil end
    local start, width, height = snapshotPoint(area.start),
        snapshotPoint(area.width), snapshotPoint(area.height)
    if start == nil or width == nil or height == nil then return nil end
    return { start = start, width = width, height = height }
end

local function denseAreas(areas)
    if type(areas) ~= "table" then return nil end
    local length = #areas
    for index in pairs(areas) do
        if not integer(index) or index > length then return nil end
    end
    for index = 1, length do
        local area = areas[index]
        if type(area) ~= "table" or area.index ~= index then return nil end
    end
    return length
end

local function gateValid(area, record)
    if type(HookManager) ~= "table"
        or type(HookManager.workAreaRecord) ~= "function" then return false end
    local ok, live = pcall(HookManager.workAreaRecord, area, "processSprayerArea")
    return ok and live == record
        and type(HookManager.SPRAYER_GATE_SITE) == "string"
        and type(record) == "table" and record.active == true
        and record.site == HookManager.SPRAYER_GATE_SITE
        and type(record.wrapper) == "function"
        and type(record.predecessor) == "function"
        and type(WorkAreaType) == "table"
        and area.type == WorkAreaType.SPRAYER
        and area.functionName == "processSprayerArea"
        and area.processingFunction == record.wrapper
end

function SoilSpotCycleCapture.new()
    local capture = setmetatable({ active = setmetatable({}, { __mode = "k" }),
        nextSequence = setmetatable({}, { __mode = "k" }),
        terminal = setmetatable({}, { __mode = "k" }),
        faults = setmetatable({}, { __mode = "k" }),
        admissionSlots = setmetatable({}, { __mode = "k" }) }, SoilSpotCycleCapture)
    unresolvedPhysical[capture] = setmetatable({}, { __mode = "k" })
    return capture
end

-- The permanent native-end wrapper may invoke only this Soil-owned finalizer.
-- It closes the capture and stores an opaque token; it cannot drain product,
-- paint a map, change money or publish Soil. Physical work needs a later,
-- separately metered transaction bound to this outcome.
function SoilSpotCycleCapture.makeEndFinalizer(capture)
    if type(capture) ~= "table" or getmetatable(capture) ~= SoilSpotCycleCapture then
        return nil
    end
    local outcomes = endOutcomes[capture]
    if outcomes == nil then
        outcomes = setmetatable({}, { __mode = "k" })
        endOutcomes[capture] = outcomes
    end
    -- Bind the exact installed native-end wrapper's private consumer when this
    -- finalizer is created. A later public-field swap cannot inject a meter.
    local consume = type(HookManager) == "table"
        and HookManager.consumeSprayerSpotNativeEndEvidence or nil
    local finalizer = function(_, vehicle, receipt)
        if type(consume) ~= "function" then return false end
        local ok, meter = pcall(consume, receipt, capture, vehicle)
        if not ok or type(meter) ~= "table"
            or type(meter.source) ~= "table"
            or not integer(meter.index) or not integer(meter.fillType)
            or not finite(meter.before) or not finite(meter.after)
            or not finite(meter.delta) or meter.delta < 0
            or not finite(meter.commanded) or meter.commanded < 0
            or not finite(meter.clampResidual) or meter.clampResidual < 0
            or meter.clampResidual >= 1e-5
            or type(meter.nativeActive) ~= "boolean"
            or math.abs((meter.before - meter.after) - meter.delta) > 1e-6 then
            return false
        end
        local token, reason = SoilSpotCycleCapture.finishForReceipt(capture, vehicle)
        if token == nil and reason ~= "NO_ADMITTED_WORK" then return false end
        local closedToken
        if reason == "NO_ADMITTED_WORK" then
            -- The admitted set was empty. Only a private, physically empty
            -- native end may create a zero-work receipt; retain the existing
            -- nil positive token for every caller of the ordinary outcome.
            if meter.commanded ~= 0 or meter.delta ~= 0
                or meter.clampResidual ~= 0 or meter.nativeActive then
                if meter.delta > 0 then
                    -- Preserve the actual source loss as an incident, never
                    -- as an application receipt. Returning false keeps the
                    -- end wrapper held while a future durable controller
                    -- reconciles this one-use private measurement.
                    local incident = setmetatable({}, tokenMeta)
                    finishedTokens[incident] = { capture = capture,
                        vehicle = vehicle,
                        sequence = capture.nextSequence[vehicle],
                        units = {}, noAdmitted = true }
                    endMeters[incident] = { capture = capture,
                        vehicle = vehicle,
                        sequence = capture.nextSequence[vehicle],
                        meter = meter,
                        journalReservation = meter.journalReservation }
                    -- Claiming the one-use token is not reconciliation. Keep
                    -- this vehicle unavailable across takeEndOutcome and
                    -- takePhysicalReceipt until a future durable controller
                    -- explicitly resolves the observed physical loss.
                    unresolvedPhysical[capture][vehicle] = {
                        sequence = capture.nextSequence[vehicle],
                        reason = "NO_ADMITTED_WORK_PHYSICAL_LOSS" }
                    outcomes[vehicle] = { token = incident,
                        reason = "NO_ADMITTED_WORK_PHYSICAL_LOSS" }
                end
                return false
            end
            closedToken = setmetatable({}, tokenMeta)
            finishedTokens[closedToken] = { capture = capture,
                vehicle = vehicle, sequence = capture.nextSequence[vehicle],
                units = {}, closedNoWork = true,
                suppressionVerified = true }
            endMeters[closedToken] = { capture = capture,
                vehicle = vehicle, sequence = capture.nextSequence[vehicle],
                meter = meter,
                journalReservation = meter.journalReservation }
        end
        if token ~= nil then
            endMeters[token] = { capture = capture, vehicle = vehicle,
                sequence = capture.nextSequence[vehicle], meter = meter,
                journalReservation = meter.journalReservation }
        end
        outcomes[vehicle] = { token = token, closedToken = closedToken,
            reason = reason }
        return true
    end
    endFinalizers[finalizer] = { capture = capture, consumer = consume }
    return finalizer
end

function SoilSpotCycleCapture.endFinalizerOwner(finalizer)
    local row = endFinalizers[finalizer]
    return row and row.capture or nil
end

function SoilSpotCycleCapture.endFinalizerConsumer(finalizer)
    local row = endFinalizers[finalizer]
    return row and row.consumer or nil
end

function SoilSpotCycleCapture.takeEndOutcome(capture, vehicle)
    local outcomes = endOutcomes[capture]
    local outcome = outcomes and outcomes[vehicle] or nil
    if outcome ~= nil then outcomes[vehicle] = nil end
    return outcome
end

function SoilSpotCycleCapture:faultFor(vehicle)
    return type(vehicle) == "table" and self.faults[vehicle] or nil
end

local function terminalCopy(hold)
    local units = {}
    for i, unit in ipairs(hold.units) do units[i] = copyArea(unit) end
    return { sequence = hold.sequence, reason = hold.reason,
        nativeMayHaveRun = hold.nativeMayHaveRun, units = units }
end

function SoilSpotCycleCapture:terminalFor(vehicle)
    local hold = type(vehicle) == "table" and self.terminal[vehicle] or nil
    return hold and terminalCopy(hold) or nil
end

local function holdCycle(self, vehicle, cycle)
    if self.terminal[vehicle] == nil then
        self.terminal[vehicle] = { sequence = cycle.sequence,
            reason = cycle.poisoned or "END_EVENT_MISSING",
            nativeMayHaveRun = cycle.nativeMayHaveRun == true, units = cycle.units }
    end
    self.active[vehicle] = nil
    return terminalCopy(self.terminal[vehicle])
end

-- Only the future controller may call this after recording the terminal hold
-- in its durable receipt. A bare reset never clears uncertain physical work.
function SoilSpotCycleCapture:releaseTerminal(vehicle, sequence, durableReceiptId)
    local hold = type(vehicle) == "table" and self.terminal[vehicle] or nil
    if hold == nil or hold.sequence ~= sequence or type(durableReceiptId) ~= "string"
        or durableReceiptId == "" then return false end
    self.terminal[vehicle] = nil
    return true
end

-- Called by a future start hook. The sequence is private to the server vehicle,
-- not a client/g_time value; an unfinished cycle cannot be silently replaced.
function SoilSpotCycleCapture:begin(vehicle)
    if type(vehicle) ~= "table" or vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    if self.faults[vehicle] ~= nil then return nil, self.faults[vehicle] end
    if unresolvedPhysical[self] ~= nil
        and unresolvedPhysical[self][vehicle] ~= nil then
        return nil, "UNRESOLVED_PHYSICAL_INCIDENT"
    end
    local outcomes = endOutcomes[self]
    if outcomes ~= nil and outcomes[vehicle] ~= nil then
        return nil, "PRIOR_END_UNCLAIMED"
    end
    local prior = self.active[vehicle]
    if prior ~= nil then
        -- A new unconditional start is the only recovery boundary available
        -- when the engine skipped onEnd after a later callback threw. Treat
        -- even an apparently healthy unfinished cycle as uncertain.
        local hold = holdCycle(self, vehicle, prior)
        return nil, "PRIOR_CYCLE_HELD", hold
    end
    if self.terminal[vehicle] ~= nil then
        return nil, "PRIOR_CYCLE_HELD", terminalCopy(self.terminal[vehicle])
    end
    local sequence = (self.nextSequence[vehicle] or 0) + 1
    self.nextSequence[vehicle] = sequence
    self.active[vehicle] = { sequence = sequence, mission = g_currentMission,
        units = {}, seen = {}, admitted = {} }
    return sequence
end

function SoilSpotCycleCapture:poison(vehicle, why)
    local cycle = type(vehicle) == "table" and self.active[vehicle] or nil
    if cycle == nil then return false end
    cycle.poisoned = cycle.poisoned or why or "CAPTURE_FAILED"
    return true
end

-- Install before a work cycle. Native WorkArea calls preprocessing only after
-- its active/access branch. Keep the exact optional predecessor, including nil.
-- A future controller must validate these identities before start and at end.
function SoilSpotCycleCapture:attachAdmissions(vehicle, gateSet)
    if type(vehicle) ~= "table" or vehicle.isServer ~= true
        or self.active[vehicle] ~= nil or self.admissionSlots[vehicle] ~= nil then
        return nil, "ADMISSION_UNAVAILABLE"
    end
    local areas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
    local length = denseAreas(areas)
    if length == nil or WorkAreaType == nil or type(gateSet) ~= "table" then
        return nil, "ADMISSION_UNAVAILABLE"
    end
    local slots = {}
    for index = 1, length do
        local area = areas[index]
        if area.functionName == "processSprayerArea" then
            if area.type ~= WorkAreaType.SPRAYER
                or not gateValid(area, gateSet[index]) then
                return nil, "ADMISSION_UNAVAILABLE"
            end
            local previous = area.preprocessingFunction
            if previous ~= nil and type(previous) ~= "function" then
                return nil, "ADMISSION_UNAVAILABLE"
            end
            slots[index] = { area = area, predecessor = previous,
                gate = gateSet[index], active = true }
        end
    end
    for index in pairs(gateSet) do
        if slots[index] == nil then return nil, "ADMISSION_UNAVAILABLE" end
    end
    if next(slots) == nil then return nil, "ADMISSION_UNAVAILABLE" end
    for index, slot in pairs(slots) do
        local wrapper = function(v, area, dt, ...)
            local previous = slot.predecessor
            local result = previous and pack(pcall(previous, v, area, dt, ...)) or nil
            if result ~= nil and not result[1] then
                self:poison(v, "PREPROCESSOR_FAILED")
                error(result[2], 0)
            end
            local cycle = self.active[v]
            if slot.active and cycle ~= nil then
                local sealed = cycle.suppression and cycle.suppression.expected[index]
                    or commandSeals[cycle] and commandSeals[cycle][index]
                local sweep = currentSweep(area)
                if v ~= vehicle or area ~= slot.area or sealed == nil
                    or sealed.area ~= area or sweep == nil
                    or not sameSweep(sweep, sealed.sweep)
                    or not gateValid(area, slot.gate)
                    or cycle.admitted[index] ~= nil then
                    self:poison(v, "ADMISSION_UNAVAILABLE")
                    error("ADMISSION_GATE_CHANGED", 0)
                else
                    cycle.admitted[index] = { area = area, sweep = sweep,
                        gate = slot.gate }
                end
            end
            if result ~= nil then return unpack(result, 2, result.n) end
        end
        slot.wrapper = wrapper
    end
    local installed = {}
    for index = 1, length do
        local slot = slots[index]
        if slot ~= nil then
            local ok = pcall(function() slot.area.preprocessingFunction = slot.wrapper end)
            if not ok or slot.area.preprocessingFunction ~= slot.wrapper then
                for _, candidate in pairs(slots) do candidate.active = false end
                for _, prior in ipairs(installed) do
                    if prior.area.preprocessingFunction == prior.wrapper then
                        pcall(function()
                            prior.area.preprocessingFunction = prior.predecessor
                        end)
                    end
                end
                self.admissionSlots[vehicle] = slots
                return nil, "ADMISSION_UNAVAILABLE"
            end
            installed[#installed + 1] = slot
        end
    end
    self.admissionSlots[vehicle] = slots
    return true
end

function SoilSpotCycleCapture:detachAdmissions(vehicle)
    if self.active[vehicle] ~= nil then return false end
    local slots = self.admissionSlots[vehicle]
    if slots == nil then return false end
    local retained = false
    for _, slot in pairs(slots) do
        slot.active = false
        if slot.status ~= "restored" then
            if slot.area.preprocessingFunction == slot.wrapper then
                local ok = pcall(function()
                    slot.area.preprocessingFunction = slot.predecessor
                end)
                if ok and slot.area.preprocessingFunction == slot.predecessor then
                    slot.status = "restored"
                else
                    slot.status = "retained"
                end
            elseif slot.area.preprocessingFunction == slot.predecessor then
                slot.status = "restored"
            else
                slot.status = "retained"
            end
        end
        if slot.status ~= "restored" then
            retained = true
        end
    end
    if retained then return false, "ADMISSION_RETAINED" end
    self.admissionSlots[vehicle] = nil
    return true
end

-- A no-admission receipt may be opened only for the complete WorkArea set
-- sealed by the current server cycle. The end finalizer rechecks this seal
-- after native end; this pre-work check cannot itself claim physical zero.
function SoilSpotCycleCapture:sealedNoWorkSet(vehicle, areas)
    local cycle = type(vehicle) == "table" and type(self.active) == "table"
        and self.active[vehicle] or nil
    local seal = type(cycle) == "table"
        and type(cycle.suppression) == "table" and cycle.suppression or nil
    local privateGrant = seal and suppressionGrants[seal.grant] or nil
    local slots = type(self.admissionSlots) == "table"
        and self.admissionSlots[vehicle] or nil
    local spec = type(vehicle) == "table" and vehicle.spec_workArea or nil
    local current = type(spec) == "table" and spec.workAreas or nil
    if seal == nil or privateGrant == nil
        or privateGrant.capture ~= self or privateGrant.vehicle ~= vehicle
        or privateGrant.sequence ~= cycle.sequence
        or privateGrant.expected ~= seal.expected
        or type(seal.expected) ~= "table"
        or type(privateGrant.snapshot) ~= "table"
        or not seal.admissionMode or cycle.poisoned ~= nil
        or cycle.nativeMayHaveRun or type(cycle.units) ~= "table"
        or next(cycle.units) ~= nil or type(cycle.admitted) ~= "table"
        or next(cycle.admitted) ~= nil or type(areas) ~= "table"
        or type(slots) ~= "table" or denseAreas(current) == nil then
        return false
    end
    local byIndex, count, areaCount = {}, 0, 0
    for index, area in pairs(areas) do
        if not integer(index) or type(area) ~= "table"
            or not integer(area.nativeIndex) then return false end
        if byIndex[area.nativeIndex] ~= nil then return false end
        byIndex[area.nativeIndex] = area
        areaCount = areaCount + 1
    end
    for index, saved in pairs(seal.expected) do
        local area, slot, original = byIndex[index], slots[index],
            privateGrant.snapshot[index]
        if not integer(index) or type(saved) ~= "table"
            or type(original) ~= "table" or type(slot) ~= "table"
            or type(saved.area) ~= "table" or type(area) ~= "table"
            or saved.area ~= original.area or saved.index ~= original.index
            or saved.type ~= original.type
            or type(saved.sweep) ~= "table"
            or not sameSweep(saved.sweep, original.sweep)
            or area.workArea ~= saved.area or area.nativeIndex ~= index
            or slot.active ~= true or slot.area ~= saved.area
            or current[index] ~= saved.area
            or saved.area.index ~= saved.index
            or saved.area.type ~= saved.type
            or saved.area.preprocessingFunction ~= slot.wrapper
            or not gateValid(saved.area, slot.gate)
            or not sameSweep(currentSweep(saved.area), original.sweep)
            or not sameSweep(area.sweep, original.sweep) then return false end
        count = count + 1
    end
    for index in pairs(privateGrant.snapshot) do
        if seal.expected[index] == nil then return false end
    end
    for index, area in pairs(current) do
        if type(area) == "table" and area.functionName == "processSprayerArea"
            and seal.expected[index] == nil then return false end
    end
    return areaCount == count and count == seal.count
end

-- A sealed, read-only gate lookup for a whole current Sprayer WorkArea set.
-- The future controller must bind its command and farm/source epoch before
-- requesting this grant; this primitive alone cannot authorize a debit.
function SoilSpotCycleCapture:sealSuppression(vehicle)
    local cycle = type(vehicle) == "table" and self.active[vehicle] or nil
    if vehicle == nil or vehicle.isServer ~= true or cycle == nil
        or cycle.poisoned or cycle.suppression ~= nil or #cycle.units ~= 0 then
        return nil, "SUPPRESSION_UNAVAILABLE"
    end
    local areas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
    if type(areas) ~= "table" or WorkAreaType == nil then
        return nil, "SUPPRESSION_UNAVAILABLE"
    end
    local length = denseAreas(areas)
    if length == nil then return nil, "SUPPRESSION_UNAVAILABLE" end
    local attached = self.admissionSlots[vehicle]
    local expected, count = {}, 0
    for index = 1, length do
        local area = areas[index]
        if (attached ~= nil and attached[index] ~= nil)
            or (attached == nil and area.type == WorkAreaType.SPRAYER) then
            local sweep = currentSweep(area)
            if sweep == nil then return nil, "SUPPRESSION_UNAVAILABLE" end
            expected[index], count = { area = area, index = index,
                type = area.type, sweep = sweep }, count + 1
        end
    end
    if count == 0 then return nil, "SUPPRESSION_UNAVAILABLE" end
    local grant = {}
    if attached ~= nil then
        for index = 1, length do
            if areas[index].functionName == "processSprayerArea"
                and attached[index] == nil then
                return nil, "ADMISSION_UNAVAILABLE"
            end
        end
        for index, sealed in pairs(expected) do
            local slot = attached[index]
            if slot == nil or not slot.active or slot.area ~= sealed.area
                or sealed.type ~= WorkAreaType.SPRAYER
                or slot.area.preprocessingFunction ~= slot.wrapper
                or not gateValid(slot.area, slot.gate) then
                return nil, "ADMISSION_UNAVAILABLE"
            end
        end
    end
    cycle.suppression = { grant = grant, expected = expected, count = count,
        admissionMode = attached ~= nil }
    local snapshot = {}
    for index, saved in pairs(expected) do
        snapshot[index] = { area = saved.area, index = saved.index,
            type = saved.type, sweep = {
                start = { x = saved.sweep.start.x, z = saved.sweep.start.z },
                width = { x = saved.sweep.width.x, z = saved.sweep.width.z },
                height = { x = saved.sweep.height.x, z = saved.sweep.height.z } } }
    end
    suppressionGrants[grant] = { capture = self, vehicle = vehicle,
        sequence = cycle.sequence, expected = expected, snapshot = snapshot }
    return grant
end

-- At Sprayer end entry, after WorkArea's sequential active/access loop, this
-- private witness accounts for every configured gate without rerunning those
-- gates. It is a planning snapshot, not a permit or physical receipt.
commandSeals.completedAdmission = function(capture, vehicle)
    local cycle = type(vehicle) == "table" and capture.active[vehicle] or nil
    local suppression = cycle and cycle.suppression or nil
    local grant = suppression and suppressionGrants[suppression.grant] or nil
    local areas = vehicle and vehicle.spec_workArea
        and vehicle.spec_workArea.workAreas or nil
    local length = denseAreas(areas)
    local slots = capture.admissionSlots[vehicle]
    if vehicle == nil or vehicle.isServer ~= true or g_server == nil
        or g_currentMission == nil or cycle == nil
        or cycle.mission ~= g_currentMission or cycle.poisoned ~= nil
        or cycle.nativeMayHaveRun or commandSeals[cycle] ~= nil
        or suppression == nil or not suppression.admissionMode
        or grant == nil or grant.capture ~= capture or grant.vehicle ~= vehicle
        or grant.sequence ~= cycle.sequence
        or grant.expected ~= suppression.expected
        or type(grant.snapshot) ~= "table"
        or type(slots) ~= "table" or length == nil
        or type(suppression.expected) ~= "table" then
        return nil, "LATE_ADMISSION_UNAVAILABLE"
    end
    local snapshot, count, admittedCount = {}, 0, 0
    for index = 1, length do
        local area = areas[index]
        local expected, original, slot = suppression.expected[index],
            grant.snapshot[index], slots[index]
        local admitted, seen = cycle.admitted[index], cycle.seen[index]
        if area.functionName == "processSprayerArea" then
            local sweep = currentSweep(area)
            if expected == nil or original == nil
                or original.area ~= area or original.index ~= index
                or original.type ~= area.type
                or not sameSweep(original.sweep, expected.sweep)
                or expected.area ~= area
                or expected.index ~= index or expected.type ~= area.type
                or sweep == nil or not sameSweep(sweep, expected.sweep)
                or slot == nil or not slot.active or slot.area ~= area
                or area.preprocessingFunction ~= slot.wrapper
                or not gateValid(area, slot.gate)
                or (admitted == nil) ~= (seen == nil) then
                return nil, "LATE_ADMISSION_CHANGED"
            end
            if admitted ~= nil then
                local result = seen and seen.nativeResult
                if admitted.area ~= area or admitted.gate ~= slot.gate
                    or not sameSweep(admitted.sweep, sweep)
                    or seen.workArea ~= area or seen.index ~= index
                    or seen.type ~= area.type
                    or not sameSweep(seen.sweep, sweep)
                    or type(result) ~= "table"
                    or result.suppressed ~= true or result.nativePath ~= false
                    or result.changedArea ~= 0 or result.totalArea ~= 0 then
                    return nil, "LATE_ADMISSION_INCOMPLETE"
                end
                admittedCount = admittedCount + 1
            end
            count = count + 1
            snapshot[#snapshot + 1] = { index = index, workArea = area,
                sweep = copyArea(expected).sweep, admitted = admitted ~= nil }
        elseif expected ~= nil or slot ~= nil or seen ~= nil
            or admitted ~= nil then
            return nil, "LATE_ADMISSION_CHANGED"
        end
    end
    if count ~= suppression.count then
        return nil, "LATE_ADMISSION_CHANGED"
    end
    for index in pairs(suppression.expected) do
        if not integer(index) or index > length then
            return nil, "LATE_ADMISSION_CHANGED"
        end
    end
    for index in pairs(grant.snapshot) do
        if not integer(index) or index > length
            or suppression.expected[index] == nil then
            return nil, "LATE_ADMISSION_CHANGED"
        end
    end
    for index in pairs(cycle.seen) do
        if not integer(index) or index > length
            or suppression.expected[index] == nil then
            return nil, "LATE_ADMISSION_INCOMPLETE"
        end
    end
    for index in pairs(cycle.admitted) do
        if not integer(index) or index > length
            or suppression.expected[index] == nil then
            return nil, "LATE_ADMISSION_INCOMPLETE"
        end
    end
    local unitCount = 0
    for index, unit in pairs(cycle.units) do
        if not integer(index) or index > #cycle.units
            or type(unit) ~= "table" or not integer(unit.index)
            or cycle.seen[unit.index] ~= unit then
            return nil, "LATE_ADMISSION_INCOMPLETE"
        end
        unitCount = unitCount + 1
    end
    if unitCount ~= admittedCount then
        return nil, "LATE_ADMISSION_INCOMPLETE"
    end
    return { sequence = cycle.sequence, areas = snapshot,
        admittedCount = admittedCount }
end

function SoilSpotCycleCapture:lateAdmissionSnapshot(vehicle)
    return commandSeals.completedAdmission(self, vehicle)
end

-- The final fallback rate is sealed only after this complete real admission
-- witness. The earlier prework seal remains reserved for native application.
function SoilSpotCycleCapture:sealLateFallbackCommand(vehicle, units,
        expectedSequence, expectedAreas)
    local snapshot, reason = commandSeals.completedAdmission(self, vehicle)
    local cycle = vehicle and self.active[vehicle] or nil
    if snapshot == nil then return nil, reason end
    if snapshot.admittedCount == 0 then return nil, "NO_ADMITTED_WORK" end
    if snapshot.sequence ~= expectedSequence or commandSeals.late[cycle] ~= nil
        or type(units) ~= "table" or type(expectedAreas) ~= "table"
        or #units ~= #snapshot.areas or #expectedAreas ~= #snapshot.areas then
        return nil, "LATE_COMMAND_UNAVAILABLE"
    end
    local byUnit, byExpected = {}, {}
    for _, unit in ipairs(units) do
        if type(unit) ~= "table" or not integer(unit.index)
            or byUnit[unit.index] ~= nil then
            return nil, "LATE_COMMAND_MISMATCH"
        end
        byUnit[unit.index] = unit
    end
    for _, expected in ipairs(expectedAreas) do
        if type(expected) ~= "table" or not integer(expected.nativeIndex)
            or byExpected[expected.nativeIndex] ~= nil then
            return nil, "LATE_COMMAND_MISMATCH"
        end
        byExpected[expected.nativeIndex] = expected
    end
    local sealed, positive = {}, 0
    for i, area in ipairs(snapshot.areas) do
        local unit, expected = byUnit[area.index], byExpected[area.index]
        if type(unit) ~= "table" or type(expected) ~= "table"
            or unit.index ~= area.index or expected.nativeIndex ~= area.index
            or type(unit.id) ~= "string" or unit.id == ""
            or unit.id ~= expected.id
            or expected.workArea ~= area.workArea
            or not sameSweep(unit.sweep, area.sweep)
            or not sameSweep(expected.sweep, area.sweep)
            or not finite(unit.rate) or unit.rate < 0
            or (unit.rate > 0 and not area.admitted) then
            return nil, "LATE_COMMAND_MISMATCH"
        end
        sealed[i] = { id = unit.id, index = area.index, area = area.workArea,
            sweep = area.sweep, admitted = area.admitted,
            rate = unit.rate }
        if unit.rate > 0 then positive = positive + 1 end
    end
    for key in pairs(units) do
        if not integer(key) or key > #snapshot.areas then
            return nil, "LATE_COMMAND_MISMATCH"
        end
    end
    for key in pairs(expectedAreas) do
        if not integer(key) or key > #snapshot.areas then
            return nil, "LATE_COMMAND_MISMATCH"
        end
    end
    commandSeals.late[cycle] = { mission = g_currentMission,
        vehicle = vehicle, sequence = snapshot.sequence,
        units = sealed, positive = positive }
    return { positive = positive, admitted = snapshot.admittedCount }
end

-- The receipt binds one immutable server command after agronomic decision and
-- before any processing callback. A zero-rate admitted unit must not reach its
-- native predecessor merely because a sibling unit has a positive rate.
function SoilSpotCycleCapture:sealCommandUnits(vehicle, units,
    expectedSequence, expectedAreas)
    local cycle = type(vehicle) == "table" and self.active[vehicle] or nil
    local areas = type(vehicle) == "table" and vehicle.spec_workArea
        and vehicle.spec_workArea.workAreas or nil
    local length = denseAreas(areas)
    if vehicle == nil or vehicle.isServer ~= true or cycle == nil
        or cycle.poisoned or cycle.sequence ~= expectedSequence
        or #cycle.units ~= 0
        or commandSeals[cycle] ~= nil or length == nil
        or type(WorkAreaType) ~= "table"
        or type(units) ~= "table" or type(expectedAreas) ~= "table" then
        return nil, "COMMAND_SEAL_UNAVAILABLE"
    end
    local slots = self.admissionSlots[vehicle]
    if type(slots) ~= "table" then return nil, "ADMISSION_UNAVAILABLE" end
    local expectedByIndex = {}
    for _, expected in ipairs(expectedAreas) do
        if type(expected) ~= "table" or not integer(expected.nativeIndex)
            or expectedByIndex[expected.nativeIndex] ~= nil then
            return nil, "COMMAND_SEAL_UNAVAILABLE"
        end
        expectedByIndex[expected.nativeIndex] = expected
    end
    local count, seal = 0, {}
    for key, unit in pairs(units) do
        if not integer(key) or key > #units or type(unit) ~= "table"
            or not integer(unit.index) or unit.index > length
            or not finite(unit.rate) or unit.rate < 0
            or seal[unit.index] ~= nil then
            return nil, "COMMAND_SEAL_UNAVAILABLE"
        end
        local area = areas[unit.index]
        local expected = expectedByIndex[unit.index]
        local slot = slots[unit.index]
        local sweep = currentSweep(area)
        if expected == nil or expected.id ~= unit.id
            or expected.workArea ~= area
            or expected.nativeIndex ~= unit.index
            or not sameSweep(expected.sweep, unit.sweep)
            or area.type ~= WorkAreaType.SPRAYER or sweep == nil
            or not sameSweep(sweep, unit.sweep)
            or slot == nil or not slot.active or slot.area ~= area
            or area.preprocessingFunction ~= slot.wrapper
            or not gateValid(area, slot.gate) then
            return nil, "ADMISSION_UNAVAILABLE"
        end
        seal[unit.index] = { area = area, index = unit.index,
            type = area.type, sweep = sweep, closed = unit.rate == 0,
            slot = slot, gate = slot.gate }
        count = count + 1
    end
    if count == 0 or count ~= #units or count ~= #expectedAreas then
        return nil, "COMMAND_SEAL_UNAVAILABLE"
    end
    commandSeals[cycle] = seal
    return true
end

-- Must run from processSprayerArea itself, after WorkArea's active/access gate and
-- before any native paint. This is a candidate sweep, not proof of paint/debit.
function SoilSpotCycleCapture:captureProcessing(vehicle, workArea)
    if type(vehicle) ~= "table" or vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    local cycle = self.active[vehicle]
    if cycle == nil then return nil, "NO_CYCLE" end
    if cycle.poisoned then return nil, cycle.poisoned end
    local function refuse(why)
        self:poison(vehicle, why)
        return nil, why
    end
    local areas = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
    if type(areas) ~= "table" or type(workArea) ~= "table"
        or not integer(workArea.index) or areas[workArea.index] ~= workArea then
        return refuse("WORKAREA_IDENTITY")
    end
    if WorkAreaType == nil or workArea.type ~= WorkAreaType.SPRAYER then
        return refuse("WORKAREA_TYPE")
    end
    if cycle.seen[workArea.index] then return refuse("DUPLICATE_WORKAREA") end
    local start = snapshotPoint(workArea.start)
    local width = snapshotPoint(workArea.width)
    local height = snapshotPoint(workArea.height)
    if start == nil or width == nil or height == nil then return refuse("SWEEP_UNAVAILABLE") end
    local unit = { index = workArea.index, type = workArea.type, workArea = workArea,
        sweep = { start = start, width = width, height = height } }
    cycle.units[#cycle.units + 1] = unit
    cycle.seen[workArea.index] = unit
    return copyArea(unit)
end

-- Called only after the saved processing function returns. Positive native total
-- area plus active wap is evidence that the native path ran, not a litre receipt.
-- Zero/zero remains an unproved early-return candidate even if a prior WorkArea
-- already set wap.isActive for the shared vehicle cycle.
function SoilSpotCycleCapture:recordResult(vehicle, workArea, changedArea, totalArea, nativeActive)
    if type(vehicle) ~= "table" or vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    local cycle = self.active[vehicle]
    if cycle == nil then return nil, "NO_CYCLE" end
    if cycle.poisoned then return nil, cycle.poisoned end
    local index = type(workArea) == "table" and workArea.index or nil
    local unit = integer(index) and cycle.seen[index] or nil
    if unit == nil or unit.workArea ~= workArea or unit.nativeResult ~= nil or not finite(changedArea)
        or not finite(totalArea) or changedArea < 0 or totalArea < 0
        or changedArea > totalArea then
        self:poison(vehicle, "NATIVE_RESULT_INVALID")
        return nil, "NATIVE_RESULT_INVALID"
    end
    if not samePoint(unit.sweep.start, snapshotPoint(workArea.start))
        or not samePoint(unit.sweep.width, snapshotPoint(workArea.width))
        or not samePoint(unit.sweep.height, snapshotPoint(workArea.height)) then
        self:poison(vehicle, "SWEEP_CHANGED")
        return nil, "SWEEP_CHANGED"
    end
    unit.nativeResult = { changedArea = changedArea, totalArea = totalArea,
        nativePath = totalArea > 0 and nativeActive == true,
        unprovedPositive = totalArea > 0 and nativeActive ~= true }
    if unit.nativeResult.unprovedPositive then self:poison(vehicle, "NATIVE_PATH_UNPROVED") end
    return copyArea(unit)
end

-- Only the future WorkArea-site installer may use this wrapper. A failed
-- pre-paint capture suppresses the predecessor; a thrown predecessor poisons
-- the cycle and propagates its original error for the owner to handle.
function SoilSpotCycleCapture.wrapProcessor(capture, predecessor, isArmed, suppressionGrant)
    assert(type(predecessor) == "function", "predecessor required")
    return function(vehicle, workArea, dt, ...)
        if type(vehicle) ~= "table" or vehicle.isServer ~= true then
            return predecessor(vehicle, workArea, dt, ...)
        end
        if capture.active[vehicle] == nil then
            if capture.terminal[vehicle] ~= nil then return 0, 0 end
            if type(isArmed) ~= "function" then
                capture.faults[vehicle] = capture.faults[vehicle] or "ARM_STATE_UNAVAILABLE"
                return 0, 0
            end
            local ok, armed = pcall(isArmed, vehicle)
            if not ok or type(armed) ~= "boolean" then
                capture.faults[vehicle] = capture.faults[vehicle] or "ARM_STATE_UNAVAILABLE"
                return 0, 0
            end
            if armed then
                capture.faults[vehicle] = capture.faults[vehicle] or "ARMED_NO_CYCLE"
                return 0, 0
            end
            return predecessor(vehicle, workArea, dt, ...)
        end
        local candidate = capture:captureProcessing(vehicle, workArea)
        if candidate == nil then return 0, 0 end
        local cycle = capture.active[vehicle]
        local commanded = commandSeals[cycle]
        if commanded ~= nil then
            local saved = commanded[workArea.index]
            local slot = capture.admissionSlots[vehicle]
                and capture.admissionSlots[vehicle][workArea.index] or nil
            local admitted = cycle.admitted[workArea.index]
            if saved == nil or saved.area ~= workArea
                or saved.index ~= workArea.index or saved.type ~= workArea.type
                or not sameSweep(saved.sweep, candidate.sweep)
                or slot == nil or slot ~= saved.slot
                or not slot.active or slot.area ~= workArea
                or workArea.preprocessingFunction ~= slot.wrapper
                or not gateValid(workArea, saved.gate)
                or admitted == nil or admitted.area ~= workArea
                or admitted.gate ~= saved.gate
                or not sameSweep(admitted.sweep, candidate.sweep) then
                capture:poison(vehicle, "ADMISSION_UNAVAILABLE")
                return 0, 0
            end
            if saved.closed and suppressionGrant == nil then
                cycle.seen[workArea.index].nativeResult = {
                    changedArea = 0, totalArea = 0,
                    nativePath = false, suppressed = true }
                return 0, 0
            end
        end
        if suppressionGrant ~= nil then
            local grant = suppressionGrants[suppressionGrant]
            local cycle = capture.active[vehicle]
            if grant == nil or grant.capture ~= capture or grant.vehicle ~= vehicle
                or grant.sequence ~= cycle.sequence
                or cycle.suppression == nil or cycle.suppression.grant ~= suppressionGrant
                or grant.expected[workArea.index] == nil
                or grant.expected[workArea.index].area ~= workArea then
                capture:poison(vehicle, "SUPPRESSION_UNAVAILABLE")
                return 0, 0
            end
            local unit = cycle.seen[workArea.index]
            local sealed = grant.expected[workArea.index]
            if cycle.suppression.admissionMode then
                local admitted = cycle.admitted[workArea.index]
                if admitted == nil or admitted.area ~= workArea
                    or not sameSweep(admitted.sweep, unit.sweep)
                    or not gateValid(workArea, admitted.gate) then
                    capture:poison(vehicle, "ADMISSION_UNAVAILABLE")
                    return 0, 0
                end
            end
            if unit.index ~= sealed.index or unit.type ~= sealed.type
                or not sameSweep(unit.sweep, sealed.sweep) then
                capture:poison(vehicle, "SUPPRESSION_UNAVAILABLE")
                return 0, 0
            end
            unit.nativeResult = { changedArea = 0, totalArea = 0,
                nativePath = false, suppressed = true }
            return 0, 0
        end
        capture.active[vehicle].nativeMayHaveRun = true
        local outcome = pack(pcall(predecessor, vehicle, workArea, dt, ...))
        if not outcome[1] then
            capture:poison(vehicle, "NATIVE_PROCESSING_FAILED")
            error(outcome[2], 0)
        end
        local count = outcome.n
        local changedArea, totalArea = outcome[2], outcome[3]
        local wap = vehicle.spec_sprayer and vehicle.spec_sprayer.workAreaParameters
        local recorded = capture:recordResult(vehicle, workArea, changedArea, totalArea,
            wap ~= nil and wap.isActive == true)
        if recorded ~= nil then
            capture.active[vehicle].seen[workArea.index].predecessorReturned = true
        end
        -- The predecessor has already run. Preserve its result even on witness
        -- failure; the poisoned cycle must hold physical truth at reconciliation.
        return unpack(outcome, 2, count)
    end
end

function SoilSpotCycleCapture:finish(vehicle)
    if type(vehicle) ~= "table" or vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    local cycle = self.active[vehicle]
    if cycle == nil then return nil, "NO_CYCLE" end
    if cycle.poisoned then return nil, cycle.poisoned end
    for _, unit in ipairs(cycle.units) do
        if unit.nativeResult == nil then
            self:poison(vehicle, "NATIVE_RESULT_MISSING")
            return nil, "NATIVE_RESULT_MISSING"
        end
    end
    self.active[vehicle] = nil
    local units = {}
    for i, unit in ipairs(cycle.units) do units[i] = copyArea(unit) end
    return { vehicle = vehicle, sequence = cycle.sequence, units = units }
end

-- The receipt path needs the private WorkArea object and the result returned by
-- its captured predecessor. A direct recordResult call remains useful for
-- diagnostics, but cannot mint this one-use receipt token.
function SoilSpotCycleCapture:finishForReceipt(vehicle)
    local cycle = type(vehicle) == "table" and self.active[vehicle] or nil
    if cycle == nil then return nil, "NO_CYCLE" end
    if cycle.poisoned then return nil, cycle.poisoned end
    local commanded = commandSeals[cycle]
    local late = commandSeals.late[cycle]
    if late ~= nil then
        local current, reason = commandSeals.completedAdmission(self, vehicle)
        if current == nil or late.mission ~= g_currentMission
            or late.vehicle ~= vehicle or late.sequence ~= cycle.sequence
            or #late.units ~= #current.areas then
            self:poison(vehicle, reason or "LATE_COMMAND_CHANGED")
            return nil, reason or "LATE_COMMAND_CHANGED"
        end
        local positive = 0
        for index, saved in ipairs(late.units) do
            local now = current.areas[index]
            if saved.index ~= now.index or saved.area ~= now.workArea
                or not sameSweep(saved.sweep, now.sweep)
                or saved.admitted ~= now.admitted
                or not finite(saved.rate) or saved.rate < 0
                or (saved.rate > 0 and not now.admitted) then
                self:poison(vehicle, "LATE_COMMAND_CHANGED")
                return nil, "LATE_COMMAND_CHANGED"
            end
            if saved.rate > 0 then positive = positive + 1 end
        end
        if positive ~= late.positive then
            self:poison(vehicle, "LATE_COMMAND_CHANGED")
            return nil, "LATE_COMMAND_CHANGED"
        end
    end
    if commanded ~= nil then
        local current = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
        local length = denseAreas(current)
        if length == nil then
            self:poison(vehicle, "COMMAND_SEAL_CHANGED")
            return nil, "COMMAND_SEAL_CHANGED"
        end
        -- Check the vehicle's live list, not only the old WorkArea object.
        -- A removed or replaced member can still retain its own valid gate
        -- record, preprocessor wrapper and sweep after native work ran.
        for index, saved in pairs(commanded) do
            if current[index] ~= saved.area then
                self:poison(vehicle, "COMMAND_SEAL_CHANGED")
                return nil, "COMMAND_SEAL_CHANGED"
            end
        end
        for index = 1, length do
            if current[index].functionName == "processSprayerArea"
                and commanded[index] == nil then
                self:poison(vehicle, "COMMAND_SEAL_CHANGED")
                return nil, "COMMAND_SEAL_CHANGED"
            end
        end
        for index, admitted in pairs(cycle.admitted) do
            if commanded[index] == nil or cycle.seen[index] == nil
                or admitted.area ~= commanded[index].area then
                self:poison(vehicle, "COMMAND_SEAL_INCOMPLETE")
                return nil, "COMMAND_SEAL_INCOMPLETE"
            end
        end
        for index, unit in pairs(cycle.seen) do
            local saved = commanded[index]
            local slot = self.admissionSlots[vehicle]
                and self.admissionSlots[vehicle][index] or nil
            local admitted = cycle.admitted[index]
            if saved == nil or saved.area ~= unit.workArea
                or saved.type ~= unit.type
                or not sameSweep(saved.sweep, unit.sweep)
                or not sameSweep(currentSweep(unit.workArea), saved.sweep)
                or slot == nil or slot ~= saved.slot
                or not slot.active or slot.area ~= unit.workArea
                or unit.workArea.preprocessingFunction ~= slot.wrapper
                or not gateValid(unit.workArea, saved.gate)
                or admitted == nil or admitted.area ~= unit.workArea
                or admitted.gate ~= saved.gate
                or not sameSweep(admitted.sweep, saved.sweep)
                or (saved.closed and (unit.nativeResult == nil
                    or unit.nativeResult.suppressed ~= true)) then
                self:poison(vehicle, "COMMAND_SEAL_CHANGED")
                return nil, "COMMAND_SEAL_CHANGED"
            end
        end
    end
    if cycle.suppression ~= nil then
        local current = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
        if denseAreas(current) == nil or WorkAreaType == nil then
            self:poison(vehicle, "SUPPRESSION_INCOMPLETE")
            return nil, "SUPPRESSION_INCOMPLETE"
        end
        for index, sealed in pairs(cycle.suppression.expected) do
            local unit = cycle.seen[index]
            local area = current[index]
            local required = not cycle.suppression.admissionMode
                or cycle.admitted[index] ~= nil
            local slot = self.admissionSlots[vehicle]
                and self.admissionSlots[vehicle][index] or nil
            if area ~= sealed.area or area.index ~= sealed.index
                or area.type ~= sealed.type
                or not sameSweep(currentSweep(area), sealed.sweep)
                or (cycle.suppression.admissionMode and (slot == nil
                    or not slot.active
                    or slot.area ~= area
                    or area.preprocessingFunction ~= slot.wrapper
                    or not gateValid(area, slot.gate)))
                or (required and (unit == nil or unit.workArea ~= area
                    or unit.index ~= sealed.index or unit.type ~= sealed.type
                    or not sameSweep(unit.sweep, sealed.sweep)
                    or unit.nativeResult == nil
                    or unit.nativeResult.suppressed ~= true))
                or (not required and unit ~= nil) then
                self:poison(vehicle, "SUPPRESSION_INCOMPLETE")
                return nil, "SUPPRESSION_INCOMPLETE"
            end
        end
        if cycle.suppression.admissionMode and next(cycle.admitted) == nil then
            if #cycle.units ~= 0 or cycle.nativeMayHaveRun then
                self:poison(vehicle, "SUPPRESSION_INCOMPLETE")
                return nil, "SUPPRESSION_INCOMPLETE"
            end
            self.active[vehicle] = nil
            return nil, "NO_ADMITTED_WORK"
        end
        for index, area in pairs(current) do
            if type(area) == "table"
                and (cycle.suppression.admissionMode
                    and area.functionName == "processSprayerArea"
                    or not cycle.suppression.admissionMode
                        and area.type == WorkAreaType.SPRAYER)
                and (cycle.suppression.expected[index] == nil
                    or cycle.suppression.expected[index].area ~= area) then
                self:poison(vehicle, "SUPPRESSION_INCOMPLETE")
                return nil, "SUPPRESSION_INCOMPLETE"
            end
        end
    end
    for _, unit in ipairs(cycle.units) do
        if unit.nativeResult == nil or (unit.predecessorReturned ~= true
            and unit.nativeResult.suppressed ~= true) then
            self:poison(vehicle, "NATIVE_RESULT_UNPROVED")
            return nil, "NATIVE_RESULT_UNPROVED"
        end
    end
    local ended, why = self:finish(vehicle)
    if ended == nil then return nil, why end
    local token = setmetatable({}, tokenMeta)
    local units = {}
    for _, unit in ipairs(cycle.units) do
        units[#units + 1] = { index = unit.index, type = unit.type,
            workArea = unit.workArea, sweep = copyArea(unit).sweep,
            nativeResult = copyArea(unit).nativeResult }
    end
    local expected
    if cycle.suppression ~= nil then
        expected = {}
        for index, sealed in pairs(cycle.suppression.expected) do
            expected[index] = { area = sealed.area, type = sealed.type,
                sweep = copyArea(sealed).sweep }
        end
    end
    local lateCopy
    if late ~= nil then
        lateCopy = { positive = late.positive, units = {} }
        for index, unit in ipairs(late.units) do
            lateCopy.units[index] = { id = unit.id, index = unit.index,
                rate = unit.rate, sweep = copyArea(unit).sweep,
                admitted = unit.admitted }
        end
    end
    finishedTokens[token] = { capture = self, vehicle = vehicle,
        sequence = ended.sequence, units = units,
        suppressionVerified = cycle.suppression ~= nil,
        suppressionAdmissionMode = cycle.suppression ~= nil
            and cycle.suppression.admissionMode == true,
        suppressionExpected = expected, lateCommand = lateCopy }
    return token
end

function SoilSpotCycleCapture.takeReceipt(capture, token, vehicle, sequence)
    local record = finishedTokens[token]
    if record == nil or record.capture ~= capture or record.vehicle ~= vehicle
        or record.sequence ~= sequence then return nil, "INVALID_TOKEN" end
    if endMeters[token] ~= nil then return nil, "PHYSICAL_RECEIPT_REQUIRED" end
    finishedTokens[token] = nil
    local units = {}
    for _, unit in ipairs(record.units) do
        units[#units + 1] = { index = unit.index, type = unit.type,
            workArea = unit.workArea, sweep = copyArea(unit).sweep,
            nativeResult = copyArea(unit).nativeResult }
    end
    return { vehicle = vehicle, sequence = sequence, units = units }
end

-- Production must take the exact ended geometry and native meter together.
-- Copy before deleting either private row so an error cannot strand one half.
function SoilSpotCycleCapture.takePhysicalReceipt(capture, token, vehicle,
        sequence, requireClosedNoWork)
    local record, row = finishedTokens[token], endMeters[token]
    if record == nil or row == nil or record.capture ~= capture
        or row.capture ~= capture or record.vehicle ~= vehicle
        or row.vehicle ~= vehicle or record.sequence ~= sequence
        or row.sequence ~= sequence then return nil, "INVALID_TOKEN" end
    if requireClosedNoWork == true and
        (record.closedNoWork ~= true or record.noAdmitted == true) then
        return nil, "NOT_CLOSED_NO_WORK"
    end
    local units = {}
    for _, unit in ipairs(record.units) do
        local copied = copyArea(unit)
        units[#units + 1] = { index = unit.index, type = unit.type,
            workArea = unit.workArea, sweep = copied.sweep,
            nativeResult = copied.nativeResult }
    end
    local meter = row.meter
    local physical = { source = meter.source, index = meter.index,
        fillType = meter.fillType, before = meter.before,
        after = meter.after, delta = meter.delta,
        commanded = meter.commanded,
        clampResidual = meter.clampResidual,
        nativeActive = meter.nativeActive }
    finishedTokens[token], endMeters[token] = nil, nil
    return { vehicle = vehicle, sequence = sequence, units = units,
        meter = physical, closedNoWork = record.closedNoWork == true,
        noAdmitted = record.noAdmitted == true,
        journalReservation = row.journalReservation,
        suppressionVerified = record.suppressionVerified == true }
end

-- Claim an exclusive, privately captured zero-native-end cycle before any
-- Soil-owned fallback drain. This does not drain or paint. The paired end
-- token remains available for the later physical settlement; the claim itself
-- cannot be repeated or manufactured from a public result table.
local function checkFallbackZeroEnd(capture, token, vehicle, sequence,
        mustBeClaimed)
    local record, row = finishedTokens[token], endMeters[token]
    if type(vehicle) ~= "table" or vehicle.isServer ~= true
        or record == nil or row == nil
        or record.capture ~= capture or row.capture ~= capture
        or record.vehicle ~= vehicle or row.vehicle ~= vehicle
        or record.sequence ~= sequence or row.sequence ~= sequence
        or capture.nextSequence[vehicle] ~= sequence
        or capture.active[vehicle] ~= nil
        or capture.terminal[vehicle] ~= nil
        or (row.fallbackClaimed == true) ~= mustBeClaimed then
        return nil, "FALLBACK_END_UNAVAILABLE"
    end
    local meter = row.meter
    if record.noAdmitted or record.closedNoWork
        or record.suppressionVerified ~= true or #record.units == 0
        or record.suppressionAdmissionMode ~= true
        or row.journalReservation == nil
        or type(meter) ~= "table" or meter.commanded ~= 0
        or meter.delta ~= 0 or meter.clampResidual ~= 0
        or meter.nativeActive ~= false then
        return nil, "FALLBACK_END_UNAVAILABLE"
    end
    if record.lateCommand ~= nil then
        local count = 0
        for _ in pairs(record.suppressionExpected) do count = count + 1 end
        if record.lateCommand.positive < 1
            or #record.lateCommand.units ~= count then
            return nil, "FALLBACK_END_UNAVAILABLE"
        end
    end
    local current = vehicle.spec_workArea and vehicle.spec_workArea.workAreas
    local length = denseAreas(current)
    if length == nil or type(record.suppressionExpected) ~= "table"
        or type(capture.admissionSlots[vehicle]) ~= "table" then
        return nil, "FALLBACK_END_UNAVAILABLE"
    end
    for index, expected in pairs(record.suppressionExpected) do
        local area = current[index]
        local slot = capture.admissionSlots[vehicle][index]
        if area ~= expected.area or area.type ~= expected.type
            or not sameSweep(currentSweep(area), expected.sweep)
            or slot == nil or not slot.active or slot.area ~= area
            or area.preprocessingFunction ~= slot.wrapper
            or not gateValid(area, slot.gate) then
            return nil, "FALLBACK_END_UNAVAILABLE"
        end
    end
    for index = 1, length do
        if current[index].functionName == "processSprayerArea"
            and record.suppressionExpected[index] == nil then
            return nil, "FALLBACK_END_UNAVAILABLE"
        end
    end
    for _, unit in ipairs(record.units) do
        local result = unit.nativeResult
        if type(result) ~= "table" or result.suppressed ~= true
            or result.nativePath ~= false
            or result.changedArea ~= 0 or result.totalArea ~= 0 then
            return nil, "FALLBACK_END_UNAVAILABLE"
        end
    end
    local units = {}
    for index, unit in ipairs(record.units) do
        units[index] = { index = unit.index,
            workArea = unit.workArea, sweep = copyArea(unit).sweep }
    end
    local lateCopy
    if record.lateCommand ~= nil then
        lateCopy = { positive = record.lateCommand.positive, units = {} }
        for index, unit in ipairs(record.lateCommand.units) do
            lateCopy.units[index] = { id = unit.id, index = unit.index,
                rate = unit.rate, admitted = unit.admitted,
                sweep = copyArea(unit).sweep }
        end
    end
    if not mustBeClaimed then row.fallbackClaimed = true end
    return { source = meter.source, index = meter.index,
        fillType = meter.fillType, before = meter.before,
        after = meter.after, delta = 0,
        sequence = sequence, units = units,
        journalReservation = row.journalReservation,
        lateCommand = lateCopy }
end

function SoilSpotCycleCapture.claimFallbackZeroEnd(capture, token,
        vehicle, sequence)
    return checkFallbackZeroEnd(capture, token, vehicle, sequence, false)
end

-- A prior one-use claim never freezes mutable vehicle/gate authority. Recheck
-- the exact private end before any later write-ahead or physical mutation.
function SoilSpotCycleCapture.verifyFallbackZeroEnd(capture, token,
        vehicle, sequence)
    return checkFallbackZeroEnd(capture, token, vehicle, sequence, true)
end

-- Cleanup for a thrown callback. A cancelled cycle cannot be published later.
function SoilSpotCycleCapture:cancel(vehicle)
    if type(vehicle) ~= "table" or vehicle.isServer ~= true then return false end
    local cycle = self.active[vehicle]
    if cycle == nil then return false end
    if cycle.poisoned or cycle.nativeMayHaveRun then
        holdCycle(self, vehicle, cycle)
    else
        self.active[vehicle] = nil
    end
    return true
end
