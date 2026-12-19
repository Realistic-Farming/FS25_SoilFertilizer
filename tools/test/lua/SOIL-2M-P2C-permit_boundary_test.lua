-- Direct production-path checks for the receipt's mandatory physical permit.
--!load: src/grid/SoilFineGrid.lua, src/target/SoilSpotCycleCapture.lua, src/grid/SoilSpotGeometry.lua, src/grid/SoilApplicationReceipt.lua, tools/test/fixtures/SoilSpotPlanner.lua

AuthorityDisposition = {
    getsFineGridStore = function(row)
        return row.kind == "layer" and row.disposition == "fine-authority"
    end,
}

local F = SoilFineGrid
local R = setmetatable({}, { __index = SoilApplicationReceipt })
do
    local core
    for index = 1, 30 do
        local name, value = debug.getupvalue(SoilApplicationReceipt.settlePhysical,
            index)
        if name == nil then break end
        if name == "settleCore" then core = value; break end
    end
    -- Only this test harness can call the historical model chronology. No
    -- caller-measurement function is published on SoilApplicationReceipt.
    R.settleModel = function(reg, handle, measured, ctx)
        if type(core) ~= "function" then return nil, "MODEL_UNAVAILABLE" end
        return core(reg, handle, measured, ctx, nil)
    end
end

local geom = F.resolveGeometry(2048)
local reg = F.newAuthorityStores(geom,
    { { name = "nitrogen", kind = "layer", disposition = "fine-authority" } })
local gx, gz = 100, 200
local cx, cz = F.cellCentre(geom, gx, gz)
local x0, z0 = cx - 1, cz - 1
local sweep = { start = { x = x0, z = z0 },
    width = { x = x0 + 2, z = z0 },
    height = { x = x0, z = z0 + 2 } }
F.setMembership(reg.stores.nitrogen, gx, gz, 5)
F.set(reg.stores.nitrogen, gx, gz, 20, 5)

g_server = {}
WorkAreaType = { SPRAYER = 1 }
getWorldTranslation = function(node) return node.x, 0, node.z end
local workArea = { index = 1, type = 1, functionName = "processSprayerArea",
    start = sweep.start, width = sweep.width, height = sweep.height }
HookManager = { SPRAYER_GATE_SITE = "sprayer overlap gate",
    workAreaRecord = function(area) return area._gate end }
local gate = { active = true, site = HookManager.SPRAYER_GATE_SITE,
    wrapper = function() end, predecessor = function() end }
workArea._gate = gate
workArea.processingFunction = gate.wrapper
local farm, accessible = 5, true
local vehicle = { id = "shared-id", isServer = true,
    spec_workArea = { workAreas = { workArea } },
    getActiveFarm = function() return farm end,
    getIsAccessibleAtWorldPosition = function() return accessible end }
local source = vehicle
source.level = 100
source.getFillUnitFillLevel = function(self) return self.level end
source.fillType = 7
source.getFillUnitFillType = function(self) return self.fillType end
vehicle.spec_sprayer = { workAreaParameters = { sprayVehicle = source,
    sprayVehicleFillUnitIndex = 1, sprayFillType = 7 } }

local ctx = { isServer = true, vehicle = vehicle, workArea = workArea,
    admissions = {}, commands = {}, resolver = {
    farmlandDomain = function() return { ids = { [5] = true } } end,
    epoch = function() return 1 end,
    resolve = function() return { kind = "field", farmlandId = 5 } end,
} }

local function request(seq, existingCapture)
    local key = "veh-permit\0" .. seq
    local capture = existingCapture or SoilSpotCycleCapture.new()
    if capture.admissionSlots[vehicle] == nil then
        -- Independent fixture cycles receive an independent real WorkArea
        -- slot. A prior cycle's preprocessing wrapper cannot become a nested
        -- predecessor for this fresh capture.
        workArea = { index = 1, type = 1,
            functionName = "processSprayerArea",
            start = sweep.start, width = sweep.width,
            height = sweep.height }
        gate = { active = true, site = HookManager.SPRAYER_GATE_SITE,
            wrapper = function() end, predecessor = function() end }
        workArea._gate, workArea.processingFunction = gate, gate.wrapper
        vehicle.spec_workArea.workAreas[1] = workArea
        ctx.workArea = workArea
    end
    if capture.admissionSlots[vehicle] == nil then
        local attached, why = capture:attachAdmissions(vehicle, { [1] = gate })
        if attached ~= true then error("fixture admission attach failed "
            .. tostring(seq) .. ":" .. tostring(why)) end
    end
    if existingCapture == nil then
        capture.nextSequence[vehicle] = seq - 1
        capture:begin(vehicle)
    end
    ctx.capture, ctx.endedToken = capture, nil
    ctx.admissions[key] = { vehicleKey = "veh-permit", cycleSeq = seq,
        phase = "prepared", vehicle = vehicle,
        prepared = { ["veh-permit:1"] = { workArea = workArea } } }
    return { cycleKey = { vehicleKey = "veh-permit", cycleSeq = seq },
        product = { fillTypeIndex = 7, sourceKind = "tank", sourceId = "shared-id" },
        policy = { kind = "belowTarget", layer = "nitrogen", target = 50 },
        effects = { { layer = "nitrogen", perUnit = 2 } },
        workAreas = { { id = "veh-permit:1", nativeIndex = 1, sweep = sweep } } }, key
end

local function command(seq)
    return { unit = "L_PER_M2", revision = 1, vehicleKey = "veh-permit",
        cycleSeq = seq, fillTypeIndex = 7, sourceKind = "tank",
        sourceId = "shared-id", units = { { id = "veh-permit:1", index = 1,
            sweep = sweep, rate = 1, revision = 1 } } }
end

local function bind(handle, key)
    return R.bindCommand(reg, handle, ctx.commands[key], ctx)
end

local function measured(req, kind, evidence)
    return { cycleKey = req.cycleKey, fillTypeIndex = 7,
        sourceKind = kind or "tank", sourceId = "shared-id", litres = 4,
        debitedBy = "native", nativeActive = true, nativeLitres = 4,
        evidence = evidence or { kind = "tankDelta", litres = 4 } }
end

local function meterEvidence(handle)
    source.level = 100
    local meter = R.beginTankMeter(reg, handle, ctx)
    if meter == nil then return nil end
    source.level = 96
    return R.finishTankMeter(reg, handle, meter, ctx)
end

local function endedToken(req, empty)
    local capture = ctx.capture
    local seq = capture.active[vehicle].sequence
    if not empty then
        workArea.preprocessingFunction(vehicle, workArea, 16)
        local wrapped = SoilSpotCycleCapture.wrapProcessor(capture,
            function(v)
                v.spec_sprayer.workAreaParameters.isActive = true
                return 1, 1
            end, function() return true end)
        wrapped(vehicle, workArea, 16)
    else
        vehicle.spec_sprayer.workAreaParameters.isActive = false
    end
    local token = capture:finishForReceipt(vehicle)
    ctx.capture, ctx.endedToken = capture, token
    return seq, token
end

do
local q1, key1 = request(1)
local h1, e1 = R.open(reg, q1, ctx)
local d1, e2 = R.decide(reg, h1, ctx)
local r1, c1 = R.settleModel(reg, h1, measured(q1), ctx)
T.ok("2M-P2C-PERMIT-NO-COMMAND-NO-PUBLICATION",
    h1 ~= nil and d1 ~= nil and r1 == nil and c1 == "NOT_DECIDED"
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "an ended legacy admission cannot publish without a command and consumed permit: open="
      .. tostring(e1) .. " decide=" .. tostring(e2) .. " settle=" .. tostring(c1))

local q2, key2 = request(2)
ctx.commands[key2] = command(2)
local h2, e3 = R.open(reg, q2, ctx)
local d2, e4 = R.decide(reg, h2, ctx)
local beforeBind2, beforeBindCode2 = R.authorizePhysical(reg, h2, ctx, "veh-permit:1")
local b2 = bind(h2, key2)
local r2, c2 = R.settleModel(reg, h2, measured(q2), ctx)
T.ok("2M-P2C-PERMIT-COMMAND-WITHOUT-PERMIT-NO-PUBLICATION",
    h2 ~= nil and d2 ~= nil and d2.command == nil
        and beforeBind2 == nil and beforeBindCode2 == "COMMAND_MISSING"
        and b2 ~= nil
        and r2 == nil and c2 == "NOT_DECIDED"
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "a matching command alone is insufficient to publish: open="
      .. tostring(e3) .. " decide=" .. tostring(e4) .. " settle=" .. tostring(c2))

local permit = R.authorizePhysical(reg, h2, ctx, "veh-permit:1")
local again, againCode = R.authorizePhysical(reg, h2, ctx, "veh-permit:1")
T.ok("2M-P2C-PERMIT-ONE-USE",
    permit ~= nil and again == nil and againCode == "DOUBLE_DEBIT",
    "the same receipt cannot authorize a second physical use")

local wrong, wrongCode = R.settleModel(reg, h2, measured(q2, "station"), ctx)
T.ok("2M-P2C-PERMIT-SOURCE-KIND-IS-IDENTITY",
    wrong == nil and wrongCode == "PRODUCT_MISMATCH"
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "equal source IDs in different domains cannot settle one another")

local q3, key3 = request(3)
ctx.commands[key3] = command(3)
ctx.commands[key3].sourceKind = "station"
local h3 = R.open(reg, q3, ctx)
local d3, c3 = R.decide(reg, h3, ctx)
local b3, bindCode3 = bind(h3, key3)
T.ok("2M-P2C-PERMIT-COMMAND-SOURCE-KIND-MISMATCH",
    h3 ~= nil and d3 ~= nil and c3 == nil
        and b3 == nil and bindCode3 == "COMMAND_MISMATCH",
    "the command must name the same product source domain before permit")
end

do
local q4, key4 = request(4)
ctx.commands[key4] = command(4)
local h4 = R.open(reg, q4, ctx)
local d4 = R.decide(reg, h4, ctx)
bind(h4, key4)
local p4 = R.authorizePhysical(reg, h4, ctx, "veh-permit:1")
local ev4 = meterEvidence(h4)
local held4 = R.settleModel(reg, h4, measured(q4, nil, ev4), ctx)
T.ok("2M-P2C-PERMIT-PREWORK-CANNOT-SETTLE-WITHOUT-ENDED-WITNESS",
    d4 ~= nil and p4 ~= nil and type(held4) == "table"
        and held4.state == "held" and held4.held == "COMMAND_MISMATCH"
        and held4.residualLitres == 4
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "the physical debit is retained as residual, never credited from a prework guess")

local q5, key5 = request(5)
ctx.commands[key5] = command(5)
local h5 = R.open(reg, q5, ctx)
local d5 = R.decide(reg, h5, ctx)
bind(h5, key5)
local p5 = R.authorizePhysical(reg, h5, ctx, "veh-permit:1")
local ev5 = meterEvidence(h5)
local seq5, token5 = endedToken(q5)
ctx.admissions[key5] = { vehicleKey = "veh-permit", cycleSeq = 5,
    phase = "ended", vehicle = vehicle, processed = {
        ["veh-permit:1"] = { workArea = workArea, sweep = sweep,
            nativeResult = { changedArea = 1, totalArea = 1,
                nativePath = true } } } }
local m5 = measured(q5, nil, ev5)
m5.nativeActive, m5.nativeLitres = nil, nil
local settled5 = R.settleModel(reg, h5, m5, ctx)
T.ok("2M-P2C-PERMIT-PREPARED-THEN-EXACT-ENDED-UNIT",
    d5 ~= nil and p5 ~= nil and seq5 == 5 and token5 ~= nil
        and type(settled5) == "table"
        and settled5.state == "settled" and settled5.writes > 0
        and F.get(reg.stores.nitrogen, gx, gz) > 20,
    "one prepared, permitted and actually processed unit can settle once")

local q6, key6 = request(6)
ctx.commands[key6] = command(6)
local h6 = R.open(reg, q6, ctx)
local d6 = R.decide(reg, h6, ctx)
bind(h6, key6)
local p6 = R.authorizePhysical(reg, h6, ctx, "veh-permit:1")
local ev6 = meterEvidence(h6)
ctx.capture, ctx.endedToken = nil, nil
ctx.admissions[key6] = { vehicleKey = "veh-permit", cycleSeq = 6,
    phase = "ended", vehicle = vehicle, processed = {} }
local held6 = R.settleModel(reg, h6, measured(q6, nil, ev6), ctx)
T.ok("2M-P2C-PERMIT-MISSING-NATIVE-UNIT-IS-RESIDUAL",
    d6 ~= nil and p6 ~= nil and type(held6) == "table"
        and held6.state == "held" and held6.held == "COMMAND_MISMATCH"
        and held6.residualLitres == 4,
    "an equal cycle debit cannot substitute for an omitted commanded WorkArea")

local q7, key7 = request(7)
ctx.commands[key7] = command(7)
local h7 = R.open(reg, q7, ctx)
local d7 = R.decide(reg, h7, ctx)
bind(h7, key7)
local p7 = R.authorizePhysical(reg, h7, ctx, "veh-permit:1")
ctx.admissions[key7] = { vehicleKey = "veh-permit", cycleSeq = 7,
    phase = "ended", vehicle = vehicle, processed = {
        ["veh-permit:1"] = { workArea = workArea, sweep = sweep,
            nativeResult = { changedArea = 1, totalArea = 1,
                nativePath = true } } } }
local was7 = F.get(reg.stores.nitrogen, gx, gz)
local forged7, code7 = R.settleModel(reg, h7, measured(q7), ctx)
T.ok("2M-P2C-PERMIT-CALLER-TANK-CLAIM-IS-NOT-A-METER",
    d7 ~= nil and p7 ~= nil and forged7 == nil
        and code7 == "NO_DEBIT_EVIDENCE"
        and F.get(reg.stores.nitrogen, gx, gz) == was7,
    "a caller's tankDelta table cannot publish without a private source-bound meter")
end

do
local q8, key8 = request(8)
ctx.commands[key8] = command(8)
local h8 = R.open(reg, q8, ctx)
local d8 = R.decide(reg, h8, ctx)
bind(h8, key8)
farm = 6
local p8, c8 = R.authorizePhysical(reg, h8, ctx, "veh-permit:1")
farm = 5
T.ok("2M-P2C-PERMIT-FARM-CHANGE-BEFORE-WORK",
    d8 ~= nil and p8 == nil and c8 == "PERMISSION_CHANGED",
    "the current server vehicle farm is re-read at the physical boundary")

local q9, key9 = request(9)
ctx.commands[key9] = command(9)
local h9 = R.open(reg, q9, ctx)
local d9 = R.decide(reg, h9, ctx)
bind(h9, key9)
accessible = false
local p9, c9 = R.authorizePhysical(reg, h9, ctx, "veh-permit:1")
accessible = true
T.ok("2M-P2C-PERMIT-ACCESS-REVOKED-BEFORE-WORK",
    d9 ~= nil and p9 == nil and c9 == "CELL_CHANGED",
    "a cell losing the acting farm's access cannot retain its old permit")

local q10, key10 = request(10)
ctx.commands[key10] = command(10)
local h10 = R.open(reg, q10, ctx)
local d10 = R.decide(reg, h10, ctx)
bind(h10, key10)
vehicle.spec_sprayer.workAreaParameters.sprayVehicle = { id = "shared-id" }
local p10, c10 = R.authorizePhysical(reg, h10, ctx, "veh-permit:1")
vehicle.spec_sprayer.workAreaParameters.sprayVehicle = source
T.ok("2M-P2C-PERMIT-EQUAL-ID-SOURCE-SWAP",
    d10 ~= nil and p10 == nil and c10 == "PRODUCT_MISMATCH",
    "an equal source ID on a different object is not the same physical tank")

F.set(reg.stores.nitrogen, gx, gz, 60, 5)
local q11, key11 = request(11)
ctx.commands[key11] = command(11)
ctx.commands[key11].units[1].rate = 0
local h11 = R.open(reg, q11, ctx)
local d11 = R.decide(reg, h11, ctx)
bind(h11, key11)
local closed11 = R.authorizePhysical(reg, h11, ctx, "veh-permit:1")
local seq11, token11 = endedToken(q11, true)
ctx.admissions[key11] = { vehicleKey = "veh-permit", cycleSeq = 11,
    phase = "ended", vehicle = vehicle, processed = {} }
local zero = measured(q11)
zero.litres, zero.nativeLitres, zero.nativeActive, zero.evidence = 0, 99, true, nil
local settled11, code11 = R.settleModel(reg, h11, zero, ctx)
T.ok("2M-P2C-PERMIT-ALL-KNOWN-NO-NEED-ZERO-SPEND",
    d11 ~= nil and d11.workAreas[1].actuated == false
        and closed11 ~= nil and closed11.rate == 0
        and seq11 == 11 and token11 ~= nil
        and type(settled11) == "table" and settled11.state == "settled"
        and settled11.debit.litres == 0 and settled11.writes == 0
        and F.get(reg.stores.nitrogen, gx, gz) == 60,
    "a closed unit records zero native use and makes no Soil mutation: " .. tostring(code11))
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
local q12, key12 = request(12)
local h12 = R.open(reg, q12, ctx)
local d12 = R.decide(reg, h12, ctx)
ctx.commands[key12] = command(12)
local bound12, bindCode12 = R.bindCommand(reg, h12, ctx.commands[key12], ctx)
local rebound12, reboundCode12 = R.bindCommand(reg, h12, ctx.commands[key12], ctx)
local permit12 = R.authorizePhysical(reg, h12, ctx, "veh-permit:1")
local ev12 = meterEvidence(h12)
local seq12, token12 = endedToken(q12)
ctx.admissions[key12] = { vehicleKey = "veh-permit", cycleSeq = 12,
    phase = "ended", vehicle = vehicle, processed = {
        ["veh-permit:1"] = { workArea = workArea, sweep = sweep,
            nativeResult = { changedArea = 1, totalArea = 1,
                nativePath = true } } } }
local m12 = measured(q12, nil, ev12)
m12.nativeActive, m12.nativeLitres = false, 0
local settled12 = R.settleModel(reg, h12, m12, ctx)
T.ok("2M-P2C-PERMIT-DECIDE-BIND-USE-MEASURE-SETTLE",
    d12 ~= nil and d12.command == nil and bound12 ~= nil
        and bindCode12 == nil and rebound12 == nil
        and reboundCode12 == "DUPLICATE_CYCLE" and permit12 ~= nil
        and seq12 == 12 and token12 ~= nil
        and type(settled12) == "table" and settled12.state == "settled"
        and settled12.debit.litres == 4 and settled12.writes > 0,
    "server command follows need decision and permits exactly one native cycle")

local q13, key13 = request(13)
local h13 = R.open(reg, q13, ctx)
local d13 = R.decide(reg, h13, ctx)
ctx.commands[key13] = command(13)
ctx.commands[key13].units[1].rate = 0
local bad13, code13 = R.bindCommand(reg, h13, ctx.commands[key13], ctx)
ctx.commands[key13] = command(13)
local recovered13 = R.bindCommand(reg, h13, ctx.commands[key13], ctx)
T.ok("2M-P2C-PERMIT-POST-DECISION-ZERO-RATE-REJECTED",
    d13 ~= nil and d13.workAreas[1].actuated == true
        and bad13 == nil and code13 == "COMMAND_MISMATCH"
        and recovered13 ~= nil
        and recovered13.workAreas[1].commandedLitres == 4,
    "a zero command cannot authorize paint, and rejection leaves the decision bindable")

local q14, key14 = request(14)
ctx.commands[key14] = command(14)
local h14 = R.open(reg, q14, ctx)
local d14 = R.decide(reg, h14, ctx)
bind(h14, key14)
source.fillType = 8
local changed14, code14 = R.authorizePhysical(reg, h14, ctx, "veh-permit:1")
source.fillType = 7
T.ok("2M-P2C-PERMIT-ACTUAL-FILL-UNIT-PRODUCT-RECHECKED",
    d14 ~= nil and changed14 == nil and code14 == "PRODUCT_MISMATCH",
    "WAP's remembered spray type cannot override the live source fill unit")

local q15 = request(15)
vehicle.spec_workArea.workAreas[2] = {
    index = 2, type = 2, functionName = "processSprayerArea",
    start = sweep.start, width = sweep.width, height = sweep.height }
q15.workAreas[2] = { id = "veh-permit:2", nativeIndex = 2, sweep = sweep }
local mixed15, code15 = R.open(reg, q15, ctx)
vehicle.spec_workArea.workAreas[2] = nil
T.ok("2M-P2C-PERMIT-MIXED-WORKAREA-ACCESS-TYPES-REJECTED",
    mixed15 == nil and code15 == "BAD_REQUEST",
    "one access type from the first area cannot authorize a different second area")
end

do
local q16, key16 = request(16)
ctx.commands[key16] = command(16)
local h16 = R.open(reg, q16, ctx)
local d16 = R.decide(reg, h16, ctx)
local b16 = bind(h16, key16)
local p16 = R.authorizePhysical(reg, h16, ctx, "veh-permit:1")
local ev16 = meterEvidence(h16)
ctx.admissions[key16] = { vehicleKey = "veh-permit", cycleSeq = 16,
    phase = "ended", vehicle = vehicle, processed = {
        ["veh-permit:1"] = { workArea = workArea, sweep = sweep,
            nativeResult = { changedArea = 1, totalArea = 1,
                nativePath = true } } } }
ctx.capture, ctx.endedToken = nil, nil
local forged16 = R.settleModel(reg, h16, measured(q16, nil, ev16), ctx)
T.ok("2M-P2C-PERMIT-FABRICATED-ENDED-RESULT-CANNOT-PUBLISH",
    d16 ~= nil and b16 ~= nil and p16 ~= nil
        and type(forged16) == "table" and forged16.state == "held"
        and forged16.held == "COMMAND_MISMATCH"
        and forged16.residualLitres == 4,
    "a source-bound tank drop plus caller-built ended table lacks the native token")

local q17, key17 = request(17)
ctx.commands[key17] = command(17)
local h17 = R.open(reg, q17, ctx)
local d17 = R.decide(reg, h17, ctx)
bind(h17, key17)
local p17 = R.authorizePhysical(reg, h17, ctx, "veh-permit:1")
local meter17 = R.beginTankMeter(reg, h17, ctx)
source.fillType = 8
source.level = 96
local ev17, code17 = R.finishTankMeter(reg, h17, meter17, ctx)
source.fillType = 7
source.level = 100
T.ok("2M-P2C-PERMIT-METER-RECHECKS-ACTUAL-PRODUCT",
    d17 ~= nil and p17 ~= nil and meter17 ~= nil
        and ev17 == nil and code17 == "NO_DEBIT_EVIDENCE",
    "a fill-unit product swap during native end cannot mint a source receipt")
end

do
local q18, key18 = request(18)
ctx.commands[key18] = command(18)
ctx.commands[key18].units[1].rate = 1e308
local h18 = R.open(reg, q18, ctx)
local d18 = R.decide(reg, h18, ctx)
local huge18, code18 = bind(h18, key18)
T.ok("2M-P2C-PERMIT-COMMANDED-LITRES-BOUNDED",
    d18 ~= nil and huge18 == nil and code18 == "COMMAND_MISMATCH",
    "finite rate multiplied by swept area cannot overflow the cycle command")

local q19 = request(19)
workArea.type = 99
local unsupported19, code19 = R.open(reg, q19, ctx)
workArea.type = WorkAreaType.SPRAYER
T.ok("2M-P2C-PERMIT-ONLY-SPRAYER-WORKAREA-ADMITTED",
    unsupported19 == nil and code19 == "BAD_REQUEST",
    "an equal but unsupported WorkArea class cannot borrow sprayer access")
end

do
local q20, key20 = request(20)
ctx.commands[key20] = command(20)
local h20 = R.open(reg, q20, ctx)
local d20 = R.decide(reg, h20, ctx)
bind(h20, key20)
local p20 = R.authorizePhysical(reg, h20, ctx, "veh-permit:1")
local ev20 = meterEvidence(h20)
local malformed = measured(q20, nil, ev20)
malformed.litres = -1
local held20 = R.settleModel(reg, h20, malformed, ctx)
T.ok("2M-P2C-PERMIT-MALFORMED-REPORT-RETAINS-PHYSICAL-LOSS",
    d20 ~= nil and p20 ~= nil and ev20 ~= nil
        and type(held20) == "table" and held20.state == "held"
        and held20.held == "MEASUREMENT_MISMATCH"
        and held20.residualLitres == 4 and held20.writes == 0,
    "a bad caller number cannot erase the private tank loss")

local q21, key21 = request(21)
ctx.commands[key21] = command(21)
local h21 = R.open(reg, q21, ctx)
local d21 = R.decide(reg, h21, ctx)
bind(h21, key21)
local p21 = R.authorizePhysical(reg, h21, ctx, "veh-permit:1")
local ev21 = meterEvidence(h21)
local hidden = measured(q21, nil, ev21)
hidden.litres, hidden.nativeLitres, hidden.evidence = 0, 0, nil
local held21 = R.settleModel(reg, h21, hidden, ctx)
T.ok("2M-P2C-PERMIT-ZERO-REPORT-RETAINS-PHYSICAL-LOSS",
    d21 ~= nil and p21 ~= nil and ev21 ~= nil
        and type(held21) == "table" and held21.state == "held"
        and held21.residualLitres == 4 and held21.writes == 0,
    "a zero report cannot hide a measured four-litre tank loss")
end

do
F.set(reg.stores.nitrogen, gx, gz, 60, 5)
local q22, key22 = request(22)
ctx.commands[key22] = command(22)
ctx.commands[key22].units[1].rate = 0
local h22 = R.open(reg, q22, ctx)
local d22 = R.decide(reg, h22, ctx)
bind(h22, key22)
local p22 = R.authorizePhysical(reg, h22, ctx, "veh-permit:1")
local seq22, token22 = endedToken(q22)
local zero22 = measured(q22)
zero22.litres, zero22.nativeLitres, zero22.evidence = 0, 0, nil
local held22 = R.settleModel(reg, h22, zero22, ctx)
T.ok("2M-P2C-PERMIT-CLOSED-UNIT-WITH-NATIVE-RESULT-HOLDS",
    d22 ~= nil and d22.workAreas[1].actuated == false
        and p22 ~= nil and seq22 == 22 and token22 ~= nil
        and type(held22) == "table" and held22.state == "held"
        and held22.held == "COMMAND_MISMATCH" and held22.writes == 0,
    "closed zero-spend command cannot hide a private native paint result")
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
end

do
local q23, key23 = request(23)
ctx.commands[key23] = command(23)
local h23 = R.open(reg, q23, ctx)
local d23 = R.decide(reg, h23, ctx)
bind(h23, key23)
local bound = ctx.capture
ctx.capture = SoilSpotCycleCapture.new()
local switched, switchCode = R.authorizePhysical(reg, h23, ctx, "veh-permit:1")
ctx.capture = bound
local p23 = R.authorizePhysical(reg, h23, ctx, "veh-permit:1")
local ev23 = meterEvidence(h23)
local other = SoilSpotCycleCapture.new()
other.nextSequence[vehicle] = 22
other:begin(vehicle)
local wrappedOther = SoilSpotCycleCapture.wrapProcessor(other,
    function(v) v.spec_sprayer.workAreaParameters.isActive = true; return 1, 1 end,
    function() return true end)
wrappedOther(vehicle, workArea, 16)
ctx.endedToken = other:finishForReceipt(vehicle)
local held23 = R.settleModel(reg, h23, measured(q23, nil, ev23), ctx)
T.ok("2M-P2C-PERMIT-CAPTURE-SWAP-CANNOT-SETTLE",
    d23 ~= nil and switched == nil and switchCode == "BAD_REQUEST"
        and p23 ~= nil and type(held23) == "table"
        and held23.state == "held" and held23.held == "COMMAND_MISMATCH"
        and held23.residualLitres == 4,
    "an equal-sequence token from a fresh capture is not the receipt's bound epoch")
end

do
F.set(reg.stores.nitrogen, gx, gz, 60, 5)
local q24, key24 = request(24)
ctx.commands[key24] = command(24)
ctx.commands[key24].units[1].rate = 0
local h24 = R.open(reg, q24, ctx)
local d24 = R.decide(reg, h24, ctx)
bind(h24, key24)
local p24 = R.authorizePhysical(reg, h24, ctx, "veh-permit:1")
local zero24 = measured(q24)
zero24.litres, zero24.evidence = 0, nil
local held24 = R.settleModel(reg, h24, zero24, ctx)
T.ok("2M-P2C-PERMIT-CLOSED-ZERO-NEEDS-EMPTY-ENDED-TOKEN",
    d24 ~= nil and d24.workAreas[1].actuated == false
        and p24 ~= nil and type(held24) == "table"
        and held24.state == "held" and held24.held == "COMMAND_MISMATCH"
        and held24.writes == 0 and held24.nativeCredit == 0,
    "even a zero physical pass must end its bound private capture")
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
end

do
local function ready(seq)
    local req, key = request(seq)
    ctx.commands[key] = command(seq)
    local handle = R.open(reg, req, ctx)
    local decision = R.decide(reg, handle, ctx)
    local bound = bind(handle, key)
    local permit = R.authorizePhysical(reg, handle, ctx, "veh-permit:1")
    local evidence = meterEvidence(handle)
    local _, token = endedToken(req)
    return req, key, handle, evidence,
        decision ~= nil and bound ~= nil and permit ~= nil and token ~= nil
end
local q25, _, h25, ev25, ready25 = ready(25)
farm = 6
local held25 = R.settleModel(reg, h25, measured(q25, nil, ev25), ctx)
farm = 5
T.ok("2M-P2C-PERMIT-FARM-CHANGED-AFTER-DEBIT-HOLDS",
    ready25 and type(held25) == "table" and held25.state == "held"
        and held25.held == "PERMISSION_CHANGED"
        and held25.residualLitres == 4 and held25.writes == 0,
    "post-debit farm replacement retains all physical loss: ready="
        .. tostring(ready25) .. " state=" .. tostring(held25 and held25.state)
        .. " held=" .. tostring(held25 and held25.held)
        .. " residual=" .. tostring(held25 and held25.residualLitres))

local q26, _, h26, ev26, ready26 = ready(26)
source.fillType = 8
local held26 = R.settleModel(reg, h26, measured(q26, nil, ev26), ctx)
source.fillType = 7
T.ok("2M-P2C-PERMIT-SOURCE-CHANGED-AFTER-DEBIT-HOLDS",
    ready26 and type(held26) == "table" and held26.state == "held"
        and held26.held == "COMMAND_MISMATCH"
        and held26.residualLitres == 4 and held26.writes == 0,
    "source product changed after native end cannot publish Soil effects")

local q27, key27, h27, ev27, ready27 = ready(27)
ctx.commands[key27].revision = 2
local held27 = R.settleModel(reg, h27, measured(q27, nil, ev27), ctx)
T.ok("2M-P2C-PERMIT-COMMAND-CHANGED-AFTER-DEBIT-HOLDS",
    ready27 and type(held27) == "table" and held27.state == "held"
        and held27.held == "COMMAND_MISMATCH"
        and held27.residualLitres == 4 and held27.writes == 0,
    "a changed command epoch cannot reassign the measured cycle debit")
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
local q28, key28 = request(28)
ctx.commands[key28] = command(28)
ctx.commands[key28].units[1].rate = 2 -- 4 m2 * 2 L/m2 = 8 L commanded
local h28 = R.open(reg, q28, ctx)
local d28 = h28 and R.decide(reg, h28, ctx)
local b28 = h28 and bind(h28, key28)
local p28 = h28 and R.authorizePhysical(reg, h28, ctx, "veh-permit:1")
source.level = 100
local meter28 = h28 and R.beginTankMeter(reg, h28, ctx)
source.level = 94
local ev28 = meter28 and R.finishTankMeter(reg, h28, meter28, ctx)
local _, token28 = endedToken(q28)
local m28 = measured(q28, nil, ev28)
m28.litres, m28.nativeLitres = 6, 999 -- caller nativeLitres is ignored
local settled28 = R.settleModel(reg, h28, m28, ctx)
T.ok("2M-P2C-PERMIT-TANK-SHORT-SUPPLY-DERIVED-FROM-PRIVATE-DELTA",
    d28 ~= nil and b28 ~= nil and p28 ~= nil and ev28 ~= nil and token28 ~= nil
        and type(settled28) == "table" and settled28.state == "settled"
        and settled28.shortSupply.requested == 8
        and settled28.shortSupply.delivered == 6
        and settled28.nativeCredit == 6 and settled28.debit.litres == 6
        and (settled28.residualLitres == nil or settled28.residualLitres == 0),
    "a clamped local tank supplies only its private 6 L delta, not the 8 L command or caller's 999 L"
        .. " state=" .. tostring(settled28 and settled28.state)
        .. " held=" .. tostring(settled28 and settled28.held)
        .. " expected=" .. tostring(settled28 and settled28.shortSupply and settled28.shortSupply.requested)
        .. " native=" .. tostring(settled28 and settled28.nativeCredit))
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
local connected = { id = "connected-29", level = 100, fillType = 7,
    getFillUnitFillLevel = function(self) return self.level end,
    getFillUnitFillType = function(self) return self.fillType end }
vehicle.spec_sprayer.workAreaParameters.sprayVehicle = connected
vehicle.spec_sprayer.workAreaParameters.sprayVehicleFillUnitIndex = 2
local q29, key29 = request(29)
q29.product.sourceKind, q29.product.sourceId = "connected", "connected-29"
ctx.commands[key29] = command(29)
ctx.commands[key29].sourceKind, ctx.commands[key29].sourceId = "connected", "connected-29"
ctx.commands[key29].units[1].rate = 2
local h29 = R.open(reg, q29, ctx)
local d29 = h29 and R.decide(reg, h29, ctx)
local b29 = h29 and bind(h29, key29)
local p29 = h29 and R.authorizePhysical(reg, h29, ctx, "veh-permit:1")
local meter29 = h29 and R.beginTankMeter(reg, h29, ctx)
connected.level = 97
local ev29 = meter29 and R.finishTankMeter(reg, h29, meter29, ctx)
local _, token29 = endedToken(q29)
local m29 = { cycleKey = q29.cycleKey, fillTypeIndex = 7,
    sourceKind = "connected", sourceId = "connected-29", litres = 3,
    debitedBy = "native", evidence = ev29 }
local settled29 = R.settleModel(reg, h29, m29, ctx)
vehicle.spec_sprayer.workAreaParameters.sprayVehicle = source
vehicle.spec_sprayer.workAreaParameters.sprayVehicleFillUnitIndex = 1
T.ok("2M-P2C-PERMIT-CONNECTED-SHORT-SUPPLY-IS-SOURCE-BOUND",
    d29 ~= nil and b29 ~= nil and p29 ~= nil and ev29 ~= nil and token29 ~= nil
        and type(settled29) == "table" and settled29.state == "settled"
        and settled29.shortSupply.requested == 8
        and settled29.shortSupply.delivered == 3
        and settled29.nativeCredit == 3 and settled29.debit.litres == 3
        and (settled29.residualLitres == nil or settled29.residualLitres == 0),
    "a connected source's 3 L delta cannot be replaced by the implement's tank"
        .. " state=" .. tostring(settled29 and settled29.state)
        .. " held=" .. tostring(settled29 and settled29.held)
        .. " expected=" .. tostring(settled29 and settled29.shortSupply and settled29.shortSupply.requested)
        .. " native=" .. tostring(settled29 and settled29.nativeCredit))
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
local persistent = SoilSpotCycleCapture.new()
persistent.nextSequence[vehicle] = 29
local first, second, replay
local sameCapture = true
for seq = 30, 31 do
    local begun, req, key
    if seq == 30 then
        req, key = request(seq, persistent)
        begun = persistent:begin(vehicle)
    else
        begun = persistent:begin(vehicle)
        req, key = request(seq, persistent)
    end
    ctx.commands[key] = command(seq)
    local handle = R.open(reg, req, ctx)
    local decided = handle and R.decide(reg, handle, ctx)
    local bound = handle and bind(handle, key)
    local permitted = handle and R.authorizePhysical(reg, handle, ctx, "veh-permit:1")
    local evidence = handle and meterEvidence(handle)
    local _, token = endedToken(req)
    local settled = handle and R.settleModel(reg, handle, measured(req, nil, evidence), ctx)
    if seq == 30 then
        first = settled
        replay = SoilSpotCycleCapture.takeReceipt(persistent, token, vehicle, seq)
    else
        second = settled
    end
    sameCapture = sameCapture and begun == seq and ctx.capture == persistent
        and decided ~= nil and bound ~= nil and permitted ~= nil
        and evidence ~= nil and token ~= nil and persistent.active[vehicle] == nil
end
T.ok("2M-P2C-PERMIT-PERSISTENT-CAPTURE-TWO-CYCLES-NO-TOKEN-REPLAY",
    sameCapture and replay == nil
        and type(first) == "table" and first.state == "settled"
        and first.debit.litres == 4
        and type(second) == "table" and second.state == "settled"
        and second.debit.litres == 4,
    "one server capture advances finish to begin across consecutive cycles; each private token is consumed once"
        .. " first=" .. tostring(first and first.state)
        .. " second=" .. tostring(second and second.state))
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
local q32, key32 = request(32)
ctx.commands[key32] = command(32)
local h32 = R.open(reg, q32, ctx)
local d32 = h32 and R.decide(reg, h32, ctx)
local b32 = h32 and bind(h32, key32)
local p32 = h32 and R.authorizePhysical(reg, h32, ctx, "veh-permit:1")
source.level = 100
local meter32 = h32 and R.beginTankMeter(reg, h32, ctx)
local zero32 = meter32 and R.finishTankMeter(reg, h32, meter32, ctx)
local _, token32 = endedToken(q32)
local forged = measured(q32)
forged.debitedBy = "soil"
forged.evidence = { kind = "soilFallback", litres = 4, ref = "caller-forged" }
local refused32, reason32 = R.settleModel(reg, h32, forged, ctx)
T.ok("2M-P2C-PERMIT-CALLER-SOIL-FALLBACK-CANNOT-INVENT-DRAIN",
    d32 ~= nil and b32 ~= nil and p32 ~= nil and zero32 ~= nil
        and token32 ~= nil and refused32 == nil
        and reason32 == "NO_DEBIT_EVIDENCE"
        and source.level == 100 and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "a permitted native cycle with zero source loss cannot publish a caller-named Soil fallback"
        .. " refused=" .. tostring(reason32))
end


do
-- This isolated receipt chronology models the finalizer's private callback.
-- The separate R8 tests exercise the installed HookManager predecessor/meter;
-- this row checks that settlement consumes both halves without caller litres.
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
source.level, source.fillType = 100, 7
local q33, key33 = request(33)
ctx.commands[key33] = command(33)
local h33 = R.open(reg, q33, ctx)
local d33 = R.decide(reg, h33, ctx)
local b33 = bind(h33, key33)
local p33 = R.authorizePhysical(reg, h33, ctx, "veh-permit:1")
local wrapped = SoilSpotCycleCapture.wrapProcessor(ctx.capture,
    function(v)
        v.spec_sprayer.workAreaParameters.isActive = true
        return 1, 1
    end, function() return true end)
workArea.preprocessingFunction(vehicle, workArea, 16)
wrapped(vehicle, workArea, 16)
source.level = 96
local savedHook = HookManager
local privateReceipt = {}
HookManager = setmetatable({ consumeSprayerSpotNativeEndEvidence =
    function(receipt, capture, v)
        if receipt ~= privateReceipt or capture ~= ctx.capture
            or v ~= vehicle then return nil end
        return { source = source, index = 1, fillType = 7,
            before = 100, after = 96, delta = 4, commanded = 4,
            clampResidual = 0, nativeActive = true }
    end }, { __index = savedHook })
local finalizer = SoilSpotCycleCapture.makeEndFinalizer(ctx.capture)
local finished = finalizer({}, vehicle, privateReceipt)
local outcome = SoilSpotCycleCapture.takeEndOutcome(ctx.capture, vehicle)
HookManager = savedHook
ctx.endedToken = outcome and outcome.token
T.ok("2M-P2C-PRODUCTION-SETTLE-IS-PAIRED-ONLY",
    R.settle == R.settlePhysical and type(R.settleModel) == "function"
        and SoilApplicationReceipt.settleModel == nil,
    "the old caller-meter model has a separate test-only name")
local legacy33, legacyCode33 = R.settle(reg, h33, measured(q33), ctx)
T.ok("2M-P2C-OLD-MEASURE-SIGNATURE-CANNOT-PUBLISH",
    legacy33 == nil and legacyCode33 == "NOT_SERVER"
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "production settle does not accept a caller litres argument")
local settled33, code33 = R.settle(reg, h33, ctx)
T.ok("2M-P2C-PAIRED-END-SETTLES-WITHOUT-CALLER-LITRES",
    d33 ~= nil and b33 ~= nil and p33 ~= nil and finished == true
        and type(settled33) == "table" and settled33.state == "settled"
        and settled33.debit.litres == 4
        and settled33.physicalSourceLossLitres == 4
        and settled33.residualLitres == 0
        and settled33.soilCredit == 4 and settled33.writes > 0
        and F.get(reg.stores.nitrogen, gx, gz) > 20,
    "paired private meter and geometry publish one real-product Soil effect: "
        .. tostring(code33))
local replay33, replayCode33 = R.settlePhysical(reg, h33, ctx)
T.ok("2M-P2C-PAIRED-END-CANNOT-REPLAY",
    replay33 == nil and replayCode33 == "ALREADY_SETTLED",
    "the consumed end cannot publish twice")
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
source.level, source.fillType = 100, 7
local q34, key34 = request(34)
ctx.commands[key34] = command(34)
local h34 = R.open(reg, q34, ctx)
R.decide(reg, h34, ctx)
bind(h34, key34)
R.authorizePhysical(reg, h34, ctx, "veh-permit:1")
endedToken(q34)
local noPair, noPairCode = R.settle(reg, h34, ctx)
T.ok("2M-P2C-GEOMETRY-ONLY-END-CANNOT-SETTLE-PHYSICAL",
    noPair == nil and noPairCode == "PHYSICAL_RECEIPT_REQUIRED"
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "an unpaired caller-ended token is not a physical source meter")
end

local function pairedEndForCurrentCycle(before, delta, commanded, residual)
    local captured = ctx.capture
    local wrapped = SoilSpotCycleCapture.wrapProcessor(captured,
        function(v)
            v.spec_sprayer.workAreaParameters.isActive = true
            return 1, 1
        end, function() return true end)
    workArea.preprocessingFunction(vehicle, workArea, 16)
    wrapped(vehicle, workArea, 16)
    source.level = before - delta
    if source.level == 0 then source.fillType = FillType.UNKNOWN end
    local savedHook, privateReceipt = HookManager, {}
    HookManager = setmetatable({ consumeSprayerSpotNativeEndEvidence =
        function(receipt, capture, v)
            if receipt ~= privateReceipt or capture ~= captured
                or v ~= vehicle then return nil end
            return { source = source, index = 1, fillType = 7,
                before = before, after = source.level,
                delta = delta, commanded = commanded,
                clampResidual = residual == nil and delta - commanded
                    or residual, nativeActive = true }
        end }, { __index = savedHook })
    local finalizer = SoilSpotCycleCapture.makeEndFinalizer(captured)
    local finished = finalizer({}, vehicle, privateReceipt)
    local outcome = SoilSpotCycleCapture.takeEndOutcome(captured, vehicle)
    HookManager = savedHook
    ctx.endedToken = outcome and outcome.token
    return finished, outcome
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
FillType = { UNKNOWN = 0 }
source.level, source.fillType = 4.000005, 7
source.getFillUnitLastValidFillType = function() return 7 end
local q35, key35 = request(35)
ctx.commands[key35] = command(35)
local h35 = R.open(reg, q35, ctx)
R.decide(reg, h35, ctx)
bind(h35, key35)
R.authorizePhysical(reg, h35, ctx, "veh-permit:1")
local finished35 = pairedEndForCurrentCycle(4.000005, 4.000005, 4)
local settled35 = R.settlePhysical(reg, h35, ctx)
T.ok("2M-P2C-PAIRED-NATIVE-ZERO-CLAMP-KEEPS-RESIDUAL-SEPARATE",
    finished35 == true and type(settled35) == "table"
        and settled35.state == "settled" and settled35.debit.litres == 4
        and math.abs(settled35.physicalSourceLossLitres - 4.000005) < 1e-9
        and math.abs(settled35.residualLitres - 0.000005) < 1e-9
        and settled35.soilCredit == 4
        and F.get(reg.stores.nitrogen, gx, gz) > 20,
    "native zero clamp is physical disappearance, not extra applied dose")
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
source.level, source.fillType = 100, 7
local q36, key36 = request(36)
ctx.commands[key36] = command(36)
local h36 = R.open(reg, q36, ctx)
R.decide(reg, h36, ctx)
bind(h36, key36)
R.authorizePhysical(reg, h36, ctx, "veh-permit:1")
local finished36 = pairedEndForCurrentCycle(100, 4, 4)
local swapped = { id = source.id, level = source.level,
    getFillUnitFillLevel = source.getFillUnitFillLevel,
    getFillUnitFillType = source.getFillUnitFillType,
    fillType = 7 }
vehicle.spec_sprayer.workAreaParameters.sprayVehicle = swapped
local held36 = R.settlePhysical(reg, h36, ctx)
vehicle.spec_sprayer.workAreaParameters.sprayVehicle = source
T.ok("2M-P2C-PAIRED-EQUAL-ID-SOURCE-SWAP-HOLDS-FULL-LOSS",
    finished36 == true and type(held36) == "table"
        and held36.state == "held" and held36.held == "PRODUCT_MISMATCH"
        and held36.residualLitres == 4 and held36.writes == 0
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "a stable public source ID does not replace the private source object")
end

do
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
source.level, source.fillType = 100, 7
local q37, key37 = request(37)
ctx.commands[key37] = command(37)
local h37 = R.open(reg, q37, ctx)
R.decide(reg, h37, ctx)
bind(h37, key37)
R.authorizePhysical(reg, h37, ctx, "veh-permit:1")
local finished37 = pairedEndForCurrentCycle(100, 4, 4)
ctx.commands[key37].units[1].rate = 2
local held37 = R.settlePhysical(reg, h37, ctx)
T.ok("2M-P2C-PAIRED-COMMAND-DRIFT-HOLDS-PHYSICAL-LOSS",
    finished37 == true and type(held37) == "table"
        and held37.state == "held" and held37.held == "COMMAND_MISMATCH"
        and held37.physicalSourceLossLitres == 4
        and held37.residualLitres == 4 and held37.writes == 0
        and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "a changed command cannot publish despite a real paired end")
end

do
F.set(reg.stores.nitrogen, gx, gz, 60, 5)
source.level, source.fillType = 100, 7
local q38, key38 = request(38)
ctx.commands[key38] = command(38)
ctx.commands[key38].units[1].rate = 0
local h38 = R.open(reg, q38, ctx)
local d38 = R.decide(reg, h38, ctx)
bind(h38, key38)
R.authorizePhysical(reg, h38, ctx, "veh-permit:1")
local capture = ctx.capture
local grant = capture:sealSuppression(vehicle)
local predecessorCalls = 0
local wrapped = SoilSpotCycleCapture.wrapProcessor(capture,
    function()
        predecessorCalls = predecessorCalls + 1
        return 1, 1
    end, function() return true end, grant)
workArea.preprocessingFunction(vehicle, workArea, 16)
local changed, total = wrapped(vehicle, workArea, 16)
local savedHook, privateReceipt = HookManager, {}
HookManager = setmetatable({ consumeSprayerSpotNativeEndEvidence =
    function(receipt, matched, v)
        if receipt ~= privateReceipt or matched ~= capture
            or v ~= vehicle then return nil end
        return { source = source, index = 1, fillType = 7,
            before = 100, after = 100, delta = 0, commanded = 0,
            clampResidual = 0, nativeActive = false }
    end }, { __index = savedHook })
local finalizer = SoilSpotCycleCapture.makeEndFinalizer(capture)
local finished = finalizer({}, vehicle, privateReceipt)
local outcome = SoilSpotCycleCapture.takeEndOutcome(capture, vehicle)
HookManager = savedHook
ctx.endedToken, ctx.closedToken = outcome and outcome.token, nil
local settled38, code38 = R.settle(reg, h38, ctx)
T.ok("2M-P2C-PAIRED-ALL-KNOWN-NO-NEED-SUPPRESSED-ZERO-SPEND",
    d38 ~= nil and d38.workAreas[1].actuated == false
        and grant ~= nil and changed == 0 and total == 0
        and predecessorCalls == 0 and finished == true
        and type(settled38) == "table" and settled38.state == "settled"
        and settled38.debit.litres == 0 and settled38.writes == 0
        and settled38.soilCredit == 0 and source.level == 100
        and F.get(reg.stores.nitrogen, gx, gz) == 60,
    "closed commanded WorkArea is privately suppressed and settles zero: "
        .. tostring(code38))
end

do
F.set(reg.stores.nitrogen, gx, gz, 60, 5)
source.level, source.fillType = 100, 7
local q39, key39 = request(39)
ctx.commands[key39] = command(39)
ctx.commands[key39].units[1].rate = 0
local h39 = R.open(reg, q39, ctx)
R.decide(reg, h39, ctx)
bind(h39, key39)
R.authorizePhysical(reg, h39, ctx, "veh-permit:1")
local capture = ctx.capture
local savedHook, privateReceipt = HookManager, {}
HookManager = setmetatable({ consumeSprayerSpotNativeEndEvidence =
    function(receipt, matched, v)
        if receipt ~= privateReceipt or matched ~= capture
            or v ~= vehicle then return nil end
        return { source = source, index = 1, fillType = 7,
            before = 100, after = 100, delta = 0, commanded = 0,
            clampResidual = 0, nativeActive = false }
    end }, { __index = savedHook })
local finalizer = SoilSpotCycleCapture.makeEndFinalizer(capture)
local finished = finalizer({}, vehicle, privateReceipt)
local outcome = SoilSpotCycleCapture.takeEndOutcome(capture, vehicle)
HookManager = savedHook
ctx.endedToken, ctx.closedToken = outcome and outcome.token, nil
local held39 = R.settle(reg, h39, ctx)
T.ok("2M-P2C-UNSEALED-EMPTY-CAPTURE-CANNOT-PROVE-CLOSED-CYCLE",
    finished == true and type(held39) == "table"
        and held39.state == "held" and held39.held == "COMMAND_MISMATCH"
        and type(held39.debit) == "table"
        and held39.debit.litres == 0 and held39.residualLitres == 0
        and held39.writes == 0 and F.get(reg.stores.nitrogen, gx, gz) == 60,
    "zero private meter alone is not proof that the intended unit was closed")
end

do
-- A decided N receipt must not reserve N+1's single private command seal.
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
local persistent = SoilSpotCycleCapture.new()
persistent.nextSequence[vehicle] = 39
local oldReq, oldKey = request(40, persistent)
local firstBegin = persistent:begin(vehicle)
ctx.commands[oldKey] = command(40)
local oldHandle = R.open(reg, oldReq, ctx)
local oldDecision = R.decide(reg, oldHandle, ctx)
local endedOld = persistent:finish(vehicle)
local nextBegin = persistent:begin(vehicle)
local nextReq, nextKey = request(41, persistent)
ctx.commands[nextKey] = command(41)
local nextHandle = R.open(reg, nextReq, ctx)
local nextDecision = R.decide(reg, nextHandle, ctx)
local stale, staleReason = R.bindCommand(reg, oldHandle,
    ctx.commands[oldKey], ctx)
local fresh, freshReason = R.bindCommand(reg, nextHandle,
    ctx.commands[nextKey], ctx)
T.ok("2M-P2C-STALE-N-CANNOT-SEAL-NEXT-CYCLE",
    firstBegin == 40 and nextBegin == 41 and endedOld ~= nil
        and oldDecision ~= nil and nextDecision ~= nil
        and stale == nil and staleReason == "COMMAND_MISMATCH"
        and fresh ~= nil and freshReason == nil,
    "stale decided receipt refuses without consuming the next cycle's seal: "
        .. tostring(firstBegin) .. "/" .. tostring(nextBegin)
        .. " old=" .. tostring(oldDecision)
        .. " next=" .. tostring(nextDecision)
        .. " stale=" .. tostring(staleReason)
        .. " fresh=" .. tostring(freshReason))
end

do
-- Keep an unexpected same-source physical loss visible even though no cell
-- can be credited from a total-cycle meter mismatch.
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
source.level, source.fillType = 100, 7
local q42, key42 = request(42)
ctx.commands[key42] = command(42)
local h42 = R.open(reg, q42, ctx)
local d42 = R.decide(reg, h42, ctx)
local b42 = bind(h42, key42)
local p42 = R.authorizePhysical(reg, h42, ctx, "veh-permit:1")
local finished42 = pairedEndForCurrentCycle(100, 6, 4, 0)
local held42 = R.settlePhysical(reg, h42, ctx)
local repeat42, reason42 = R.settlePhysical(reg, h42, ctx)
T.ok("2M-P2C-PAIRED-NATIVE-EXCESS-RETAINED-NO-SOIL-WRITE",
    d42 ~= nil and b42 ~= nil and p42 ~= nil and finished42 == true
        and type(held42) == "table" and held42.state == "held"
        and held42.held == "MEASUREMENT_MISMATCH"
        and held42.physicalSourceLossLitres == 6
        and held42.residualLitres == 6 and held42.writes == 0
        and F.get(reg.stores.nitrogen, gx, gz) == 20
        and repeat42 == nil and reason42 == "ALREADY_SETTLED",
    "private actual source loss remains visible without inventing cell litres: "
        .. "decision=" .. tostring(d42) .. " bind=" .. tostring(b42)
        .. " permit=" .. tostring(p42) .. " end=" .. tostring(finished42)
        .. " held=" .. tostring(held42 and held42.held)
        .. " loss=" .. tostring(held42 and held42.physicalSourceLossLitres)
        .. " residual=" .. tostring(held42 and held42.residualLitres)
        .. " replay=" .. tostring(reason42))
end

for _, case in ipairs({
    { seq = 43, extra = 5e-10, state = "settled" },
    { seq = 44, extra = 5e-7, state = "held" },
}) do
    F.set(reg.stores.nitrogen, gx, gz, 20, 5)
    source.level, source.fillType = 100, 7
    local req, key = request(case.seq)
    ctx.commands[key] = command(case.seq)
    local handle = R.open(reg, req, ctx)
    local decision = R.decide(reg, handle, ctx)
    local bound = bind(handle, key)
    local permit = R.authorizePhysical(reg, handle, ctx, "veh-permit:1")
    local ended = pairedEndForCurrentCycle(100, 4 + case.extra, 4, 0)
    local receipt = R.settlePhysical(reg, handle, ctx)
    T.ok("2M-P2C-PAIRED-METER-TOLERANCE-" .. case.seq,
        decision ~= nil and bound ~= nil and permit ~= nil
            and ended == true and type(receipt) == "table"
            and receipt.state == case.state
            and (case.state ~= "held" or (receipt.held == "MEASUREMENT_MISMATCH"
                and receipt.writes == 0
                and receipt.residualLitres == receipt.physicalSourceLossLitres)),
        "the end and settlement use the same non-clamp threshold: "
            .. tostring(receipt and receipt.state)
            .. "/" .. tostring(receipt and receipt.held))
end

do
-- The exclusive fallback can decide only after the genuine sequential
-- preprocessing/processor pair has been captured and suppressed. A caller's
-- prepared table cannot supply the authority for this route.
local priorMission = g_currentMission
g_currentMission = {}
F.set(reg.stores.nitrogen, gx, gz, 20, 5)
source.level, source.fillType = 100, 7
local req, key = request(45)
local cap = ctx.capture
local grant = cap:sealSuppression(vehicle)
workArea.preprocessingFunction(vehicle, workArea, 16)
local changed, total = SoilSpotCycleCapture.wrapProcessor(cap,
    function() error("native processor must not run") end,
    function() return true end, grant)(vehicle, workArea, 16)
ctx.admissions[key].prepared = {}
local alias = { cycleKey = { vehicleKey = 'other-name', cycleSeq = req.cycleKey.cycleSeq },
    product = req.product, policy = req.policy, effects = req.effects,
    workAreas = { { id = 'other-name:1', nativeIndex = 1, sweep = sweep } } }
local farmlandDomain = ctx.resolver.farmlandDomain
local reentered, reenterWhy
ctx.resolver.farmlandDomain = function(...)
    ctx.resolver.farmlandDomain = farmlandDomain
    reentered, reenterWhy = R.openPostAdmission(reg, alias, ctx)
    return farmlandDomain(...)
end
local handle, openReason = R.openPostAdmission(reg, req, ctx)
T.ok('2M-P2C-REENTRANT-PROJECTION-CANNOT-OPEN-A-SECOND-RECEIPT',
    reentered == nil and reenterWhy == 'DUPLICATE_CYCLE',
    'the actual cycle is reserved before reading the live farmland domain')
local duplicate, duplicateReason = R.openPostAdmission(reg, alias, ctx)
T.ok('2M-P2C-ONE-RECEIPT-PER-CAPTURE-REGARDLESS-OF-REQUEST-NAME',
    duplicate == nil and duplicateReason == 'DUPLICATE_CYCLE',
    'the captured server cycle owns the receipt even when the request is renamed')
local decision = handle and R.decide(reg, handle, ctx)
ctx.commands[key] = command(45)
local bound, bindReason = handle and R.bindCommand(reg, handle,
    ctx.commands[key], ctx)
local permit, permitReason = handle and R.authorizePhysical(reg,
    handle, ctx, "veh-permit:1")
T.ok("2M-P2C-REAL-LATE-ADMISSION-BINDS-ONE-COMMAND",
    changed == 0 and total == 0 and openReason == nil
        and decision ~= nil and decision.state == "decided"
        and bound ~= nil and bindReason == nil
        and permit ~= nil and permitReason == nil
        and source.level == 100 and F.get(reg.stores.nitrogen, gx, gz) == 20,
    "server-owned post-admission decision/bind/permit before Sprayer end: "
        .. tostring(openReason) .. "/" .. tostring(bindReason)
        .. "/" .. tostring(permitReason))
local replay, replayWhy = R.bindCommand(reg, handle, ctx.commands[key], ctx)
T.ok("2M-P2C-REAL-LATE-COMMAND-CANNOT-RESEAL",
    replay == nil and replayWhy == "NOT_DECIDED",
    "late command already permitted and cannot be rebound")
cap:cancel(vehicle)
cap:detachAdmissions(vehicle)
local fresh = request(45)
local freshCapture = ctx.capture
local freshGrant = freshCapture:sealSuppression(vehicle)
workArea.preprocessingFunction(vehicle, workArea, 16)
SoilSpotCycleCapture.wrapProcessor(freshCapture,
    function() error('native processor must not run') end,
    function() return true end, freshGrant)(vehicle, workArea, 16)
local freshHandle, freshWhy = R.openPostAdmission(reg, fresh, ctx)
T.ok('2M-P2C-RETIRED-CAPTURE-DOES-NOT-BLOCK-A-NEW-OWNER',
    freshCapture ~= cap and freshHandle ~= nil and freshWhy == nil,
    'a new actual capture may admit the same vehicle and numeric sequence after retirement')
freshCapture:cancel(vehicle)
freshCapture:detachAdmissions(vehicle)
g_currentMission = priorMission
end

do
-- An actually admitted unit whose known square is already at target stays
-- physically closed; a zero-rate late command cannot be promoted to paint.
local priorMission = g_currentMission
g_currentMission = {}
F.set(reg.stores.nitrogen, gx, gz, 50, 5)
source.level, source.fillType = 100, 7
local req, key = request(46)
local cap = ctx.capture
local grant = cap:sealSuppression(vehicle)
workArea.preprocessingFunction(vehicle, workArea, 16)
SoilSpotCycleCapture.wrapProcessor(cap,
    function() error("native processor must not run") end,
    function() return true end, grant)(vehicle, workArea, 16)
local handle, openReason = R.openPostAdmission(reg, req, ctx)
local decision = handle and R.decide(reg, handle, ctx)
ctx.commands[key] = command(46)
ctx.commands[key].units[1].rate = 0
local bound, bindReason = handle and R.bindCommand(reg, handle,
    ctx.commands[key], ctx)
local permitted, permitReason = handle and R.authorizePhysical(reg,
    handle, ctx, "veh-permit:1")
T.ok("2M-P2C-LATE-ADMITTED-ALL-CLOSED-ZERO-COMMAND",
    openReason == nil and decision ~= nil
        and decision.workAreas[1].actuated == false
        and bound ~= nil and bindReason == nil
        and bound.expectedCommandedLitres == 0
        and permitted ~= nil and permitted.rate == 0
        and permitReason == nil and source.level == 100,
    "known at-target ground remains closed after actual admission: "
        .. tostring(openReason) .. "/" .. tostring(bindReason)
        .. "/" .. tostring(permitReason))
local ended = cap:finishForReceipt(vehicle)
T.ok("2M-P2C-LATE-ZERO-END-HAS-NO-POSITIVE-FALLBACK",
    ended ~= nil and #SoilSpotCycleCapture.takeReceipt(cap,
        ended, vehicle, 46).units == 1,
    "the admitted but closed unit remains a zero-work record")
cap:detachAdmissions(vehicle)
g_currentMission = priorMission
end

do
local priorMission, transform = g_currentMission, getWorldTranslation
g_currentMission = {}
local function beginLate(sequence)
    local req = request(sequence)
    local cap = ctx.capture
    local grant = cap:sealSuppression(vehicle)
    workArea.preprocessingFunction(vehicle, workArea, 16)
    SoilSpotCycleCapture.wrapProcessor(cap, function() error('native processor must not run') end,
        function() return true end, grant)(vehicle, workArea, 16)
    return req, cap
end
local req, cap = beginLate(47)
local inside, insideWhy
getWorldTranslation = function(...)
    getWorldTranslation = transform
    inside, insideWhy = R.openPostAdmission(reg, req, ctx)
    return transform(...)
end
local outer, outerWhy = R.openPostAdmission(reg, req, ctx)
T.ok('2M-P2C-TRANSFORM-CALLBACK-CANNOT-STEAL-THE-INITIATING-RECEIPT',
    inside == nil and insideWhy == 'DUPLICATE_CYCLE' and outer ~= nil and outerWhy == nil,
    'reserve the exact active cycle before sampling the WorkArea transform')
cap:cancel(vehicle)
cap:detachAdmissions(vehicle)

local failing, failedCapture = beginLate(48)
getWorldTranslation = function() error('native transform unreadable') end
local failed, failedWhy = R.openPostAdmission(reg, failing, ctx)
getWorldTranslation = transform
local retried, retryWhy = R.openPostAdmission(reg, failing, ctx)
T.ok('2M-P2C-FAILED-FIRST-SNAPSHOT-RETIRES-ONLY-THE-ATTEMPTED-CYCLE',
    failed == nil and failedWhy ~= nil and retried == nil and retryWhy == 'DUPLICATE_CYCLE',
    'a captured cycle with a failed first snapshot cannot retry even after the transform recovers')
failedCapture:cancel(vehicle)
failedCapture:detachAdmissions(vehicle)
local nextRequest, nextCapture = beginLate(49)
local nextHandle = R.openPostAdmission(reg, nextRequest, ctx)
T.ok('2M-P2C-NEW-ADMISSION-AFTER-FAILED-TRANSFORM-CAN-OPEN', nextHandle ~= nil,
    'a distinct current capture is not held by the prior failed snapshot')
nextCapture:cancel(vehicle)
nextCapture:detachAdmissions(vehicle)
g_currentMission = priorMission
end

do
    local priorMission, priorRoute = g_currentMission, HookManager.resolveSpotNativeSprayRoute
    local wap = vehicle.spec_sprayer.workAreaParameters
    local priorSprayType = wap.sprayType
    wap.sprayType = 4
    g_currentMission = {}
    HookManager.resolveSpotNativeSprayRoute = function(fill)
        if fill == 7 then return 4, 4, "NATIVE_HERBICIDE" end
    end
    local function beginWeed(sequence, width)
        local req = request(sequence)
        if width then
            local far = { x = x0 + width, z = z0 }
            workArea.width = far
            req.workAreas[1].sweep = { start = sweep.start, width = far, height = sweep.height }
        end
        req.policy, req.effects = { kind = "herbicideNeed" }, {}
        local cap = ctx.capture
        local grant = cap:sealSuppression(vehicle)
        workArea.preprocessingFunction(vehicle, workArea, 16)
        SoilSpotCycleCapture.wrapProcessor(cap,
            function() error("the herbicide probe must suppress native application") end,
            function() return true end, grant)(vehicle, workArea, 16)
        return cap, req
    end
    local function release(cap)
        cap:cancel(vehicle)
        cap:detachAdmissions(vehicle)
    end
    local observed = { kind = "native-weed", width = 2, height = 2,
        calibrationRevision = 1, eligiblePixels = 2, states = { 0, 1, 2, 6 }, targets = { 0, 6, 6, 6 } }
    local requested = 0
    local beforeResolver = ctx.resolver
    ctx.resolver = {
        farmlandDomain = beforeResolver.farmlandDomain,
        resolve = beforeResolver.resolve,
        epoch = beforeResolver.epoch,
        cellAccess = function(x, z, field) return (x == gx or x == gx + 1) and z == gz and field == 5 end,
        herbicideAt = function(x, z, field)
            requested = requested + 1
            if x == gx and z == gz and field == 5 then return observed end
        end,
    }
    local cap, req = beginWeed(53)
    local priorConstants, priorFillManager, priorSoilManager, priorRate =
        SoilConstants, g_fillTypeManager, g_SoilFertilityManager, HookManager.getMapBaseRate
    SoilConstants = { SPRAYER_RATE = { BASE_RATES = { HERBICIDE = { value = 1.5 } } } }
    local stockFill = { index = 7, name = "HERBICIDE" }
    local litresHa, observedFarm, groupedLitres, quoteMatches, readbackFarm = 216, nil, nil, false, nil
    g_fillTypeManager = { getFillTypeByIndex = function(_, fill) if fill == 7 then return stockFill end end }
    g_SoilFertilityManager = { settings = { enabled = true, weedPressure = true } }
    HookManager.getMapBaseRate = function(_, product)
        if product == stockFill then return { value = litresHa, unit = "liquid" } end
    end
    local weedResolver = ctx.resolver
    local planner = SoilSpotPlanner.new(reg, {
        isReady = function() return true end,
        modeFor = function() return "stockHerbicide", 1, 7, source, 1 end,
        revision = weedResolver.epoch, farmlandDomain = weedResolver.farmlandDomain,
        resolve = weedResolver.resolve,
        cellAccess = function(_, ...) return weedResolver.cellAccess(...) end,
        herbicideAt = function(_, x, z, id, farmId)
            observedFarm = farmId
            return weedResolver.herbicideAt(x, z, id)
        end,
        previewHerbicidePressure = function(_, byField, requestedFarm)
            if requestedFarm ~= 5 or byField[5] == nil then return nil end
            groupedLitres = byField[5]
            return { { fieldId = 5, day = 3, litres = groupedLitres } },
                function() return quoteMatches end
        end,
        beginHerbicideRasterReadback = function(_, x, z, id, farmId, sample)
            readbackFarm = farmId
            if x == gx and z == gz and id == 5 and sample == observed then
                return function() error("planning must not consume post-effect readback") end,
                    function() return true end
            end
        end,
    })
    local plan = planner and planner:plan(vehicle, cap:lateAdmissionSnapshot(vehicle), reg)
    T.ok("shared server planner uses configured native litres rather than the pressure dose constant",
        plan ~= nil and plan.policy.kind == "herbicideNeed" and #plan.effects == 0
            and planner:rate(vehicle, nil, nil, plan) == 216 / 10000,
        "field-pressure bookkeeping is a different rate from the implement's physical usage")
    local finishRead, effectScope
    if plan and plan.resolver.beginHerbicideRasterReadback then
        finishRead, effectScope = plan.resolver.beginHerbicideRasterReadback(gx, gz, 5, observed)
    end
    T.ok("the selected field and actual farm bind the planner's native readback constructor",
        type(finishRead) == "function" and type(effectScope) == "function" and effectScope()
            and readbackFarm == 5, "before-effect checks never consume post-effect evidence")
    if plan then ctx.resolver, req.policy, req.effects = plan.resolver, plan.policy, plan.effects end
    local handle, why = R.openPostAdmission(reg, req, ctx)
    local result = handle and R.decide(reg, handle, ctx)
    T.ok("weed need uses the admitted square's server raster with no nutrient effects",
        result ~= nil and result.workAreas[1].actuated and result.cells[1].state == "treat"
            and result.cells[1].weedPixels == 2 and #result.effects == 0 and requested == 1 and observedFarm == 5,
        "expected the actual captured WorkArea to produce a weed need: " .. tostring(why))
    do
        local private, helpers
        for i = 1, 40 do
            local name, value = debug.getupvalue(SoilApplicationReceipt.decide, i)
            if name == nil then break end
            if name == "PRIVATE" then private = value end
            if name == "DURABLE_PROOFS" then helpers = value end
        end
        local state, priorObservation, painter = private[handle], observed, SoilSpotNativePainter
        local plannedCell = result.cells[1]
        local snapshot = state.snapshots[gx .. ":" .. gz]
        observed = { kind = "native-weed", width = 2, height = 2,
            calibrationRevision = 1, eligiblePixels = 0,
            states = { 0, 6, 6, 6 }, targets = { 0, 6, 6, 6 } }
        T.eq("post-treatment pixels without verified progress remain an unexpected change",
            helpers._matchesCellSnapshot(state, ctx.resolver, plannedCell, snapshot, true), false)
        local index = 1
        local read = function() return index, 2 end
        SoilSpotNativePainter = { verifiedHerbicideCell = read }
        state.fallbackVerifiedHerbicideCell, state.fallbackPaintProcessing = read, true
        T.eq("a verified square moving to its exact targets does not stale the next cell",
            helpers._matchesCellSnapshot(state, ctx.resolver, plannedCell, snapshot, true), true)
        T.eq("the pre-debit comparison still requires the original weeds",
            helpers._matchesCellSnapshot(state, ctx.resolver, plannedCell, snapshot, false), false)
        index = 2
        T.eq("progress belonging to another WorkArea cannot advance the snapshot",
            helpers._matchesCellSnapshot(state, ctx.resolver, plannedCell, snapshot, true), false)
        index = 1
        observed.states[2], observed.targets[2] = 7, 7
        T.eq("an unintended post-treatment state with the same count is not accepted",
            helpers._matchesCellSnapshot(state, ctx.resolver, plannedCell, snapshot, true), false)
        state.fallbackVerifiedHerbicideCell, state.fallbackPaintProcessing = nil, nil
        observed, SoilSpotNativePainter = priorObservation, painter
        T.eq("an issued weed decision alone cannot authorize pressure publication",
            helpers._herbicideLedgerPhase(state), false)
        -- Model the private lifecycle shape separately from the engine: the
        -- real command is still held at the shipped positive gate below.
        local model = { public = { state = "publishing" },
            herbicideLedgerPending = true, fallbackPaintAttempted = true,
            herbicide = state.herbicide,
            herbicidePaintResult = { { gx = gx, gz = gz, unitIndex = 1, weedPixels = 2 } },
            herbicideVerifiedCells = { [gx .. ":" .. gz] = true },
            fallbackPhysical = { source = source, index = 1, fullDose = true, eligible = 4, observed = 4.000001 },
            debitEvidence = { kind = "soilFallback", source = source, index = 1, litres = 4, physicalLitres = 4.000001 } }
        T.eq("the expressly pending measured ledger uses the publishing phase",
            helpers._herbicideLedgerPhase(model), true)
        model.debitEvidence.physicalLitres = 4
        T.eq("a changed physical residue refuses even when eligible litres match",
            helpers._herbicideLedgerPhase(model), false)
        model.debitEvidence.physicalLitres = 4.000001
        model.fallbackPaintProcessing = true
        T.eq("no pressure publication while a native paint callback is open",
            helpers._herbicideLedgerPhase(model), false)
        model.fallbackPaintProcessing = false
        model.public.herbicidePressurePublished = true
        T.eq("a previously published ledger cannot replay the same measured evidence",
            helpers._herbicideLedgerPhase(model), false)
    end
    local key = "veh-permit\0" .. 53
    ctx.commands[key] = command(53)
    ctx.commands[key].units[1].rate = 216 / 10000
    local bound, reason
    local originalReadback = ctx.resolver.beginHerbicideRasterReadback
    ctx.resolver.beginHerbicideRasterReadback = function() return nil end
    if handle then bound, reason = R.bindCommand(reg, handle, ctx.commands[key], ctx) end
    T.ok("replacing only the planned readback owner invalidates the physical command",
        bound == nil and reason == "STALE_TOKEN" and source.level == 100, tostring(reason))
    ctx.resolver.beginHerbicideRasterReadback = originalReadback
    if handle then bound, reason = R.bindCommand(reg, handle, ctx.commands[key], ctx) end
    T.ok("stale grouped field pressure refuses before the positive command is sealed",
        bound == nil and reason == "HERBICIDE_BUDGET_UNAVAILABLE"
            and groupedLitres == 4 * (216 / 10000) and source.level == 100, tostring(reason))
    quoteMatches = true
    if handle then bound, reason = R.bindCommand(reg, handle, ctx.commands[key], ctx) end
    T.ok("uncomposed positive herbicide cannot issue a physical command",
        bound == nil and reason == "HERBICIDE_SETTLEMENT_UNAVAILABLE" and source.level == 100,
        tostring(reason))
    litresHa = litresHa + 1
    T.eq("a changed actual implement rate invalidates the planned herbicide command",
        plan and plan.resolver.epoch(), 0)
    release(cap)
    ctx.resolver = weedResolver
    SoilConstants, g_fillTypeManager, g_SoilFertilityManager, HookManager.getMapBaseRate =
        priorConstants, priorFillManager, priorSoilManager, priorRate

    local mixedCapture, mixed = beginWeed(54, 4)
    local mixedHandle = R.openPostAdmission(reg, mixed, ctx)
    local mixedView = mixedHandle and R.decide(reg, mixedHandle, ctx)
    T.ok("needy weed plus unknown neighbor closes an indivisible WorkArea",
        mixedView ~= nil and not mixedView.workAreas[1].actuated
            and mixedView.workAreas[1].closedReason == "MIXED_UNKNOWN_CLOSED"
            and mixedView.cells[2].reason == "UNKNOWN_WEED",
        "missing native coverage must not turn into a weed-free square")
    release(mixedCapture)

    observed = { kind = "native-weed", width = 2, height = 2, calibrationRevision = 1,
        eligiblePixels = 0, states = { 0, 6, 0, 6 }, targets = { 0, 6, 0, 6 } }
    local clearCapture, clear = beginWeed(55)
    local clearHandle = R.openPostAdmission(reg, clear, ctx)
    local clearView = clearHandle and R.decide(reg, clearHandle, ctx)
    T.ok("known clear ground closes without spending",
        clearView ~= nil and clearView.cells[1].state == "skip"
            and clearView.cells[1].weedPixels == 0 and not clearView.workAreas[1].actuated,
        "known clear and unknown require distinct diagnostics")
    local clearKey = "veh-permit\0" .. 55
    ctx.commands[clearKey] = command(55)
    ctx.commands[clearKey].units[1].rate = 0
    local closed = clearHandle and R.bindCommand(reg, clearHandle, ctx.commands[clearKey], ctx)
    local originalReader = weedResolver.herbicideAt
    weedResolver.herbicideAt = function(...) return originalReader(...) end
    local displaced, displacedReason
    if closed then displaced, displacedReason = R.authorizePhysical(reg, clearHandle, ctx, "veh-permit:1") end
    T.ok("a substituted weed reader with identical pixels and epoch cannot consume the command",
        displaced == nil and displacedReason == "STALE_TOKEN", tostring(displacedReason))
    weedResolver.herbicideAt = originalReader
    observed.states[1], observed.targets[1] = 6, 6
    local drifted, driftReason
    if closed then drifted, driftReason = R.authorizePhysical(reg, clearHandle, ctx, "veh-permit:1") end
    T.ok("changed pixels invalidate the receipt even when eligible count and calibration are unchanged",
        drifted == nil and driftReason == "CELL_CHANGED", tostring(driftReason))
    observed.states[1], observed.targets[1] = 0, 0
    local closedPermit = closed and R.authorizePhysical(reg, clearHandle, ctx, "veh-permit:1")
    T.ok("the original known-clear command admits zero physical rate without stock loss",
        closedPermit ~= nil and closedPermit.rate == 0 and source.level == 100, "zero closed permit")
    release(clearCapture)

    observed.targets[2] = 2
    local malformedCapture, malformed = beginWeed(56)
    local malformedHandle = R.openPostAdmission(reg, malformed, ctx)
    local malformedView = malformedHandle and R.decide(reg, malformedHandle, ctx)
    T.ok("inconsistent eligible pixel count is unknown",
        malformedView ~= nil and not malformedView.workAreas[1].actuated
            and malformedView.cells[1].reason == "UNKNOWN_WEED",
        "count and pixel replacements must agree")
    release(malformedCapture)

    HookManager.resolveSpotNativeSprayRoute = function() return 5, 5, "NATIVE_RASTER" end
    local wrongCapture, wrong = beginWeed(57)
    local wrongHandle, wrongReason = R.openPostAdmission(reg, wrong, ctx)
    T.ok("non-herbicide route cannot select a weed-only policy",
        wrongHandle == nil and wrongReason == "PRODUCT_MISMATCH", tostring(wrongReason))
    release(wrongCapture)
    ctx.resolver, g_currentMission, HookManager.resolveSpotNativeSprayRoute =
        beforeResolver, priorMission, priorRoute
    wap.sprayType = priorSprayType
end
