-- One server-owned fine-grid application receipt per physical cycle.
-- The C/D/E activation barrier keeps this module without a gameplay caller.
do
SoilApplicationReceipt = {}

local R = SoilApplicationReceipt
local F = SoilFineGrid
-- Capture the trusted verifier when the shipped modules are composed. A
-- later class-table replacement must not authorize a no-work cycle.
local sealedNoWorkVerifier = type(SoilSpotCycleCapture) == "table"
    and SoilSpotCycleCapture.sealedNoWorkSet or nil
local consumeJournalReservation = type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.consumeReservation or nil
local requiresJournalReservation = type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.requiresReservation or nil
local PRIVATE = setmetatable({}, { __mode = "k" })
local CYCLES = setmetatable({}, { __mode = "k" })
local METERS = setmetatable({}, { __mode = "k" })
local DURABLE_PROOFS = setmetatable({}, { __mode = "k" })
DURABLE_PROOFS._openedLate = setmetatable({}, { __mode = "k" })
DURABLE_PROOFS._lateAdmissionSnapshot = type(SoilSpotCycleCapture) == "table"
    and SoilSpotCycleCapture.lateAdmissionSnapshot or nil
DURABLE_PROOFS._sealLateFallbackCommand = type(SoilSpotCycleCapture) == "table"
    and SoilSpotCycleCapture.sealLateFallbackCommand or nil
DURABLE_PROOFS._takeNoAdmissionReceipt =
    type(SoilSpotCycleCapture) == "table"
    and SoilSpotCycleCapture.takePhysicalReceipt or nil
DURABLE_PROOFS._writeNoAdmissionSettlement =
    type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.writeSettlement or nil
DURABLE_PROOFS._paintPlans = setmetatable({}, { __mode = "k" })
DURABLE_PROOFS._claimFallbackZero = type(SoilSpotCycleCapture) == "table"
    and SoilSpotCycleCapture.claimFallbackZeroEnd or nil
DURABLE_PROOFS._verifyFallbackZero = type(SoilSpotCycleCapture) == "table"
    and SoilSpotCycleCapture.verifyFallbackZeroEnd or nil
DURABLE_PROOFS._takeFallbackPaintReceipt =
    type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.takeFallbackPaintReceipt or nil
DURABLE_PROOFS._verifyFallbackPaintReady =
    type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.verifyFallbackPaintReady or nil
DURABLE_PROOFS._verifyHerbicideLedgerReady = type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.verifyFallbackHerbicideLedgerReady or nil
DURABLE_PROOFS._prepareFallbackPaintEffect = type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.prepareFallbackPaintEffect or nil
DURABLE_PROOFS._verifyFallbackCoverageScope = type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.verifyFallbackCoverageScope or nil
DURABLE_PROOFS._beginFallbackIntent =
    type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.beginFallbackIntent or nil
DURABLE_PROOFS._performFallbackDrain =
    type(SoilSpotIncidentJournal) == "table"
    and SoilSpotIncidentJournal.performFallbackDrain or nil
local NEXT_EVIDENCE = 0
local HANDLE_META = { __metatable = "SoilApplicationReceipt.handle" }

local LEVEL = {
    NOT_SERVER = "reject", CLIENT_AUTHORITY = "reject", CLIENT_FIELD = "reject",
    BAD_REQUEST = "reject", UNKNOWN_POLICY = "reject", UNKNOWN_LAYER = "reject",
    UNKNOWN_RECEIPT = "reject", ALREADY_SETTLED = "reject", NOT_DECIDED = "reject",
    CYCLE_MISMATCH = "reject", PRODUCT_MISMATCH = "reject", OVER_CREDIT = "reject",
    FARMLAND_DOMAIN_INVALID = "reject", FARMLAND_DOMAIN_UNAVAILABLE = "reject",
    FARMLAND_ID_EXCEEDS_CARRIER = "reject", BAD_REGISTRY = "reject",
    BAD_MEASURE = "reject", DUPLICATE_CYCLE = "reject", DOUBLE_DEBIT = "reject",
    NATIVE_INACTIVE = "reject", SWEEP_BOUNDS = "reject", NO_DEBIT_EVIDENCE = "reject",
    COMMAND_MISSING = "reject",
    UNKNOWN_MEMBERSHIP = "withhold", AMBIGUOUS_MEMBERSHIP = "withhold",
    OFF_FIELD = "withhold", UNKNOWN_GEOMETRY = "withhold", RESYNCING = "withhold",
    UNKNOWN_VALUE = "withhold", UNKNOWN_CROP = "withhold", AMBIGUOUS_CROP = "withhold",
    UNKNOWN_WEED = "withhold", HERBICIDE_BUDGET_UNAVAILABLE = "reject",
    HERBICIDE_SETTLEMENT_UNAVAILABLE = "reject",
    FARMLAND_ID_RANGE = "withhold", FARM_ACCESS = "withhold",
    STALE_TOKEN = "hold", STALE_GENERATION = "hold", PERMISSION_CHANGED = "hold",
    CELL_CHANGED = "hold", MIGRATION_HOLD = "hold", ROLLBACK_HOLD = "hold",
    WRITE_REFUSED = "hold", MEASUREMENT_MISMATCH = "hold",
    COMMAND_MISMATCH = "hold",
}
local BEHAVIOUR = {
    reject = "refused whole: no state is created or changed and no litre is recorded",
    withhold = "named in the receipt without a write or credit; an indivisible unit sharing it with needy ground closes with zero spend",
    hold = "held after the physical debit: the debit is recorded, nothing is written, the cause stays visible",
}
local LIMIT = { workAreas = 16, cellsPerSection = 256, cells = 1024,
    bboxCells = 4096, cycleLitres = 1000000000 }
local DOMAIN = {
    nitrogen = { min = 0, max = 100 }, phosphorus = { min = 0, max = 100 },
    potassium = { min = 0, max = 100 }, pH = { min = 5, max = 7.5 },
    pestPressure = { min = 0, max = 100 }, diseasePressure = { min = 0, max = 100 },
}

local function finite(n)
    return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function integer(n)
    return finite(n) and n % 1 == 0 and math.abs(n) < 1e15
end

local function nonempty(s)
    return type(s) == "string" and s ~= ""
end

local function namedSet(names)
    local out = {}
    for _, name in ipairs(names) do out[name] = true end
    return out
end

local REQUEST_KEYS = namedSet({ "cycleKey", "product", "policy", "effects", "workAreas" })
local CYCLE_KEYS = namedSet({ "vehicleKey", "cycleSeq" })
local PRODUCT_KEYS = namedSet({ "fillTypeIndex", "sourceKind", "sourceId" })
local POLICY_KEYS = namedSet({ "kind", "layer", "target", "crop", "targets", "cropTargets" })
local EFFECT_KEYS = namedSet({ "layer", "perUnit" })
local WORKAREA_KEYS = namedSet({ "id", "nativeIndex", "sectionIndex", "sweep" })
local SWEEP_KEYS = namedSet({ "start", "width", "height" })
local POINT_KEYS = namedSet({ "x", "z" })
local CLIENT_KEYS = namedSet({ "mask", "masks", "rate", "rates", "decision", "decisions",
    "apply", "applied", "application", "enabled", "active", "credit", "soilCredit",
    "writes", "litres", "on", "off", "allocationShare", "creditMask", "valve",
    "valves", "closed", "share", "shares" })
local FIELD_KEYS = namedSet({ "fieldId", "farmlandId", "field", "fieldIndex", "farmland" })
DURABLE_PROOFS._commandKeys = namedSet({ "unit", "revision", "vehicleKey", "cycleSeq", "fillTypeIndex",
    "sourceKind", "sourceId", "units" })
DURABLE_PROOFS._unitKeys = namedSet({ "id", "index", "rate", "revision", "sweep" })

local function copy(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] ~= nil then return seen[value] end
    local out = {}
    seen[value] = out
    for k, v in pairs(value) do out[copy(k, seen)] = copy(v, seen) end
    return out
end

local function same(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function dense(list, max)
    if type(list) ~= "table" or #list < 1 or #list > max then return false end
    local count = 0
    for k in pairs(list) do
        if not integer(k) or k < 1 or k > #list then return false end
        count = count + 1
    end
    return count == #list
end

local function keys(value, allowed, serverCommand)
    if type(value) ~= "table" then return nil, "BAD_REQUEST" end
    for key in pairs(value) do
        if type(key) ~= "string" then return nil, "BAD_REQUEST" end
        if not serverCommand and CLIENT_KEYS[key] then return nil, "CLIENT_AUTHORITY" end
        if FIELD_KEYS[key] then return nil, "CLIENT_FIELD" end
        if not allowed[key] then return nil, "BAD_REQUEST" end
    end
    return true
end

local function registry(reg)
    return type(reg) == "table" and type(reg.stores) == "table"
        and type(reg.sc) == "table" and type(reg.geom) == "table"
        and type(reg.layers) == "table" and type(reg.agg) == "table"
end

local function nativeTankSource(vehicle, product)
    if product.sourceKind ~= "tank" and product.sourceKind ~= "connected" then
        return nil
    end
    local spec = vehicle.spec_sprayer
    local wap = spec and spec.workAreaParameters
    local source = wap and wap.sprayVehicle
    local index = wap and wap.sprayVehicleFillUnitIndex
    if type(source) ~= "table" or source.id == nil
        or not integer(index) or index < 1
        or wap.sprayFillType ~= product.fillTypeIndex
        or tostring(source.id) ~= product.sourceId
        or (source == vehicle) ~= (product.sourceKind == "tank") then
        return nil
    end
    if type(source.getFillUnitFillType) ~= "function" then return nil end
    local ok, actualType = pcall(source.getFillUnitFillType, source, index)
    if not ok or actualType ~= product.fillTypeIndex then return nil end
    return source, index
end

local function sameEndedTankSource(vehicle, product, expected, index, meter)
    local wap = vehicle.spec_sprayer and vehicle.spec_sprayer.workAreaParameters
    if type(wap) ~= "table" or wap.sprayVehicle ~= expected
        or wap.sprayVehicleFillUnitIndex ~= index
        or wap.sprayFillType ~= product.fillTypeIndex
        or type(meter) ~= "table" or meter.source ~= expected
        or meter.index ~= index or meter.fillType ~= product.fillTypeIndex
        or type(expected.getFillUnitFillLevel) ~= "function"
        or type(expected.getFillUnitFillType) ~= "function" then return false end
    local okLevel, level = pcall(expected.getFillUnitFillLevel, expected, index)
    local okType, fillType = pcall(expected.getFillUnitFillType, expected, index)
    if not okLevel or not okType or not finite(level)
        or math.abs(level - meter.after) > 1e-9 then return false end
    if fillType == product.fillTypeIndex then return true end
    if level ~= 0 or type(FillType) ~= "table"
        or fillType ~= FillType.UNKNOWN
        or type(expected.getFillUnitLastValidFillType) ~= "function" then
        return false
    end
    local okLast, last = pcall(expected.getFillUnitLastValidFillType,
        expected, index)
    return okLast and last == product.fillTypeIndex
end

local function domain(reg, resolver)
    if type(resolver) ~= "table" or type(resolver.farmlandDomain) ~= "function" then
        return nil, "FARMLAND_DOMAIN_UNAVAILABLE"
    end
    local ok, result = pcall(resolver.farmlandDomain)
    if not ok or result == nil then return nil, "FARMLAND_DOMAIN_UNAVAILABLE" end
    if type(result) ~= "table" or type(result.ids) ~= "table" then
        return nil, "FARMLAND_DOMAIN_INVALID"
    end
    for key in pairs(result) do
        if key ~= "ids" then return nil, "FARMLAND_DOMAIN_INVALID" end
    end
    local ids, count, maxId = {}, 0, 0
    for id, present in pairs(result.ids) do
        if not integer(id) or id < 1 or present ~= true then
            return nil, "FARMLAND_DOMAIN_INVALID"
        end
        ids[id] = true
        count = count + 1
        if id > maxId then maxId = id end
    end
    if count == 0 then return nil, "FARMLAND_DOMAIN_INVALID" end
    if maxId > reg.sc.maxId then return nil, "FARMLAND_ID_EXCEEDS_CARRIER" end
    return { ids = ids, maxId = maxId, count = count }
end

-- Clip the actual processing-time WorkArea parallelogram against each 2 m cell.
-- A bounding-box cap is checked before enumeration to keep a corrupt sweep bounded.
local function polygonArea(poly)
    local twice = 0
    for i = 1, #poly do
        local a, b = poly[i], poly[i % #poly + 1]
        twice = twice + a.x * b.z - b.x * a.z
    end
    return math.abs(twice) / 2
end

local function clip(poly, axis, bound, greater)
    local out = {}
    for i = 1, #poly do
        local a, b = poly[i], poly[i % #poly + 1]
        local da, db = a[axis] - bound, b[axis] - bound
        if not greater then da, db = -da, -db end
        local insideA, insideB = da >= 0, db >= 0
        if insideA then out[#out + 1] = a end
        if insideA ~= insideB then
            local t = da / (da - db)
            out[#out + 1] = { x = a.x + (b.x - a.x) * t,
                z = a.z + (b.z - a.z) * t }
        end
    end
    return out
end

local function sweptCells(geom, sweep)
    local s, w, h = sweep.start, sweep.width, sweep.height
    local poly = { s, w, { x = w.x + h.x - s.x, z = w.z + h.z - s.z }, h }
    local area = polygonArea(poly)
    if not finite(area) or area < 1e-6 then return nil, "BAD_REQUEST" end
    local size = geom.cellSize
    local cx, cz = F.cellCentre(geom, 0, 0)
    local ox, oz = cx - size / 2, cz - size / 2
    local minx, maxx, minz, maxz = math.huge, -math.huge, math.huge, -math.huge
    for _, p in ipairs(poly) do
        minx, maxx = math.min(minx, p.x), math.max(maxx, p.x)
        minz, maxz = math.min(minz, p.z), math.max(maxz, p.z)
    end
    local x0, x1 = math.floor((minx - ox) / size), math.floor((maxx - ox) / size)
    local z0, z1 = math.floor((minz - oz) / size), math.floor((maxz - oz) / size)
    local box = (x1 - x0 + 1) * (z1 - z0 + 1)
    if not finite(box) or box > LIMIT.bboxCells then return nil, "SWEEP_BOUNDS" end
    local cells = {}
    for gx = x0, x1 do
        for gz = z0, z1 do
            local left, top = ox + gx * size, oz + gz * size
            local cut = clip(clip(clip(clip(poly, "x", left, true),
                "x", left + size, false), "z", top, true), "z", top + size, false)
            local overlap = #cut >= 3 and polygonArea(cut) or 0
            if overlap > 1e-9 then
                cells[#cells + 1] = { gx = gx, gz = gz, area = overlap }
                if #cells > LIMIT.cellsPerSection then return nil, "SWEEP_BOUNDS" end
            end
        end
    end
    return { cells = cells, area = area }
end

local function nativeSweep(workArea)
    if type(workArea) ~= "table" or type(getWorldTranslation) ~= "function" then
        return nil
    end
    local sweep = {}
    for _, part in ipairs({ "start", "width", "height" }) do
        local node = workArea[part]
        if node == nil then return nil end
        local ok, x, _, z = pcall(getWorldTranslation, node)
        if not ok or not finite(x) or not finite(z) then return nil end
        sweep[part] = { x = x, z = z }
    end
    return sweep
end

local function validatedRequest(reg, req, admissions, vehicle, capture)
    local ok, reason = keys(req, REQUEST_KEYS)
    if not ok then return nil, reason end
    ok, reason = keys(req.cycleKey, CYCLE_KEYS)
    if not ok then return nil, reason end
    local ck = req.cycleKey
    if not nonempty(ck.vehicleKey) or not integer(ck.cycleSeq) or ck.cycleSeq < 0 then
        return nil, "BAD_REQUEST"
    end
    local key = ck.vehicleKey .. "\0" .. ck.cycleSeq
    local admission = type(admissions) == "table" and admissions[key] or nil
    if type(admission) ~= "table" or admission.phase ~= "prepared"
        or admission.vehicleKey ~= ck.vehicleKey or admission.cycleSeq ~= ck.cycleSeq
        or admission.vehicle ~= vehicle or type(admission.prepared) ~= "table"
        or type(vehicle.spec_workArea) ~= "table"
        or type(vehicle.spec_workArea.workAreas) ~= "table" then
        return nil, "BAD_REQUEST"
    end

    ok, reason = keys(req.product, PRODUCT_KEYS)
    if not ok then return nil, reason end
    local product = req.product
    if not integer(product.fillTypeIndex) or product.fillTypeIndex < 1
        or not nonempty(product.sourceKind) or not nonempty(product.sourceId) then
        return nil, "BAD_REQUEST"
    end
    ok, reason = keys(req.policy, POLICY_KEYS)
    if not ok then return nil, reason end
    local policy = req.policy
    if type(policy.kind) ~= "string" then return nil, "BAD_REQUEST" end
    if policy.kind ~= "belowTarget" and policy.kind ~= "aboveTarget"
        and policy.kind ~= "belowAnyTarget"
        and policy.kind ~= "uniform" and policy.kind ~= "herbicideNeed" then return nil, "UNKNOWN_POLICY" end
    if policy.cropTargets ~= nil and (policy.kind ~= "belowAnyTarget"
        or policy.cropTargets ~= true or policy.crop ~= nil) then
        return nil, "BAD_REQUEST"
    end
    if policy.kind == "belowAnyTarget" then
        if policy.layer ~= nil or policy.target ~= nil
            or not dense(policy.targets, 8) then return nil, "BAD_REQUEST" end
        local targets, targetKeys = {}, namedSet({ "layer", "target" })
        for _, target in ipairs(policy.targets) do
            if not keys(target, targetKeys) or type(target.layer) ~= "string"
                or targets[target.layer] or not finite(target.target) then
                return nil, "BAD_REQUEST"
            end
            targets[target.layer] = true
        end
    elseif policy.targets ~= nil then return nil, "BAD_REQUEST"
    elseif policy.kind == "herbicideNeed" then
        if policy.layer ~= nil or policy.target ~= nil or policy.crop ~= nil
            or type(req.effects) ~= "table" or next(req.effects) ~= nil then return nil, "BAD_REQUEST" end
    elseif policy.kind == "uniform" then
        if policy.layer ~= nil or policy.target ~= nil then return nil, "BAD_REQUEST" end
    else
        if type(policy.layer) ~= "string" then return nil, "BAD_REQUEST" end
        if reg.stores[policy.layer] == nil then return nil, "UNKNOWN_LAYER" end
        if not finite(policy.target) then return nil, "BAD_REQUEST" end
    end
    if policy.crop ~= nil and (not integer(policy.crop) or policy.crop < 1) then
        return nil, "BAD_REQUEST"
    end
    if policy.kind ~= "herbicideNeed" and not dense(req.effects, 8) then return nil, "BAD_REQUEST" end
    local layers, seenLayer = {}, {}
    if policy.kind == "herbicideNeed" then
        -- The same registry owns cell membership, regardless of which product lands.
        local layer = reg.layers[1]
        if type(layer) ~= "string" or reg.stores[layer] == nil then return nil, "BAD_REGISTRY" end
        layers[1] = layer
    end
    for _, effect in ipairs(req.effects) do
        ok, reason = keys(effect, EFFECT_KEYS)
        if not ok then return nil, reason end
        if type(effect.layer) ~= "string" then return nil, "BAD_REQUEST" end
        if reg.stores[effect.layer] == nil or DOMAIN[effect.layer] == nil then
            return nil, "UNKNOWN_LAYER"
        end
        if not finite(effect.perUnit) or seenLayer[effect.layer] then
            return nil, "BAD_REQUEST"
        end
        seenLayer[effect.layer] = true
        layers[#layers + 1] = effect.layer
    end
    if policy.layer ~= nil and not seenLayer[policy.layer] then
        layers[#layers + 1] = policy.layer
    end
    for _, target in ipairs(policy.targets or {}) do
        if not seenLayer[target.layer] then return nil, "BAD_REQUEST" end
    end
    if not dense(req.workAreas, LIMIT.workAreas) then return nil, "BAD_REQUEST" end
    local areas, seenArea, active, totalCells = {}, {}, false, 0
    local supportedAreaType
    for _, area in ipairs(req.workAreas) do
        ok, reason = keys(area, WORKAREA_KEYS)
        if not ok then return nil, reason end
        local idx = area.nativeIndex
        if not integer(idx) or idx < 1 or area.id ~= ck.vehicleKey .. ":" .. idx
            or seenArea[area.id] then return nil, "BAD_REQUEST" end
        seenArea[area.id] = true
        if area.sectionIndex ~= nil and (not integer(area.sectionIndex)
            or area.sectionIndex < 1) then return nil, "BAD_REQUEST" end
        ok, reason = keys(area.sweep, SWEEP_KEYS)
        if not ok then return nil, reason end
        local sweep = {}
        for _, part in ipairs({ "start", "width", "height" }) do
            ok, reason = keys(area.sweep[part], POINT_KEYS)
            if not ok then return nil, reason end
            local point = area.sweep[part]
            if not finite(point.x) or not finite(point.z) then return nil, "BAD_REQUEST" end
            sweep[part] = { x = point.x, z = point.z }
        end
        local prepared = admission.prepared[area.id]
        local workArea = vehicle.spec_workArea.workAreas[idx]
        if type(workArea) ~= "table" or type(WorkAreaType) ~= "table"
            or workArea.type ~= WorkAreaType.SPRAYER then
            return nil, "BAD_REQUEST"
        end
        if supportedAreaType == nil then
            supportedAreaType = workArea.type
        elseif workArea.type ~= supportedAreaType then
            -- One access query cannot authorize two different native tool types.
            return nil, "BAD_REQUEST"
        end
        if prepared ~= nil then
            if type(prepared) ~= "table" or prepared.workArea ~= workArea
                or type(workArea) ~= "table" or workArea.index ~= idx
                or workArea.functionName ~= "processSprayerArea"
                or not same(sweep, nativeSweep(workArea)) then
                return nil, "BAD_REQUEST"
            end
            active = true
        end
        local swept
        swept, reason = sweptCells(reg.geom, sweep)
        if swept == nil then return nil, reason end
        totalCells = totalCells + #swept.cells
        if totalCells > LIMIT.cells then return nil, "SWEEP_BOUNDS" end
        areas[#areas + 1] = { id = area.id, nativeIndex = idx,
            sectionIndex = area.sectionIndex, actuated = prepared ~= nil,
            sweep = sweep, swept = swept, workArea = workArea }
    end
    if not active then
        if type(SoilSpotCycleCapture) ~= "table"
            or type(sealedNoWorkVerifier) ~= "function"
            or SoilSpotCycleCapture.sealedNoWorkSet ~= sealedNoWorkVerifier
            or type(capture) ~= "table"
            or getmetatable(capture) ~= SoilSpotCycleCapture
            or capture.sealedNoWorkSet ~= sealedNoWorkVerifier then
            return nil, "BAD_REQUEST"
        end
        local verified, sealed = pcall(sealedNoWorkVerifier, capture, vehicle, areas)
        if not verified or sealed ~= true then return nil, "BAD_REQUEST" end
    end
    -- The caller may not omit a prepared WorkArea and reassign its later debit.
    for id in pairs(admission.prepared) do
        if seenArea[id] ~= true then return nil, "BAD_REQUEST" end
    end
    table.sort(areas, function(a, b) return a.id < b.id end)
    return { key = key, cycleKey = copy(ck), product = copy(product),
        policy = copy(policy), effects = copy(req.effects), layers = layers,
        workAreas = areas }
end

function R.refusal(code)
    local level = LEVEL[code]
    if level == nil then return nil end
    local result = { code = code, level = level, behaviour = BEHAVIOUR[level] }
    if code == "COMMAND_MISMATCH" then
        -- The same mismatch refuses before physical work and holds a measured
        -- loss afterward. The level describes settlement's irreversible case.
        result.preworkLevel = "reject"
    end
    return result
end

function R.refusalCodes()
    local codes = {}
    for code in pairs(LEVEL) do codes[#codes + 1] = code end
    table.sort(codes)
    return codes
end

function R.barrier()
    return { id = "2M-P2CDE-ACTIVATION", gameplayAuthority = false }
end

R.store = { applyBatch = F.applyBatch }

function DURABLE_PROOFS._herbicideRoute(vehicle, product)
    local hooks = HookManager
    local resolve = type(hooks) == "table" and hooks.resolveSpotNativeSprayRoute
    local spec = vehicle.spec_sprayer
    local wap = type(spec) == "table" and spec.workAreaParameters
    if type(resolve) ~= "function" or type(wap) ~= "table" then return false end
    local fill = product.fillTypeIndex
    local ok, real, native, route = pcall(resolve, fill)
    return ok and route == "NATIVE_HERBICIDE" and integer(real) and real > 0 and real == native
        and HookManager == hooks and hooks.resolveSpotNativeSprayRoute == resolve
        and vehicle.spec_sprayer == spec and spec.workAreaParameters == wap
        and wap.sprayType == real and wap.sprayFillType == fill
end

local function openReceipt(reg, request, ctx, late)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local vehicle = ctx.vehicle
    if g_server == nil or type(vehicle) ~= "table" or vehicle.isServer ~= true
        or type(vehicle.getActiveFarm) ~= "function"
        or type(vehicle.getIsAccessibleAtWorldPosition) ~= "function" then
        return nil, "NOT_SERVER"
    end
    local farmOk, farmId = pcall(vehicle.getActiveFarm, vehicle)
    if not farmOk or not integer(farmId) or farmId < 1 then
        return nil, "BAD_REQUEST"
    end
    if not registry(reg) then return nil, "BAD_REGISTRY" end
    local fieldDomain, reason = domain(reg, ctx.resolver)
    if fieldDomain == nil then return nil, reason end
    local clean
    clean, reason = validatedRequest(reg, request, ctx.admissions, vehicle,
        ctx.capture)
    if clean == nil then return nil, reason end
    if clean.policy.kind == "herbicideNeed" and (not late
        or not DURABLE_PROOFS._herbicideRoute(vehicle, clean.product)) then
        return nil, "PRODUCT_MISMATCH"
    end
    local used = not late and CYCLES[reg] or nil
    if used ~= nil and used[clean.key] then return nil, "DUPLICATE_CYCLE" end
    local capture = ctx.capture
    local active = type(capture) == "table" and type(capture.active) == "table"
        and capture.active[vehicle] or nil
    if type(SoilSpotCycleCapture) ~= "table"
        or getmetatable(capture) ~= SoilSpotCycleCapture
        or type(active) ~= "table"
        or active.sequence ~= clean.cycleKey.cycleSeq
        or active.poisoned ~= nil then return nil, "BAD_REQUEST" end
    local source, sourceIndex = nativeTankSource(vehicle, clean.product)
    if source == nil then return nil, "BAD_REQUEST" end
    if not late then
        if used == nil then used = {}; CYCLES[reg] = used end
        used[clean.key] = true
    end
    local public = { cycleKey = copy(clean.cycleKey), product = copy(clean.product),
        policy = copy(clean.policy), effects = copy(clean.effects), state = "open",
        workAreas = {}, cells = {}, writes = 0,
        geometry = { cellSize = reg.geom.cellSize,
            fingerprint = reg.geom.fingerprint, dim = reg.geom.dim } }
    local handle = setmetatable({}, HANDLE_META)
    PRIVATE[handle] = { registry = reg, request = clean, public = public,
        domain = fieldDomain, stores = {}, key = clean.key,
        vehicle = vehicle, farmId = farmId,
        capture = capture, captureSequence = active.sequence,
        source = source, sourceIndex = sourceIndex }
    return handle
end

function R.open(reg, request, ctx)
    return openReceipt(reg, request, ctx, false)
end

-- The exclusive post-admission fallback derives its complete WorkArea set
-- from the same server capture that suppressed every actual processor. A
-- caller's ctx.admissions never becomes late authority. The command is still
-- a separate later one-use bind, before the native Sprayer end predecessor.
function R.openPostAdmission(reg, request, ctx)
    if type(ctx) ~= "table" or ctx.isServer ~= true
        or g_server == nil or g_currentMission == nil
        or type(request) ~= "table" or type(request.cycleKey) ~= "table"
        or type(request.workAreas) ~= "table"
        or type(ctx.vehicle) ~= "table" or ctx.vehicle.isServer ~= true
        or type(ctx.capture) ~= "table"
        or getmetatable(ctx.capture) ~= SoilSpotCycleCapture
        or type(DURABLE_PROOFS._lateAdmissionSnapshot) ~= "function"
        or SoilSpotCycleCapture.lateAdmissionSnapshot
            ~= DURABLE_PROOFS._lateAdmissionSnapshot
        or type(DURABLE_PROOFS._sealLateFallbackCommand) ~= "function"
        or SoilSpotCycleCapture.sealLateFallbackCommand
            ~= DURABLE_PROOFS._sealLateFallbackCommand then
        return nil, "LATE_ADMISSION_UNAVAILABLE"
    end
    local key = request.cycleKey.vehicleKey
    local sequence = request.cycleKey.cycleSeq
    if not registry(reg) then return nil, "BAD_REGISTRY" end
    if not nonempty(key) or not integer(sequence) or sequence < 1
        or not dense(request.workAreas, LIMIT.workAreas) then
        return nil, "LATE_ADMISSION_MISMATCH"
    end
    local mission, server, capture, vehicle = g_currentMission, g_server, ctx.capture, ctx.vehicle
    local resolver = ctx.resolver
    local approve
    if type(resolver) == "table" then approve = rawget(resolver, "verifiedStockMineralPilot") end
    if approve ~= nil and type(approve) ~= "function" then return nil, "MINERAL_RASTER_AUTHORITY_CHANGED" end
    local active = type(capture.active) == "table" and capture.active[vehicle] or nil
    if type(active) ~= "table" or active.sequence ~= sequence then return nil, "LATE_ADMISSION_CHANGED" end
    if DURABLE_PROOFS._openedLate[active] then return nil, "DUPLICATE_CYCLE" end
    -- Reserve before the first native transform read. A failed snapshot
    -- consumes this cycle's attempt, and a new capture may start normally.
    DURABLE_PROOFS._openedLate[active] = true
    local function currentCycle()
        local live = ctx.resolver
        local liveApprove
        if type(live) == "table" then liveApprove = rawget(live, "verifiedStockMineralPilot") end
        return liveApprove == approve and (approve == nil or live == resolver)
            and ctx.capture == capture and ctx.vehicle == vehicle and g_server == server
            and g_currentMission == mission and type(capture.active) == "table"
            and capture.active[vehicle] == active and active.sequence == sequence
    end
    local read, snapshot, why = pcall(DURABLE_PROOFS._lateAdmissionSnapshot, capture, vehicle)
    if not read then return nil, "LATE_ADMISSION_UNAVAILABLE" end
    if snapshot == nil then return nil, why end
    if not currentCycle() then return nil, "LATE_ADMISSION_CHANGED" end
    if sequence ~= snapshot.sequence or #request.workAreas ~= #snapshot.areas then
        return nil, "LATE_ADMISSION_MISMATCH"
    end
    local byIndex = {}
    for _, area in ipairs(request.workAreas) do
        if type(area) ~= "table" or not integer(area.nativeIndex)
            or byIndex[area.nativeIndex] ~= nil then
            return nil, "LATE_ADMISSION_MISMATCH"
        end
        byIndex[area.nativeIndex] = area
    end
    local prepared = {}
    for _, observed in ipairs(snapshot.areas) do
        local area = byIndex[observed.index]
        if area == nil or area.id ~= key .. ":" .. observed.index
            or not same(area.sweep, observed.sweep) then
            return nil, "LATE_ADMISSION_MISMATCH"
        end
        if observed.admitted then
            prepared[area.id] = { workArea = observed.workArea }
        end
    end
    local admission = { vehicleKey = key, cycleSeq = sequence,
        phase = "prepared", vehicle = ctx.vehicle, prepared = prepared }
    local admissions = { [key .. "\0" .. sequence] = admission }
    local serverCtx = {}
    for field, value in pairs(ctx) do serverCtx[field] = value end
    serverCtx.admissions = admissions
    local handle, reason = openReceipt(reg, request, serverCtx, true)
    if handle == nil then return nil, reason end
    if PRIVATE[handle] == nil or PRIVATE[handle].capture ~= ctx.capture
        or PRIVATE[handle].vehicle ~= ctx.vehicle then
        return nil, "LATE_ADMISSION_UNAVAILABLE"
    end
    local checked, current = pcall(DURABLE_PROOFS._lateAdmissionSnapshot, capture, vehicle)
    local unchanged = checked and currentCycle()
        and current ~= nil and current.sequence == snapshot.sequence
        and #current.areas == #snapshot.areas
        and current.admittedCount == snapshot.admittedCount
    if unchanged then
        for index, observed in ipairs(snapshot.areas) do
            local now = current.areas[index]
            if now == nil or now.index ~= observed.index
                or now.workArea ~= observed.workArea
                or now.admitted ~= observed.admitted
                or not same(now.sweep, observed.sweep) then
                unchanged = false
                break
            end
        end
    end
    if not unchanged then
        PRIVATE[handle].public.state = "held"
        PRIVATE[handle].public.held = "LATE_ADMISSION_CHANGED"
        return nil, "LATE_ADMISSION_CHANGED"
    end
    PRIVATE[handle].postAdmission = true
    PRIVATE[handle].admissions = admissions
    if approve ~= nil then
        PRIVATE[handle].mineralRasterPilot = { resolver = resolver, approve = approve }
    end
    return handle
end

function R.view(reg, handle)
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    return copy(state.public)
end

function R.operatingFarm(reg, handle)
    local state = PRIVATE[handle]
    if state ~= nil and state.registry == reg then return state.farmId end
end

local function normalized(answer, crop)
    if type(answer) ~= "table" then return { kind = "unknown" } end
    if crop then
        return { kind = answer.kind, fruitIndex = answer.fruitIndex,
            growth = answer.growth }
    end
    return { kind = answer.kind, farmlandId = answer.farmlandId }
end

local function valueAt(reg, layer, gx, gz)
    local store = reg.stores[layer]
    local value = F.get(store, gx, gz)
    local measured = F.isMeasured(store, gx, gz) == true
    if not measured then return { v = nil, m = false, derived = value ~= nil } end
    return { v = value, m = true }
end

function DURABLE_PROOFS._fullCellAccess(resolver, gx, gz, fieldId)
    if type(resolver) ~= "table" or type(resolver.cellAccess) ~= "function" then
        return false
    end
    local ok, allowed = pcall(resolver.cellAccess, gx, gz, fieldId)
    return ok and allowed == true
end

function DURABLE_PROOFS._readCropTargets(resolver, policy, gx, gz)
    if type(resolver) ~= "table" or type(resolver.targetsAt) ~= "function" then return false end
    local ok, crop, growth, targets = pcall(resolver.targetsAt, gx, gz)
    if not ok or not integer(crop) or crop < 1
        or not integer(growth) or growth < 1 or type(targets) ~= "table" then
        return false
    end
    local values = {}
    for _, configured in ipairs(policy.targets) do
        local value = targets[configured.layer]
        if not finite(value) or value <= 0 then return false end
        values[configured.layer] = value
    end
    return { crop = crop, growth = growth, values = values }
end

function DURABLE_PROOFS._readWeedCell(resolver, gx, gz, fieldId)
    local observe = type(resolver) == "table" and resolver.herbicideAt
    if type(observe) ~= "function" then return false end
    local ok, sample = pcall(observe, gx, gz, fieldId)
    if not ok or resolver.herbicideAt ~= observe or type(sample) ~= "table" or sample.kind ~= "native-weed"
        or not integer(sample.width) or sample.width < 1 or sample.width > 8
        or not integer(sample.height) or sample.height < 1 or sample.height > 8
        or not integer(sample.calibrationRevision) or sample.calibrationRevision < 1
        or not integer(sample.eligiblePixels) then return false end
    local count = sample.width * sample.height
    if not dense(sample.states, count) or #sample.states ~= count
        or not dense(sample.targets, count) or #sample.targets ~= count then return false end
    local states, targets, changed = {}, {}, 0
    for i = 1, count do
        local old, new = sample.states[i], sample.targets[i]
        if not integer(old) or old < 0 or old > 255 or not integer(new) or new < 0 or new > 255 then return false end
        states[i], targets[i] = old, new
        if old ~= new then changed = changed + 1 end
    end
    if changed ~= sample.eligiblePixels then return false end
    return { kind = sample.kind, width = sample.width, height = sample.height,
        calibrationRevision = sample.calibrationRevision, eligiblePixels = changed,
        states = states, targets = targets }
end

local function cellDecision(state, reg, resolver, cell)
    local gx, gz = cell.gx, cell.gz
    local out = { gx = gx, gz = gz, area = cell.area,
        onMap = F.onGrid(reg.geom, gx, gz), state = "withhold" }
    local snap = {}
    if not out.onMap then out.reason = "OFF_FIELD"; return out, snap end
    out.cx, out.cz = F.cellCentre(reg.geom, gx, gz)
    local first = state.request.layers[1]
    local fieldId = F.membershipOf(reg.stores[first], gx, gz)
    snap.owner = fieldId
    local source
    if fieldId ~= nil then
        source = "stored"
    else
        local answer = resolver and resolver.resolve and resolver.resolve(gx, gz)
        snap.ans = normalized(answer, false)
        local kind = snap.ans.kind
        if kind == "field" then fieldId, source = snap.ans.farmlandId, "resolver"
        elseif kind == "none" then out.reason = "OFF_FIELD"
        elseif kind == "ambiguous" then out.reason = "AMBIGUOUS_MEMBERSHIP"
        elseif kind == "nogeometry" then out.reason = "UNKNOWN_GEOMETRY"
        elseif kind == "resyncing" then out.reason = "RESYNCING"
        else out.reason = "UNKNOWN_MEMBERSHIP" end
    end
    if fieldId == nil then return out, snap end
    if not integer(fieldId) or state.domain.ids[fieldId] ~= true then
        out.reason = "FARMLAND_ID_RANGE"
        return out, snap
    end
    out.membership = { fieldId = fieldId, source = source }
    local areaType = state.request.workAreas[1].workArea.type
    local accessOk, accessible = pcall(state.vehicle.getIsAccessibleAtWorldPosition,
        state.vehicle, state.farmId, out.cx, out.cz, areaType)
    snap.access = accessOk and accessible == true
    if not snap.access then out.reason = "FARM_ACCESS"; return out, snap end
    if resolver ~= nil and resolver.cellAccess ~= nil then
        snap.fullCellAccess = DURABLE_PROOFS._fullCellAccess(resolver, gx, gz, fieldId)
        snap.fieldId = fieldId
        if not snap.fullCellAccess then out.reason = "FARM_ACCESS"; return out, snap end
    end
    if resolver ~= nil and type(resolver.observeCoverage) == "function" then
        snap.coverageCurrent = resolver.observeCoverage(fieldId)
        if snap.coverageCurrent ~= true then out.reason = "UNKNOWN_COVERAGE"; return out, snap end
    end
    local policy = state.request.policy
    if policy.kind == "herbicideNeed" then
        snap.weed = DURABLE_PROOFS._readWeedCell(resolver, gx, gz, fieldId)
        if not snap.weed then out.reason = "UNKNOWN_WEED"; return out, snap end
        out.weedPixels = snap.weed.eligiblePixels
    end
    if policy.cropTargets then
        snap.cropTargets = DURABLE_PROOFS._readCropTargets(resolver, policy, gx, gz)
        if not snap.cropTargets then out.reason = "UNKNOWN_CROP"; return out, snap end
    end
    if policy.crop ~= nil then
        local answer = resolver and resolver.cropAt and resolver.cropAt(gx, gz)
        snap.crop = normalized(answer, true)
        if snap.crop.kind == "crop" then
            if snap.crop.fruitIndex ~= policy.crop then
                out.state, out.reason = "skip", "crop-mismatch"
                return out, snap
            end
        elseif snap.crop.kind == "ambiguous" then
            out.reason = "AMBIGUOUS_CROP"; return out, snap
        else out.reason = "UNKNOWN_CROP"; return out, snap end
    end
    local policyValue
    if policy.layer ~= nil then
        snap.pv = valueAt(reg, policy.layer, gx, gz)
        policyValue = snap.pv.v
        if policyValue == nil then out.reason = "UNKNOWN_VALUE"; return out, snap end
        out.policyValue = policyValue
    end
    local before = {}
    snap.eff = {}
    for _, effect in ipairs(state.request.effects) do
        local v = valueAt(reg, effect.layer, gx, gz)
        snap.eff[effect.layer] = v
        if v.v == nil then out.reason = "UNKNOWN_VALUE"; return out, snap end
        before[effect.layer] = v.v
    end
    local needs = policy.kind == "uniform"
        or (snap.weed ~= nil and snap.weed.eligiblePixels > 0)
        or (policy.kind == "belowTarget" and policyValue < policy.target)
        or (policy.kind == "aboveTarget" and policyValue > policy.target)
    if policy.kind == "belowAnyTarget" then
        if policy.cropTargets then out.cropTargets = copy(snap.cropTargets.values) end
        for _, target in ipairs(policy.targets) do
            local goal = policy.cropTargets and snap.cropTargets.values[target.layer]
                or target.target
            if before[target.layer] < goal then needs = true; break end
        end
    end
    if resolver ~= nil and type(resolver.overlapAt) == "function" then
        local covered = resolver.overlapAt(gx, gz, fieldId)
        if type(covered) ~= "boolean" then out.reason = "UNKNOWN_COVERAGE"; return out, snap end
        snap.overlap = covered
    end
    if snap.overlap then
        out.state, out.reason, out.before = "skip", "previously-treated", before
    else
        out.state, out.before = needs and "treat" or "skip", before
        if not needs then out.reason = "at-target" end
    end
    return out, snap
end

local function currentSnapshot(state, resolver, cell, saved)
    local reg, gx, gz = state.registry, cell.gx, cell.gz
    local now = {}
    if not F.onGrid(reg.geom, gx, gz) then return now end
    now.owner = F.membershipOf(reg.stores[state.request.layers[1]], gx, gz)
    if saved.ans ~= nil then
        now.ans = normalized(resolver and resolver.resolve and resolver.resolve(gx, gz), false)
    end
    if saved.crop ~= nil then
        now.crop = normalized(resolver and resolver.cropAt and resolver.cropAt(gx, gz), true)
    end
    if saved.cropTargets ~= nil then
        now.cropTargets = DURABLE_PROOFS._readCropTargets(
            resolver, state.request.policy, gx, gz)
    end
    if saved.weed ~= nil then
        now.weed = DURABLE_PROOFS._readWeedCell(resolver, gx, gz, cell.membership.fieldId)
    end
    if saved.pv ~= nil then
        now.pv = valueAt(reg, state.request.policy.layer, gx, gz)
    end
    if saved.overlap ~= nil and type(resolver) == "table" and type(resolver.overlapAt) == "function" then
        now.overlap = resolver.overlapAt(gx, gz, cell.membership.fieldId)
    end
    if saved.coverageCurrent ~= nil and type(resolver) == "table"
        and type(resolver.observeCoverage) == "function" then
        now.coverageCurrent = resolver.observeCoverage(cell.membership.fieldId)
    end
    if saved.eff ~= nil then
        now.eff = {}
        for _, effect in ipairs(state.request.effects) do
            now.eff[effect.layer] = valueAt(reg, effect.layer, gx, gz)
        end
    end
    if saved.access ~= nil then
        local areaType = state.request.workAreas[1].workArea.type
        local ok, allowed = pcall(state.vehicle.getIsAccessibleAtWorldPosition,
            state.vehicle, state.farmId, cell.cx, cell.cz, areaType)
        now.access = ok and allowed == true
    end
    if saved.fullCellAccess ~= nil then
        now.fieldId = saved.fieldId
        now.fullCellAccess = DURABLE_PROOFS._fullCellAccess(
            resolver, cell.gx, cell.gz, saved.fieldId)
    end
    return now
end

function DURABLE_PROOFS._matchesCellSnapshot(state, resolver, cell, saved, postDebit)
    local expected = saved
    if postDebit == true and cell.landed and state.herbicide ~= nil and type(saved.weed) == "table" then
        local key = cell.gx .. ":" .. cell.gz
        local unit, pixels
        local completed = state.herbicideVerifiedCells and state.herbicideVerifiedCells[key]
        if completed ~= nil then
            unit, pixels = completed.unitIndex, completed.weedPixels
        elseif state.fallbackPaintProcessing then
            local read = state.fallbackVerifiedHerbicideCell
            if type(read) ~= "function" or type(SoilSpotNativePainter) ~= "table"
                or SoilSpotNativePainter.verifiedHerbicideCell ~= read then return false end
            unit, pixels = read(state.fallbackPaintPlan, state.vehicle, cell.gx, cell.gz)
        end
        if unit ~= nil then
            if unit ~= state.landingUnits[key] or pixels ~= saved.weed.eligiblePixels then return false end
            expected = copy(saved)
            expected.weed.states = expected.weed.targets
            expected.weed.eligiblePixels = 0
        end
    end
    return same(expected, currentSnapshot(state, resolver, cell, saved))
end

local function fullySweptCell(geom, sweep, cell)
    local x, z = F.cellCentre(geom, cell.gx, cell.gz)
    local shape = SoilSpotGeometry.classify(sweep, x - 1, z - 1)
    return shape ~= nil and shape.full == true
end

local function sameMineralPilot(state, resolver)
    local current
    if type(resolver) == "table" then current = rawget(resolver, "verifiedStockMineralPilot") end
    local pilot = state.mineralRasterPilot
    if pilot == nil then return current == nil end
    return resolver == pilot.resolver and current == pilot.approve
end

function R.decide(reg, handle, ctx)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if g_server == nil or ctx.vehicle ~= state.vehicle
        or state.vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    if not sameMineralPilot(state, ctx.resolver) then return nil, "MINERAL_RASTER_AUTHORITY_CHANGED" end
    local public = state.public
    local herbicide = state.request.policy.kind == "herbicideNeed"
    local weedResolver = herbicide and ctx.resolver or nil
    if (state.request.policy.kind == "belowAnyTarget" or herbicide)
        and (type(ctx.resolver) ~= "table"
            or type(ctx.resolver.cellAccess) ~= "function"
            or type(ctx.resolver.epoch) ~= "function") then
        return nil, "FARM_ACCESS"
    end
    if herbicide and (type(ctx.resolver.herbicideAt) ~= "function"
        or not DURABLE_PROOFS._herbicideRoute(state.vehicle, state.request.product)) then
        return nil, "PRODUCT_MISMATCH"
    end
    local weedReader = herbicide and weedResolver.herbicideAt or nil
    local weedReadback = herbicide and weedResolver.beginHerbicideRasterReadback or nil
    local weedLedger = herbicide and weedResolver.prepareHerbicideLedger or nil
    local weedProtection = herbicide and weedResolver.finishHerbicideProtection or nil
    if state.request.policy.cropTargets and type(ctx.resolver.targetsAt) ~= "function" then
        return nil, "UNKNOWN_CROP"
    end
    if public.state == "decided" then return copy(public) end
    if public.state ~= "open" then return nil, "ALREADY_SETTLED" end
    local domainNow, reason = domain(reg, ctx.resolver)
    if domainNow == nil then return nil, reason end
    if not same(domainNow, state.domain) then return nil, "FARMLAND_DOMAIN_INVALID" end
    local hasFullSquareSelection = state.postAdmission and type(ctx.resolver) == "table"
        and type(ctx.resolver.selectFullSquares) == "function"
    if hasFullSquareSelection and (ctx.resolver.selectFullSquares() ~= true
        or type(SoilSpotGeometry) ~= "table"
        or type(SoilSpotGeometry.classify) ~= "function") then return nil, "STALE_TOKEN" end
    local aggregate, order = {}, {}
    for _, area in ipairs(state.request.workAreas) do
        if area.actuated then
            for _, cell in ipairs(area.swept.cells) do
                local key = cell.gx .. ":" .. cell.gz
                if aggregate[key] == nil then
                    aggregate[key] = { gx = cell.gx, gz = cell.gz, area = 0 }
                    order[#order + 1] = aggregate[key]
                end
                aggregate[key].area = aggregate[key].area + cell.area
            end
        end
    end
    table.sort(order, function(a, b)
        if a.gx ~= b.gx then return a.gx < b.gx end
        return a.gz < b.gz
    end)
    local decisions, snapshots = {}, {}
    for _, cell in ipairs(order) do
        local result, snap = cellDecision(state, reg, ctx.resolver, cell)
        decisions[#decisions + 1] = result
        snapshots[cell.gx .. ":" .. cell.gz] = snap
    end
    local lookup = {}
    for _, cell in ipairs(decisions) do lookup[cell.gx .. ":" .. cell.gz] = cell end
    local areas, landedArea, landingUnits, totalArea = {}, {}, {}, 0
    for _, area in ipairs(state.request.workAreas) do
        local selectFullSquares = hasFullSquareSelection and ctx.resolver.selectFullSquares(area.nativeIndex) == true
        local needed, unknown, previouslyTreated = false, false, false
        for _, cell in ipairs(area.swept.cells) do
            local decision = lookup[cell.gx .. ":" .. cell.gz]
            if decision == nil or decision.state == "withhold"
                or decision.state == "skip" and decision.reason ~= "at-target"
                    and decision.reason ~= "previously-treated" then
                unknown = true
            end
            if decision ~= nil and decision.state == "treat" then needed = true end
            if decision ~= nil and decision.reason == "previously-treated" then previouslyTreated = true end
        end
        local applying = not selectFullSquares and area.actuated and needed and not unknown
        local withholdUnit = false
        if state.postAdmission and applying then
            -- The exclusive native painter presently supports whole squares.
            -- A coarse valve cannot spend against only part of its sweep.
            for _, cell in ipairs(area.swept.cells) do
                if not fullySweptCell(reg.geom, area.sweep, cell) then
                    applying, withholdUnit = false, true
                    break
                end
            end
        end
        -- An unsupported sweep can close without deciding the overlap policy
        -- for an indivisible unit that would otherwise apply product.
        if applying and previouslyTreated then
            return nil, "OVERLAP_MIXED_POLICY_UNAVAILABLE"
        end
        local result = { id = area.id, nativeIndex = area.nativeIndex,
            sectionIndex = area.sectionIndex, actuated = applying,
            areaM2 = (selectFullSquares or withholdUnit) and 0 or area.swept.area, cells = {}, creditMask = {},
            allocationShare = 0 }
        if state.postAdmission and not selectFullSquares and area.actuated and needed and unknown then
            result.closedReason = "MIXED_UNKNOWN_CLOSED"
        end
        for _, cell in ipairs(area.swept.cells) do
            local outputCell = copy(cell)
            result.cells[#result.cells + 1] = outputCell
            local decision = lookup[cell.gx .. ":" .. cell.gz]
            local supported = decision ~= nil and
                (decision.state == "treat" or decision.state == "skip"
                    and decision.reason == "at-target")
            local lands = applying and supported or false
            if withholdUnit then
                outputCell.status = "PARTIAL_GEOMETRY_WITHHELD"
                result.withheldAreaM2 = (result.withheldAreaM2 or 0) + cell.area
            elseif selectFullSquares and area.actuated and decision ~= nil and decision.state == "treat" then
                if fullySweptCell(reg.geom, area.sweep, cell) then
                    lands = true
                    result.actuated = true
                    result.areaM2 = result.areaM2 + cell.area
                else
                    outputCell.status = "PARTIAL_GEOMETRY_WITHHELD"
                    result.withheldAreaM2 = (result.withheldAreaM2 or 0) + cell.area
                end
            end
            result.creditMask[#result.creditMask + 1] = lands
            if lands then
                local key = cell.gx .. ":" .. cell.gz
                if landingUnits[key] ~= nil then
                    if state.postAdmission then return nil, "PAINT_OVERLAP_UNSUPPORTED" end
                    landingUnits[key] = false
                else
                    landingUnits[key] = area.nativeIndex
                end
                landedArea[key] = (landedArea[key] or 0) + cell.area
                decision.landed = true
            end
        end
        if result.actuated then totalArea = totalArea + result.areaM2 end
        areas[#areas + 1] = result
    end
    for _, cell in ipairs(decisions) do
        local key = cell.gx .. ":" .. cell.gz
        cell.share = totalArea > 0 and (landedArea[key] or 0) / totalArea or 0
    end
    for _, area in ipairs(areas) do
        area.allocationShare = area.actuated and totalArea > 0
            and area.areaM2 / totalArea or 0
    end
    local epoch = ctx.resolver and ctx.resolver.epoch and ctx.resolver.epoch() or 0
    if not sameMineralPilot(state, ctx.resolver) then return nil, "MINERAL_RASTER_AUTHORITY_CHANGED" end
    if herbicide and (ctx.resolver ~= weedResolver or weedResolver.herbicideAt ~= weedReader
        or weedResolver.beginHerbicideRasterReadback ~= weedReadback
        or weedResolver.prepareHerbicideLedger ~= weedLedger
        or weedResolver.finishHerbicideProtection ~= weedProtection) then
        return nil, "STALE_TOKEN"
    end
    if type(ctx.resolver) == "table" and ctx.resolver.cellAccess ~= nil
        and (not integer(epoch) or epoch < 1) then
        return nil, "STALE_TOKEN"
    end
    local token = { mv = F.membershipVersion(reg.sc),
        mg = F.membershipGeneration(reg.sc),
        perm = F.permissionRevision(reg),
        fingerprint = reg.geom.fingerprint,
        epoch = epoch,
        generations = {} }
    state.stores = {}
    for _, layer in ipairs(state.request.layers) do
        state.stores[layer] = reg.stores[layer]
        token.generations[layer] = reg.stores[layer].generation
    end
    state.token, state.snapshots, state.landingUnits = copy(token), snapshots, landingUnits
    if herbicide then
        state.herbicide = { resolver = weedResolver, read = weedReader, readback = weedReadback,
            ledger = weedLedger, protection = weedProtection }
    end
    if hasFullSquareSelection then
        state.cellSelection = { resolver = ctx.resolver, check = ctx.resolver.selectFullSquares }
    end
    if type(ctx.resolver) == "table" and ctx.resolver.recordCoverage ~= nil then
        state.coverage = { resolver = ctx.resolver, ready = ctx.resolver.coverageReady,
            write = ctx.resolver.recordCoverage }
    end
    public.token, public.workAreas, public.cells = copy(token), areas, decisions
    public.state = "decided"
    return copy(public)
end

function DURABLE_PROOFS._sameHerbicideReader(state, resolver)
    local herbicide = state.herbicide
    return herbicide == nil or (resolver == herbicide.resolver and resolver.herbicideAt == herbicide.read
        and resolver.beginHerbicideRasterReadback == herbicide.readback and resolver.prepareHerbicideLedger == herbicide.ledger
        and resolver.finishHerbicideProtection == herbicide.protection)
end

function DURABLE_PROOFS._previewHerbicideBudget(state, allocatedLitres)
    local resolver = state.herbicide.resolver
    local preview = resolver.previewHerbicidePressure
    if type(preview) ~= "function" then return false end
    local litresByField, fieldCount = {}, 0
    for _, cell in ipairs(state.public.cells) do
        local litres = allocatedLitres(cell)
        if litres ~= nil and litres > 0 then
            local fieldId = cell.membership.fieldId
            if litresByField[fieldId] == nil then fieldCount = fieldCount + 1 end
            litresByField[fieldId] = (litresByField[fieldId] or 0) + litres
        end
    end
    local ok, quotes, current = pcall(preview, copy(litresByField))
    if not ok or type(current) ~= "function" or not dense(quotes, fieldCount)
        or #quotes ~= fieldCount then return false end
    local day, seen = nil, {}
    for _, quote in ipairs(quotes) do
        if type(quote) ~= "table" or not integer(quote.fieldId) or not integer(quote.day)
            or quote.day < 1 or day ~= nil and quote.day ~= day
            or seen[quote.fieldId] or litresByField[quote.fieldId] == nil
            or quote.litres ~= litresByField[quote.fieldId] then return false end
        seen[quote.fieldId], day = true, quote.day
    end
    local checked, unchanged = pcall(current)
    if checked and unchanged == true and resolver.previewHerbicidePressure == preview
        and DURABLE_PROOFS._sameHerbicideReader(state, resolver) then return copy(quotes), current, litresByField end
end

-- The planner decides agronomic need before the server issues the physical
-- command. This binds that command to the immutable decision and exact units;
-- a client cannot provide rates through the request or alter them after permit.
function R.bindCommand(reg, handle, command, ctx, requireFullDose)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if g_server == nil or ctx.vehicle ~= state.vehicle
        or state.vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    if state.public.state ~= "decided" or state.permitted then
        return nil, "NOT_DECIDED"
    end
    if state.command ~= nil then return nil, "DUPLICATE_CYCLE" end
    if not DURABLE_PROOFS._sameHerbicideReader(state, ctx.resolver) then return nil, "STALE_TOKEN" end
    if not keys(command, DURABLE_PROOFS._commandKeys, true) or command.unit ~= "L_PER_M2"
        or not integer(command.revision)
        or command.vehicleKey ~= state.request.cycleKey.vehicleKey
        or command.cycleSeq ~= state.request.cycleKey.cycleSeq
        or command.fillTypeIndex ~= state.request.product.fillTypeIndex
        or command.sourceKind ~= state.request.product.sourceKind
        or command.sourceId ~= state.request.product.sourceId
        or not dense(command.units, LIMIT.workAreas)
        or #command.units ~= #state.request.workAreas
        or not same(ctx.commands and ctx.commands[state.key], command) then
        return nil, "COMMAND_MISMATCH"
    end
    local byId = {}
    for _, unit in ipairs(command.units) do
        if not keys(unit, DURABLE_PROOFS._unitKeys, true) or not nonempty(unit.id)
            or byId[unit.id] ~= nil or not integer(unit.index)
            or not finite(unit.rate) or unit.rate < 0
            or unit.revision ~= command.revision then
            return nil, "COMMAND_MISMATCH"
        end
        byId[unit.id] = unit
    end
    local expected, litresByIndex, litresByCell = 0, {}, {}
    for i, area in ipairs(state.request.workAreas) do
        local unit = byId[area.id]
        local output = state.public.workAreas[i]
        if unit == nil or unit.index ~= area.nativeIndex
            or not same(unit.sweep, area.sweep)
            or (unit.rate > 0) ~= output.actuated then
            return nil, "COMMAND_MISMATCH"
        end
        local litres = output.areaM2 * unit.rate
        if not finite(litres) or litres > LIMIT.cycleLitres then
            return nil, "COMMAND_MISMATCH"
        end
        litresByIndex[i] = litres
        for index, cell in ipairs(output.cells) do
            if output.creditMask[index] then
                local key = cell.gx .. ":" .. cell.gz
                litresByCell[key] = (litresByCell[key] or 0) + cell.area * unit.rate
            end
        end
        expected = expected + litres
        if not finite(expected) or expected > LIMIT.cycleLitres then
            return nil, "COMMAND_MISMATCH"
        end
    end
    if type(state.capture.sealCommandUnits) ~= "function" then
        return nil, "COMMAND_MISMATCH"
    end
    if ctx.capture ~= state.capture then return nil, "COMMAND_MISMATCH" end
    local active = state.capture.active[state.vehicle]
    if type(active) ~= "table" or active.sequence ~= state.captureSequence
        or active.poisoned ~= nil then return nil, "COMMAND_MISMATCH" end
    -- An observed weed need can select cells. Positive herbicide commands
    -- require the dedicated raster and field-pressure settlement path.
    if expected > 0 and state.request.policy.kind == "herbicideNeed" then
        if not DURABLE_PROOFS._previewHerbicideBudget(state, function(cell)
            return litresByCell[cell.gx .. ":" .. cell.gz]
        end)
            or ctx.resolver ~= state.herbicide.resolver then return nil, "HERBICIDE_BUDGET_UNAVAILABLE" end
        return nil, "HERBICIDE_SETTLEMENT_UNAVAILABLE"
    end
    local supplyShortfall
    if requireFullDose == true and state.postAdmission and expected > 0 then
        local ok, available = pcall(state.source.getFillUnitFillLevel, state.source, state.sourceIndex)
        if not ok or not finite(available) or available < 0 then return nil, "BAD_MEASURE" end
        if available < expected then
            -- A full-strength native footprint cannot honestly represent a
            -- predictable under-dose. Close this command before any spend.
            supplyShortfall = { requested = expected, available = available }
            command = copy(command)
            for _, unit in ipairs(command.units) do unit.rate = 0 end
            for i in ipairs(litresByIndex) do litresByIndex[i] = 0 end
            expected, litresByCell = 0, {}
        end
    end
    local sealed
    if state.postAdmission then
        if SoilSpotCycleCapture.sealLateFallbackCommand
            ~= DURABLE_PROOFS._sealLateFallbackCommand then
            return nil, "COMMAND_MISMATCH"
        end
        sealed = DURABLE_PROOFS._sealLateFallbackCommand(
            state.capture, state.vehicle,
            command.units, state.captureSequence, state.request.workAreas)
    else
        sealed = state.capture:sealCommandUnits(state.vehicle,
            command.units, state.captureSequence, state.request.workAreas)
    end
    if sealed ~= true and (not state.postAdmission
        or type(sealed) ~= "table") then return nil, "COMMAND_MISMATCH" end
    for i, litres in ipairs(litresByIndex) do
        local area = state.public.workAreas[i]
        area.commandedLitres = litres
        area.allocationShare = expected > 0 and litres / expected or 0
        if supplyShortfall ~= nil then
            area.actuated = false
            for index in ipairs(area.creditMask) do area.creditMask[index] = false end
        end
    end
    -- The meter is cycle-wide. Per-cell delivery is derived from the sealed
    -- area's actual selected footprint and commanded rate.
    for _, cell in ipairs(state.public.cells) do
        local key = cell.gx .. ":" .. cell.gz
        cell.share = expected > 0 and (litresByCell[key] or 0) / expected or 0
        if supplyShortfall ~= nil then cell.landed = nil end
    end
    state.command = copy(command)
    state.commandMismatch = false
    state.public.command = copy(command)
    state.public.expectedCommandedLitres = expected
    state.public.supplyShortfall = supplyShortfall
    state.public.commandSetMismatch = false
    return copy(state.public)
end

function R.authorizePhysical(reg, handle, ctx, unitId)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if state.public.state ~= "decided" then return nil, "NOT_DECIDED" end
    if g_server == nil or ctx.vehicle ~= state.vehicle
        or state.vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    if type(requiresJournalReservation) == "function"
        and requiresJournalReservation(g_currentMission) then
        local spot = type(HookManager) == "table"
            and HookManager._sprayerSpotAdapter or nil
        if type(spot) ~= "table"
            or spot.requireIncidentJournal ~= true
            or type(SoilSpotCycleCapture) ~= "table"
            or type(SoilSpotCycleCapture.endFinalizerOwner)
                ~= "function"
            or SoilSpotCycleCapture.endFinalizerOwner(spot.onNativeEnd)
                ~= state.capture
            or type(HookManager.sprayerSpotEndFinalizerMatches)
                ~= "function"
            or not HookManager.sprayerSpotEndFinalizerMatches(
                spot.onNativeEnd) then
            return nil, "JOURNAL_RESERVATION_REQUIRED"
        end
    end
    local active = state.capture.active[state.vehicle]
    if ctx.capture ~= state.capture or type(active) ~= "table"
        or active.sequence ~= state.captureSequence
        or active.poisoned ~= nil then return nil, "BAD_REQUEST" end
    local farmOk, farmId = pcall(state.vehicle.getActiveFarm, state.vehicle)
    if not farmOk or farmId ~= state.farmId then
        return nil, "PERMISSION_CHANGED"
    end
    local area
    for _, candidate in ipairs(state.request.workAreas) do
        if candidate.id == unitId then area = candidate; break end
    end
    if area == nil or ctx.workArea ~= area.workArea then
        return nil, "BAD_REQUEST"
    end
    state.permittedUnits = state.permittedUnits or {}
    if state.permittedUnits[unitId] then return nil, "DOUBLE_DEBIT" end
    if state.command == nil then return nil, "COMMAND_MISSING" end
    if state.commandMismatch then return nil, "COMMAND_MISMATCH" end
    if not same(ctx.commands and ctx.commands[state.key], state.command) then
        return nil, "COMMAND_MISMATCH"
    end
    local source, index = nativeTankSource(state.vehicle, state.request.product)
    if source ~= state.source or index ~= state.sourceIndex then
        return nil, "PRODUCT_MISMATCH"
    end
    local token = state.token
    local holds = F.holdState(reg)
    if holds == nil or holds.held then return nil, "STALE_TOKEN" end
    if F.permissionRevision(reg) ~= token.perm then
        return nil, "PERMISSION_CHANGED"
    end
    if reg.geom.fingerprint ~= token.fingerprint
        or F.membershipVersion(reg.sc) ~= token.mv
        or (ctx.resolver and ctx.resolver.epoch and ctx.resolver.epoch() or 0)
            ~= token.epoch then return nil, "STALE_TOKEN" end
    for _, layer in ipairs(state.request.layers) do
        if reg.stores[layer] ~= state.stores[layer] then
            return nil, "STALE_GENERATION"
        end
    end
    local admission = state.postAdmission
        and state.admissions[state.key]
        or ctx.admissions and ctx.admissions[state.key]
    if type(admission) ~= "table" or admission.phase ~= "prepared"
        or admission.vehicleKey ~= state.request.cycleKey.vehicleKey
        or admission.cycleSeq ~= state.request.cycleKey.cycleSeq
        or admission.vehicle ~= state.vehicle
        or type(admission.prepared) ~= "table" then return nil, "BAD_REQUEST" end
    local expected = {}
    for _, area in ipairs(state.request.workAreas) do
        if area.actuated then expected[area.id] = area end
    end
    for id, item in pairs(admission.prepared) do
        if expected[id] == nil or type(item) ~= "table"
            or item.workArea ~= expected[id].workArea
            or not same(nativeSweep(item.workArea), expected[id].sweep) then
            return nil, "BAD_REQUEST"
        end
        expected[id] = nil
    end
    if next(expected) ~= nil then return nil, "BAD_REQUEST" end
    for _, cell in ipairs(state.public.cells) do
        local key = cell.gx .. ":" .. cell.gz
        local before = state.snapshots[key]
        if before ~= nil and not same(before,
            currentSnapshot(state, ctx.resolver, cell, before)) then
            return nil, "CELL_CHANGED"
        end
    end
    if not DURABLE_PROOFS._sameHerbicideReader(state, ctx.resolver) then return nil, "STALE_TOKEN" end
    local commanded
    for _, unit in ipairs(state.command.units) do
        if unit.id == unitId then commanded = unit; break end
    end
    if commanded == nil then return nil, "COMMAND_MISMATCH" end
    state.permittedUnits[unitId] = true
    state.permitted = true
    return copy(commanded)
end

-- Called around the real native end chain, after the pre-work permit was
-- consumed. A caller's litre number is never a source-bound tank measurement.
function R.beginTankMeter(reg, handle, ctx)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if g_server == nil or ctx.vehicle ~= state.vehicle
        or state.vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    local active = state.capture.active[state.vehicle]
    if ctx.capture ~= state.capture or type(active) ~= "table"
        or active.sequence ~= state.captureSequence
        or active.poisoned ~= nil then return nil, "NO_DEBIT_EVIDENCE" end
    if state.permitted ~= true or state.meter ~= nil
        or state.public.state ~= "decided" then return nil, "NOT_DECIDED" end
    if state.request.product.sourceKind ~= "tank"
        and state.request.product.sourceKind ~= "connected" then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    local spec = state.vehicle.spec_sprayer
    local wap = spec and spec.workAreaParameters
    local source = wap and wap.sprayVehicle
    local index = wap and wap.sprayVehicleFillUnitIndex
    if type(source) ~= "table" or type(source.getFillUnitFillLevel) ~= "function"
        or type(source.getFillUnitFillType) ~= "function"
        or not integer(index) or index < 1
        or wap.sprayFillType ~= state.request.product.fillTypeIndex
        or source ~= state.source or index ~= state.sourceIndex then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    local typeOk, fillType = pcall(source.getFillUnitFillType, source, index)
    if not typeOk or fillType ~= wap.sprayFillType then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    local ok, level = pcall(source.getFillUnitFillLevel, source, index)
    if not ok or not finite(level) or level < 0 then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    local meter = setmetatable({}, HANDLE_META)
    METERS[meter] = { state = state, source = source, index = index,
        fillType = wap.sprayFillType, before = level }
    state.meter = meter
    return meter
end

function R.finishTankMeter(reg, handle, meter, ctx)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if g_server == nil or ctx.vehicle ~= state.vehicle
        or state.vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    local active = state.capture.active[state.vehicle]
    if ctx.capture ~= state.capture or type(active) ~= "table"
        or active.sequence ~= state.captureSequence
        or active.poisoned ~= nil then return nil, "NO_DEBIT_EVIDENCE" end
    local before = METERS[meter]
    if before == nil or before.state ~= state or before.finished
        or state.meter ~= meter then return nil, "NO_DEBIT_EVIDENCE" end
    before.finished = true
    local wap = state.vehicle.spec_sprayer
        and state.vehicle.spec_sprayer.workAreaParameters
    if type(wap) ~= "table" or wap.sprayVehicle ~= before.source
        or wap.sprayVehicleFillUnitIndex ~= before.index
        or wap.sprayFillType ~= before.fillType then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    local typeOk, fillType = pcall(before.source.getFillUnitFillType,
        before.source, before.index)
    if not typeOk or fillType ~= before.fillType then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    local ok, level = pcall(before.source.getFillUnitFillLevel,
        before.source, before.index)
    if not ok or not finite(level) or level < 0 then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    local litres = before.before - level
    if not finite(litres) or litres < 0 then return nil, "NO_DEBIT_EVIDENCE" end
    NEXT_EVIDENCE = NEXT_EVIDENCE + 1
    local ref = "spot-tank-" .. NEXT_EVIDENCE
    state.debitEvidence = { kind = "tankDelta", litres = litres, ref = ref,
        source = before.source, index = before.index,
        fillTypeIndex = before.fillType,
        sourceKind = state.request.product.sourceKind,
        sourceId = state.request.product.sourceId }
    return { kind = "tankDelta", litres = litres, ref = ref }
end

local MEASURE_KEYS = namedSet({ "cycleKey", "fillTypeIndex", "sourceKind", "sourceId",
    "litres", "debitedBy", "nativeActive", "nativeLitres", "evidence" })
local EVIDENCE_KEYS = namedSet({ "kind", "litres", "ref" })
local EVIDENCE_KINDS = namedSet({ "tankDelta", "externalReceipt",
    "soilFallback", "partialSourceReceipt" })
local MEASURE_CLIENT = namedSet({ "mask", "masks", "rate", "rates", "decision",
    "decisions", "apply", "applied", "application", "enabled", "credit",
    "soilCredit", "writes", "cells", "allocationShare", "creditMask",
    "valve", "valves", "closed" })

local function validateMeasure(state, m, nativeKnown)
    if type(m) ~= "table" then return nil, "BAD_MEASURE" end
    for key in pairs(m) do
        if type(key) ~= "string" then return nil, "BAD_MEASURE" end
        if MEASURE_CLIENT[key] then return nil, "CLIENT_AUTHORITY" end
        if FIELD_KEYS[key] then return nil, "CLIENT_FIELD" end
        if not MEASURE_KEYS[key] then return nil, "BAD_MEASURE" end
    end
    if type(m.cycleKey) ~= "table" then return nil, "BAD_MEASURE" end
    for key in pairs(m.cycleKey) do
        if not CYCLE_KEYS[key] then return nil, "BAD_MEASURE" end
    end
    if not nonempty(m.cycleKey.vehicleKey) or not integer(m.cycleKey.cycleSeq)
        or not integer(m.fillTypeIndex) or not nonempty(m.sourceKind)
        or not nonempty(m.sourceId)
        or not finite(m.litres) or m.litres < 0
        or (m.debitedBy ~= "native" and m.debitedBy ~= "soil") then
        return nil, "BAD_MEASURE"
    end
    if not same(m.cycleKey, state.request.cycleKey) then
        return nil, "CYCLE_MISMATCH"
    end
    if m.fillTypeIndex ~= state.request.product.fillTypeIndex
        or m.sourceKind ~= state.request.product.sourceKind
        or m.sourceId ~= state.request.product.sourceId then
        return nil, "PRODUCT_MISMATCH"
    end
    if nativeKnown then
        if type(m.nativeActive) ~= "boolean" or not finite(m.nativeLitres)
            or m.nativeLitres < 0 then return nil, "BAD_MEASURE" end
        if m.debitedBy == "soil" then
            if m.nativeActive or m.nativeLitres > 0 then return nil, "DOUBLE_DEBIT" end
        else
            if not m.nativeActive and (m.litres > 0 or m.nativeLitres > 0) then
                return nil, "NATIVE_INACTIVE"
            end
            if m.litres > m.nativeLitres + 1e-9 then return nil, "OVER_CREDIT" end
        end
    end
    local evidence = m.evidence
    if evidence == nil then
        if m.litres > 0 then return nil, "NO_DEBIT_EVIDENCE" end
        return true
    end
    if type(evidence) ~= "table" then return nil, "BAD_MEASURE" end
    for key in pairs(evidence) do
        if type(key) ~= "string" or not EVIDENCE_KEYS[key] then
            return nil, "BAD_MEASURE"
        end
    end
    if not EVIDENCE_KINDS[evidence.kind] or not finite(evidence.litres)
        or evidence.litres < 0 then return nil, "BAD_MEASURE" end
    if math.abs(evidence.litres - m.litres) > 1e-9 then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    if m.debitedBy == "soil" then
        if evidence.kind ~= "soilFallback" then return nil, "NO_DEBIT_EVIDENCE" end
    elseif evidence.kind == "soilFallback" then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    if (evidence.kind == "externalReceipt"
        or evidence.kind == "partialSourceReceipt") and not nonempty(evidence.ref) then
        return nil, "NO_DEBIT_EVIDENCE"
    end
    return true
end

local function quantized(layer, value)
    local range = DOMAIN[layer]
    if not finite(value) then
        if type(value) ~= "number" or value ~= value then return nil end
        value = value > 0 and range.max or range.min
    end
    value = math.max(range.min, math.min(range.max, value))
    local raw = 1 + math.floor((value - range.min)
        / (range.max - range.min) * 254 + 0.5)
    return range.min + (raw - 1) / 254 * (range.max - range.min)
end

local function distribute(state, litres)
    local public = state.public
    local credit, uncredited, offMap = 0, 0, 0
    for _, cell in ipairs(public.cells) do
        cell.litres = litres * cell.share
        cell.credited = false
        if not cell.onMap then offMap = offMap + cell.litres
        else uncredited = uncredited + cell.litres end
    end
    public.soilCredit, public.uncredited, public.offMapLitres =
        credit, uncredited, offMap
end

local function recordDebit(state, m, hold)
    local public = state.public
    public.debit = { litres = m.litres, by = m.debitedBy }
    public.evidence = copy(m.evidence)
    public.soilDrain = m.debitedBy == "soil" and m.litres or 0
    public.nativeCredit = m.debitedBy == "native" and m.nativeLitres or 0
    public.writes = 0
    local anyActive = false
    for _, area in ipairs(public.workAreas) do
        if area.actuated then anyActive = true; break end
    end
    if not anyActive and m.litres > 0 then public.residualLitres = m.litres end
    if hold ~= nil then
        public.residualLitres = state.debitEvidence
            and state.debitEvidence.physicalLitres or m.litres
        for _, cell in ipairs(public.cells) do
            cell.litres, cell.credited = 0, false
        end
        public.soilCredit, public.uncredited, public.offMapLitres = 0, 0, 0
    else
        distribute(state, m.litres)
    end
    if hold ~= nil then public.state, public.held = "held", hold end
end

DURABLE_PROOFS._paintStatsOwner = function(state)
    local vehicle = state.vehicle
    if type(vehicle.getIsAccessibleAtWorldPosition) ~= "function"
        or type(vehicle.getLastTouchedFarmlandFarmId) ~= "function" then
        return nil
    end
    local area = state.request.workAreas[1]
    local areaType = area and area.workArea and area.workArea.type
    if areaType == nil then return nil end
    local owner, found = nil, false
    for _, cell in ipairs(state.public.cells) do
        if cell.landed then
            local ok, allowed, current = pcall(
                vehicle.getIsAccessibleAtWorldPosition,
                vehicle, state.farmId, cell.cx, cell.cz, areaType)
            if not ok or allowed ~= true or not integer(current)
                or current < 1 or owner ~= nil and owner ~= current then
                return nil
            end
            owner, found = current, true
        end
    end
    if not found then return nil end
    local ok, touched = pcall(
        vehicle.getLastTouchedFarmlandFarmId, vehicle)
    if not ok or touched ~= owner then return nil end
    return owner
end

local function settleCore(reg, handle, measured, ctx, paired, soilPaint)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if g_server == nil or ctx.vehicle ~= state.vehicle
        or state.vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    local public = state.public
    if public.state == "held" or public.state == "settled" then
        return nil, "ALREADY_SETTLED"
    end
    if public.state ~= "decided" then return nil, "NOT_DECIDED" end
    -- The old commandless positive gate rows were only model chronology. This
    -- production authority cannot publish a Soil effect for an unpermitted pass.
    if state.command == nil or state.permitted ~= true then
        return nil, "NOT_DECIDED"
    end
    for _, area in ipairs(state.request.workAreas) do
        if (not state.postAdmission or area.actuated)
            and (state.permittedUnits == nil
                or state.permittedUnits[area.id] ~= true) then
            return nil, "NOT_DECIDED"
        end
    end
    local function holdObservedDebit(code)
        local proof = state.debitEvidence
        if proof == nil or not finite(proof.litres) or proof.litres <= 0 then
            return nil, code
        end
        -- Once a source-bound physical loss has been observed, malformed
        -- caller data must not erase it. Keep the entire amount as residual.
        local observed = { cycleKey = copy(state.request.cycleKey),
            fillTypeIndex = state.request.product.fillTypeIndex,
            sourceKind = state.request.product.sourceKind,
            sourceId = state.request.product.sourceId,
            litres = proof.litres, debitedBy = "native",
            nativeActive = false, nativeLitres = 0,
            evidence = { kind = proof.kind, litres = proof.litres,
                ref = proof.ref } }
        recordDebit(state, observed, "MEASUREMENT_MISMATCH")
        local holds = F.holdState(reg)
        public.holds = { migration = holds.migration, rollback = holds.rollback }
        return copy(public)
    end
    local ok, reason = validateMeasure(state, measured, false)
    if not ok then return holdObservedDebit(reason) end
    -- Preserve identity and reported debit shape, but never carry caller
    -- native status into a held or settled public receipt.
    measured = copy(measured)
    measured.nativeActive, measured.nativeLitres = false, 0
    if state.debitEvidence ~= nil and state.debitEvidence.litres > 0
        and measured.litres ~= state.debitEvidence.litres then
        return holdObservedDebit("MEASUREMENT_MISMATCH")
    end
    if measured.litres > 0 then
        local proof = state.debitEvidence
        local supplied = measured.evidence
        if proof == nil or supplied == nil or supplied.kind ~= proof.kind
            or supplied.ref ~= proof.ref or supplied.litres ~= proof.litres
            or measured.litres ~= proof.litres
            or measured.fillTypeIndex ~= proof.fillTypeIndex
            or measured.sourceKind ~= proof.sourceKind
            or measured.sourceId ~= proof.sourceId then
            return holdObservedDebit("NO_DEBIT_EVIDENCE")
        end
    end
    local function held(code)
        recordDebit(state, measured, code)
        local holds = F.holdState(reg)
        public.holds = { migration = holds.migration, rollback = holds.rollback }
        return copy(public)
    end
    local ended = { processed = {} }
    do
        local token = ctx.endedToken
        local taken = paired or type(SoilSpotCycleCapture) == "table"
            and type(SoilSpotCycleCapture.takeReceipt) == "function"
            and SoilSpotCycleCapture.takeReceipt(state.capture, token,
                state.vehicle, state.request.cycleKey.cycleSeq) or nil
        if type(taken) ~= "table" or type(taken.units) ~= "table" then
            return held("COMMAND_MISMATCH")
        end
        local nativeActive = false
        for _, unit in ipairs(taken.units) do
            local id = state.request.cycleKey.vehicleKey .. ":" .. unit.index
            if ended.processed[id] ~= nil then return held("COMMAND_MISMATCH") end
            ended.processed[id] = { workArea = unit.workArea,
                sweep = unit.sweep, nativeResult = unit.nativeResult }
            if unit.nativeResult and unit.nativeResult.nativePath then
                nativeActive = true
            end
        end
        -- These two fields are derived from the predecessor result and private
        -- source meter. A caller's versions are never published as authority.
        measured = copy(measured)
        measured.nativeActive = nativeActive
        measured.nativeLitres = measured.debitedBy == "soil" and 0
            or state.debitEvidence and state.debitEvidence.litres or 0
        local valid = validateMeasure(state, measured, true)
        if not valid then
            return held("MEASUREMENT_MISMATCH")
        end
    end
    local farmOk, farmId = pcall(state.vehicle.getActiveFarm, state.vehicle)
    if not farmOk or farmId ~= state.farmId then
        return held("PERMISSION_CHANGED")
    end
    if not same(ctx.commands and ctx.commands[state.key], state.command)
        or state.capture.active[state.vehicle] ~= nil
        or state.capture.terminal[state.vehicle] ~= nil then
        return held("COMMAND_MISMATCH")
    end
    if paired ~= nil then
        if not sameEndedTankSource(state.vehicle, state.request.product,
            state.source, state.sourceIndex, paired.meter) then
            return held("PRODUCT_MISMATCH")
        end
    else
        local source, sourceIndex = nativeTankSource(state.vehicle,
            state.request.product)
        if source ~= state.source or sourceIndex ~= state.sourceIndex then
            return held("COMMAND_MISMATCH")
        end
    end
    local expectedNative, expectedClosed = {}, {}
    for _, area in ipairs(state.request.workAreas) do
        local planned = nil
        for _, output in ipairs(public.workAreas) do
            if output.id == area.id then planned = output; break end
        end
        if planned ~= nil then
            if planned.actuated then expectedNative[area.id] = area
            elseif paired ~= nil and area.actuated then
                expectedClosed[area.id] = area
            end
        end
    end
    for id, processed in pairs(ended.processed) do
        local expected = expectedNative[id]
        local closed = expectedClosed[id]
        local result = type(processed) == "table" and processed.nativeResult or nil
        if expected ~= nil then
            if soilPaint ~= nil then
                if type(processed) ~= "table"
                    or processed.workArea ~= expected.workArea
                    or not same(processed.sweep, expected.sweep)
                    or not same(nativeSweep(expected.workArea), expected.sweep)
                    or type(result) ~= "table"
                    or result.suppressed ~= true
                    or result.nativePath ~= false
                    or result.changedArea ~= 0 or result.totalArea ~= 0 then
                    return held("COMMAND_MISMATCH")
                end
            elseif type(processed) ~= "table"
                or processed.workArea ~= expected.workArea
                or not same(processed.sweep, expected.sweep)
                or not same(nativeSweep(expected.workArea), expected.sweep)
                or type(result) ~= "table"
                or not finite(result.changedArea)
                or not finite(result.totalArea)
                or result.changedArea < 0 or result.totalArea <= 0
                or result.changedArea > result.totalArea
                or result.nativePath ~= true then
                return held("COMMAND_MISMATCH")
            end
            expectedNative[id] = nil
        elseif closed ~= nil then
            if type(processed) ~= "table"
                or processed.workArea ~= closed.workArea
                or not same(processed.sweep, closed.sweep)
                or not same(nativeSweep(closed.workArea), closed.sweep)
                or type(result) ~= "table"
                or result.suppressed ~= true
                or result.nativePath ~= false
                or result.changedArea ~= 0 or result.totalArea ~= 0 then
                return held("COMMAND_MISMATCH")
            end
            expectedClosed[id] = nil
        else
            return held("COMMAND_MISMATCH")
        end
    end
    if next(expectedNative) ~= nil
        or paired ~= nil and next(expectedClosed) ~= nil then
        return held("COMMAND_MISMATCH")
    end
    local holds = F.holdState(reg)
    if holds.migration then return held("MIGRATION_HOLD") end
    if holds.rollback then return held("ROLLBACK_HOLD") end
    for _, layer in ipairs(state.request.layers) do
        if reg.stores[layer] ~= state.stores[layer] then
            return held("STALE_GENERATION")
        end
    end
    local token = state.token
    local epoch = ctx.resolver and ctx.resolver.epoch and ctx.resolver.epoch() or 0
    if token.fingerprint ~= reg.geom.fingerprint
        or token.mv ~= F.membershipVersion(reg.sc)
        or token.epoch ~= epoch then return held("STALE_TOKEN") end
    if token.perm ~= F.permissionRevision(reg) then
        return held("PERMISSION_CHANGED")
    end
    local verifiedHerbicide = state.herbicide ~= nil and soilPaint ~= nil and state.herbicidePaintResult ~= nil
    if state.herbicide ~= nil and measured.litres > 0 and not verifiedHerbicide then
        return held("HERBICIDE_RASTER_UNVERIFIED")
    end
    for _, cell in ipairs(public.cells) do
        local key = cell.gx .. ":" .. cell.gz
        local before = state.snapshots[key]
        if before ~= nil and not DURABLE_PROOFS._matchesCellSnapshot(
            state, ctx.resolver, cell, before, verifiedHerbicide) then
            return held("CELL_CHANGED")
        end
    end
    if state.command ~= nil then
        if not same(ctx.commands and ctx.commands[state.key], state.command)
            or state.commandMismatch then return held("COMMAND_MISMATCH") end
        local delta = measured.litres - public.expectedCommandedLitres
        public.commandDeltaLitres = delta
        if delta > 1e-9 then return held("MEASUREMENT_MISMATCH") end
        if delta < -1e-9 then
            local ev = measured.evidence
            local tank = state.debitEvidence
            local localSupply = (public.product.sourceKind == "tank"
                or public.product.sourceKind == "connected")
                and measured.litres > 0 and ev ~= nil and tank ~= nil
                and ev.kind == "tankDelta" and ev.ref == tank.ref
                and ev.litres == tank.litres
                and tank.source == state.source
                and tank.index == state.sourceIndex
                and tank.fillTypeIndex == public.product.fillTypeIndex
                and tank.sourceKind == public.product.sourceKind
                and tank.sourceId == public.product.sourceId
            -- External supply needs a separate private supplier receipt. A
            -- caller's partialSourceReceipts table is not physical evidence.
            if not localSupply then
                return held("MEASUREMENT_MISMATCH")
            end
            public.shortSupply = { requested = public.expectedCommandedLitres,
                delivered = measured.litres, sourceRef = ev.ref,
                allocation = "derived-from-cycle" }
        end
    end
    local activeArea = 0
    for _, area in ipairs(public.workAreas) do
        if area.actuated then activeArea = activeArea + area.areaM2 end
    end
    if activeArea == 0 and measured.litres > 0 then
        return held("MEASUREMENT_MISMATCH")
    end
    if soilPaint ~= nil and (measured.debitedBy ~= "soil"
        or not finite(soilPaint.total) or soilPaint.total <= 0
        or not finite(soilPaint.changed)
        or soilPaint.changed < 0 or soilPaint.changed > soilPaint.total) then
        return held("NATIVE_PAINT_FAILED")
    end
    if soilPaint ~= nil then
        -- Raster callbacks may have changed the incident, source or cycle.
        -- This is the last authority callback before the Soil batch.
        local ready, accepted = pcall(
            DURABLE_PROOFS._verifyFallbackPaintReady,
            state.fallbackDrainToken, state.fallbackClaimToken)
        if not ready or accepted ~= true then
            return held("FALLBACK_PAINT_AUTHORITY_CHANGED")
        end
        if DURABLE_PROOFS._paintStatsOwner(state)
            ~= soilPaint.statOwner then
            return held("STATS_FARM_CHANGED")
        end
    end
    -- Once validated, record physical truth before the first persistent Soil operation.
    recordDebit(state, measured, nil)
    if measured.litres <= 0 then
        public.state = "settled"; return copy(public)
    end
    if verifiedHerbicide then
        -- The field ledger is published by the owner of the measured native
        -- receipt. Weed treatment does not apply any nutrient-store changes.
        public.state = "settled"
        return copy(public)
    end
    local ops, after, landed = {}, {}, {}
    local checkExpected = state.mineralRasterPilot ~= nil and soilPaint ~= nil
    for _, cell in ipairs(public.cells) do
        if cell.landed and cell.before ~= nil then
            landed[#landed + 1] = cell
            local fieldId = cell.membership.fieldId
            local snapshot = checkExpected and state.snapshots[cell.gx .. ":" .. cell.gz]
            if checkExpected and snapshot == nil then return held("CELL_CHANGED") end
            local owner
            if snapshot then
                owner = snapshot.owner
            else
                owner = F.membershipOf(reg.stores[state.request.layers[1]], cell.gx, cell.gz)
            end
            if owner == nil then
                ops[#ops + 1] = { kind = "membership", gx = cell.gx,
                    gz = cell.gz, fieldId = fieldId, expected = snapshot and {} or nil }
            end
            after[cell] = {}
            for _, effect in ipairs(state.request.effects) do
                local value = quantized(effect.layer,
                    cell.before[effect.layer] + effect.perUnit * cell.litres)
                if value == nil then
                    public.state, public.held = "held", "WRITE_REFUSED"
                    public.soilCredit = 0
                    return copy(public)
                end
                after[cell][effect.layer] = value
                local expected = snapshot and { owner = owner, value = snapshot.eff[effect.layer].v } or nil
                ops[#ops + 1] = { kind = "value", layer = effect.layer,
                    gx = cell.gx, gz = cell.gz, value = value, fieldId = fieldId, expected = expected }
            end
        end
    end
    if #ops == 0 then
        if soilPaint ~= nil then return held("WRITE_REFUSED") end
        public.state = "settled"; return copy(public)
    end
    if soilPaint ~= nil then
        local ready, accepted = pcall(
            DURABLE_PROOFS._verifyFallbackPaintReady,
            state.fallbackDrainToken, state.fallbackClaimToken)
        if not ready or accepted ~= true then
            return held("FALLBACK_PAINT_AUTHORITY_CHANGED")
        end
        if DURABLE_PROOFS._paintStatsOwner(state)
            ~= soilPaint.statOwner then
            return held("STATS_FARM_CHANGED")
        end
    end
    if state.mineralRasterPilot ~= nil and soilPaint ~= nil
        and not DURABLE_PROOFS._verifyMineralPublication(state, ctx, "decided") then
        return held("MINERAL_RASTER_AUTHORITY_CHANGED")
    end
    local committed, code = R.store.applyBatch(reg, ops,
        { faultAtLiveOp = ctx.injectCommitFaultAt })
    if not committed then
        if code == "BATCH_EXPECTATION_CHANGED" then return held("CELL_CHANGED") end
        public.state = "held"
        public.held = code == "ROLLBACK_HOLD" and "ROLLBACK_HOLD" or "WRITE_REFUSED"
        public.soilCredit, public.writes = 0, 0
        public.holds = F.holdState(reg)
        return copy(public)
    end
    public.writes = #ops
    local credit = 0
    for _, cell in ipairs(landed) do
        cell.after, cell.credited = after[cell], true
        credit = credit + cell.litres
    end
    public.state, public.soilCredit = "settled", credit
    public.uncredited = math.max(0,
        public.debit.litres - credit - public.offMapLitres)
    return copy(public)
end

function R.settlePhysical(reg, handle, ctx)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if g_server == nil or ctx.vehicle ~= state.vehicle
        or state.vehicle.isServer ~= true then return nil, "NOT_SERVER" end
    local public = state.public
    -- A consumed physical cycle must report the replay refusal before the
    -- prework permit guard. Its permit is intentionally no longer reusable.
    if public.state == "held" or public.state == "settled" then
        return nil, "ALREADY_SETTLED"
    end
    if public.state ~= "decided" or state.command == nil
        or state.permitted ~= true then return nil, "NOT_DECIDED" end
    if state.fallbackPrepared then return nil, "FALLBACK_PENDING" end
    if state.debitEvidence ~= nil or state.meter ~= nil then
        return nil, "DOUBLE_DEBIT"
    end
    if ctx.capture ~= state.capture
        or type(SoilSpotCycleCapture) ~= "table"
        or type(SoilSpotCycleCapture.takePhysicalReceipt) ~= "function" then
        return nil, "PHYSICAL_RECEIPT_REQUIRED"
    end
    local token = ctx.endedToken
    if token == nil and public.expectedCommandedLitres == 0 then
        token = ctx.closedToken
    end
    local taken = SoilSpotCycleCapture.takePhysicalReceipt(state.capture,
        token, state.vehicle, state.request.cycleKey.cycleSeq)
    if type(taken) ~= "table" or type(taken.meter) ~= "table"
        or type(taken.units) ~= "table" then
        return nil, "PHYSICAL_RECEIPT_REQUIRED"
    end
    local meter = taken.meter
    local function holdPhysical(reason)
        NEXT_EVIDENCE = NEXT_EVIDENCE + 1
        local ref = "spot-end-held-" .. NEXT_EVIDENCE
        state.debitEvidence = { kind = "tankDelta",
            litres = meter.delta, physicalLitres = meter.delta,
            ref = ref, source = meter.source, index = meter.index,
            fillTypeIndex = meter.fillType }
        recordDebit(state, { litres = meter.delta, debitedBy = "native",
            nativeLitres = 0, evidence = { kind = "tankDelta",
                litres = meter.delta, ref = ref } }, reason)
        public.physicalSourceLossLitres = meter.delta
        public.commandDeltaLitres = meter.delta - public.expectedCommandedLitres
        local holds = F.holdState(reg)
        public.holds = { migration = holds.migration,
            rollback = holds.rollback }
        return copy(public)
    end
    local journal
    if type(requiresJournalReservation) == "function"
        and requiresJournalReservation(g_currentMission) then
        if ctx.journalReservation ~= nil then
            return holdPhysical("JOURNAL_RESERVATION_REQUIRED")
        end
        if type(consumeJournalReservation) ~= "function" then
            return holdPhysical("JOURNAL_RESERVATION_REQUIRED")
        end
        local ok, identity = pcall(consumeJournalReservation,
            taken.journalReservation, {
                vehicle = state.vehicle, source = meter.source,
                index = meter.index, fillType = meter.fillType,
                sequence = state.request.cycleKey.cycleSeq,
                before = meter.before, after = meter.after,
                delta = meter.delta })
        if not ok or type(identity) ~= "table" then
            return holdPhysical("JOURNAL_RESERVATION_REQUIRED")
        end
        journal = identity
    end
    if taken.noAdmitted == true then
        return holdPhysical("COMMAND_MISMATCH")
    end
    if public.expectedCommandedLitres == 0
        and not taken.closedNoWork and not taken.suppressionVerified then
        return holdPhysical("COMMAND_MISMATCH")
    end
    if not sameEndedTankSource(state.vehicle, state.request.product,
        state.source, state.sourceIndex, meter) then
        return holdPhysical("PRODUCT_MISMATCH")
    end
    if not finite(meter.commanded) or meter.commanded < 0
        or not finite(meter.delta) or meter.delta < 0
        or not finite(meter.clampResidual) or meter.clampResidual < 0
        or meter.clampResidual >= 1e-5
        or math.abs(meter.commanded - public.expectedCommandedLitres) > 1e-9
        or type(meter.nativeActive) ~= "boolean"
        or (meter.commanded > 0 and not meter.nativeActive)
        or (meter.commanded == 0 and meter.nativeActive) then
        return holdPhysical("MEASUREMENT_MISMATCH")
    end
    local shortSupply = meter.delta < meter.commanded - 1e-9
    if shortSupply then
        -- A local/connected source can run dry during a commanded native pass.
        -- The actual, privately measured loss is the only allocatable dose.
        -- An arbitrary under-debit with product still in the source is a fault.
        if type(SoilSpotCycleCapture) ~= "table"
            or type(SoilSpotCycleCapture.verifiedDryShort) ~= "function"
            or not SoilSpotCycleCapture.verifiedDryShort(meter,
                meter.commanded, public.product.sourceKind) then
            return holdPhysical("MEASUREMENT_MISMATCH")
        end
    elseif math.abs(meter.delta - meter.commanded
            - meter.clampResidual) > 1e-9 then
        return holdPhysical("MEASUREMENT_MISMATCH")
    end
    -- The verified native zero clamp is a physical source loss, not an
    -- applied dose. Preserve it separately from the command and cell credit.
    public.physicalSourceLossLitres = meter.delta
    public.residualLitres = meter.clampResidual
    local evidence
    local delivered = shortSupply and meter.delta or meter.commanded
    if delivered > 0 then
        NEXT_EVIDENCE = NEXT_EVIDENCE + 1
        local ref = "spot-end-" .. NEXT_EVIDENCE
        state.debitEvidence = { kind = "tankDelta",
            litres = delivered, physicalLitres = meter.delta,
            clampResidual = meter.clampResidual, ref = ref,
            source = state.source, index = state.sourceIndex,
            fillTypeIndex = state.request.product.fillTypeIndex,
            sourceKind = state.request.product.sourceKind,
            sourceId = state.request.product.sourceId }
        evidence = { kind = "tankDelta", litres = delivered,
            ref = ref }
    end
    local measured = { cycleKey = copy(state.request.cycleKey),
        fillTypeIndex = state.request.product.fillTypeIndex,
        sourceKind = state.request.product.sourceKind,
        sourceId = state.request.product.sourceId,
        litres = delivered, debitedBy = "native",
        nativeActive = meter.nativeActive,
        nativeLitres = delivered, evidence = evidence }
    local outcome, reason = settleCore(reg, handle, measured, ctx, taken)
    if type(outcome) == "table" and outcome.state == "settled" then
        state.durableProof = { mission = g_currentMission,
            registry = reg, vehicle = state.vehicle,
            source = meter.source, index = meter.index,
            fillType = meter.fillType, before = meter.before,
            after = meter.after, delta = meter.delta,
            sequence = state.request.cycleKey.cycleSeq,
            lineage = journal and journal.lineage,
            branch = journal and journal.branch,
            incidentId = journal and journal.incidentId }
    end
    return outcome, reason
end

-- Prerequisite only for a later exclusive Soil-owned fallback transaction.
-- No product, map, money, stats or Soil state changes here. A separate durable
-- intent and one signed clamped source mutation must precede any publication.
function DURABLE_PROOFS._herbicideLedgerPhase(state)
    local public, physical, evidence = state.public, state.fallbackPhysical, state.debitEvidence
    return public.state == "publishing" and state.herbicideLedgerPending == true
        and public.herbicidePressurePublished ~= true and state.fallbackPaintAttempted == true
        and not state.fallbackPaintProcessing and state.herbicide ~= nil
        and state.herbicidePaintResult ~= nil and state.herbicideVerifiedCells ~= nil
        and type(physical) == "table" and physical.fullDose == true
        and type(evidence) == "table" and evidence.kind == "soilFallback"
        and evidence.source == physical.source and evidence.index == physical.index
        and evidence.litres == physical.eligible and evidence.physicalLitres == physical.observed
end

local function checkFallback(reg, handle, ctx, recheck, postDebit, phase)
    if type(ctx) ~= "table" or ctx.isServer ~= true
        or g_server == nil then return nil, "NOT_SERVER" end
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if ctx.vehicle ~= state.vehicle or state.vehicle.isServer ~= true then
        return nil, "NOT_SERVER"
    end
    local public = state.public
    local selection = state.cellSelection
    if selection ~= nil and (ctx.resolver ~= selection.resolver
        or ctx.resolver.selectFullSquares ~= selection.check or selection.check() ~= true) then
        return nil, "STALE_TOKEN"
    end
    if public.state == "held" or public.state == "settled"
        or (state.fallbackPrepared == true) ~= recheck then
        return nil, "ALREADY_SETTLED"
    end
    local publishingPaint = postDebit == true
        and state.fallbackPaintAttempted == true
        and type(state.debitEvidence) == "table"
        and state.debitEvidence.kind == "soilFallback"
    local publishingHerbicide = phase == "herbicideLedger" and publishingPaint
        and DURABLE_PROOFS._herbicideLedgerPhase(state)
    if (phase ~= nil and not publishingHerbicide)
        or (phase == nil and public.state ~= "decided") or state.command == nil
        or state.permitted ~= true or public.expectedCommandedLitres <= 0
        or (state.debitEvidence ~= nil and not publishingPaint)
        or state.meter ~= nil then
        return nil, "NOT_DECIDED"
    end
    local admittedCount = 0
    for _, area in ipairs(state.request.workAreas) do
        if area.actuated then admittedCount = admittedCount + 1 end
        if area.actuated and (state.permittedUnits == nil
            or state.permittedUnits[area.id] ~= true) then
            return nil, "NOT_DECIDED"
        end
    end
    if ctx.capture ~= state.capture
        or type(SoilSpotCycleCapture) ~= "table"
        or type(DURABLE_PROOFS._claimFallbackZero) ~= "function"
        or type(DURABLE_PROOFS._verifyFallbackZero) ~= "function"
        or (recheck and ctx.endedToken ~= state.fallbackEndedToken)
        or not same(ctx.commands and ctx.commands[state.key], state.command)
        or state.capture.active[state.vehicle] ~= nil
        or state.capture.terminal[state.vehicle] ~= nil
        or state.capture.nextSequence[state.vehicle]
            ~= state.captureSequence then
        return nil, "COMMAND_MISMATCH"
    end
    local farmOk, farmId = pcall(state.vehicle.getActiveFarm, state.vehicle)
    if not farmOk or farmId ~= state.farmId then
        return nil, "PERMISSION_CHANGED"
    end
    local holds = F.holdState(reg)
    if holds.migration or holds.rollback then return nil, "MIGRATION_HOLD" end
    local token = state.token
    local epoch = ctx.resolver and ctx.resolver.epoch
        and ctx.resolver.epoch() or 0
    if token.fingerprint ~= reg.geom.fingerprint
        or token.mv ~= F.membershipVersion(reg.sc)
        or token.epoch ~= epoch then return nil, "STALE_TOKEN" end
    if token.perm ~= F.permissionRevision(reg) then
        return nil, "PERMISSION_CHANGED"
    end
    for _, layer in ipairs(state.request.layers) do
        if reg.stores[layer] ~= state.stores[layer] then
            return nil, "STALE_GENERATION"
        end
    end
    for _, cell in ipairs(public.cells) do
        local key = cell.gx .. ":" .. cell.gz
        local before = state.snapshots[key]
        if before ~= nil and not DURABLE_PROOFS._matchesCellSnapshot(
            state, ctx.resolver, cell, before, postDebit) then
            return nil, "CELL_CHANGED"
        end
    end
    local method = recheck and DURABLE_PROOFS._verifyFallbackZero
        or DURABLE_PROOFS._claimFallbackZero
    local claimed, reason = method(
        state.capture, ctx.endedToken, state.vehicle,
        state.request.cycleKey.cycleSeq)
    if claimed == nil then return nil, reason end
    if state.postAdmission then
        local late = claimed.lateCommand
        if type(late) ~= "table" or type(late.units) ~= "table"
            or #late.units ~= #state.command.units
            or late.positive < 1 then
            return nil, "COMMAND_MISMATCH"
        end
        local byIndex = {}
        for _, unit in ipairs(state.command.units) do
            byIndex[unit.index] = unit
        end
        local positives = 0
        for _, sealed in ipairs(late.units) do
            local unit = byIndex[sealed.index]
            if unit == nil or unit.id ~= sealed.id
                or unit.rate ~= sealed.rate
                or not same(unit.sweep, sealed.sweep) then
                return nil, "COMMAND_MISMATCH"
            end
            if sealed.rate > 0 then positives = positives + 1 end
        end
        if positives ~= late.positive then
            return nil, "COMMAND_MISMATCH"
        end
    end
    if #claimed.units ~= admittedCount then
        return nil, "COMMAND_MISMATCH"
    end
    for _, area in ipairs(state.request.workAreas) do
        if area.actuated then
            local matched
            for _, unit in ipairs(claimed.units) do
                if unit.index == area.nativeIndex then
                    matched = unit
                    break
                end
            end
            if matched == nil or matched.workArea ~= area.workArea
                or not same(matched.sweep, area.sweep)
                or not same(nativeSweep(area.workArea), area.sweep) then
                return nil, "COMMAND_MISMATCH"
            end
        end
    end
    -- The native zero-end meter is the pre-fallback level. After the one
    -- signed drain, its old 'after' value must not be compared to current
    -- stock; the journal independently remeasures the exact source/index.
    if not postDebit and not sameEndedTankSource(state.vehicle,
        state.request.product, state.source, state.sourceIndex, claimed) then
        return nil, "PRODUCT_MISMATCH"
    end
    local wap = state.vehicle.spec_sprayer
        and state.vehicle.spec_sprayer.workAreaParameters
    if type(wap) ~= "table" or wap.isActive ~= false then
        return nil, "COMMAND_MISMATCH"
    end
    if not recheck then
        state.fallbackPrepared = true
        state.fallbackEndedToken = ctx.endedToken
        local claimToken = {}
        state.fallbackClaimToken = claimToken
        DURABLE_PROOFS[claimToken] = { fallbackClaim = true,
            state = state, handle = handle,
            reg = reg,
            ctx = ctx, mission = g_currentMission,
            reservation = claimed.journalReservation,
            source = claimed.source, index = claimed.index,
            fillType = claimed.fillType, before = claimed.before,
            sequence = claimed.sequence }
        return true, nil, claimToken, claimed.journalReservation
    end
    return true
end

function R.authorizeFallback(reg, handle, ctx)
    return checkFallback(reg, handle, ctx, false)
end

-- Recheck the private claim after any durable-intent IO and immediately
-- before a future single physical debit. This function itself never spends.
function R.revalidateFallback(reg, handle, ctx)
    return checkFallback(reg, handle, ctx, true)
end

-- Consume the journal's one-use measured outcome into the receipt's private
-- state. The returned summary is observational; only this state may supply
-- the later painter and Soil publication. No native pixels or Soil are
-- changed here, and an interrupted handoff remains an unresolved incident.
function R.acceptFallbackPhysical(reg, handle, ctx, drainToken)
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then
        return nil, "UNKNOWN_RECEIPT"
    end
    if state.fallbackPhysical ~= nil or state.public.state ~= "decided"
        or state.fallbackPrepared ~= true
        or ctx == nil or ctx.capture ~= state.capture
        or type(DURABLE_PROOFS._takeFallbackPaintReceipt)
            ~= "function" then
        return nil, "FALLBACK_PAINT_UNAVAILABLE"
    end
    local ok, physical, reason = pcall(
        DURABLE_PROOFS._takeFallbackPaintReceipt,
        drainToken, state.fallbackClaimToken)
    if not ok or type(physical) ~= "table" then
        return nil, reason or "FALLBACK_PAINT_UNAVAILABLE"
    end
    if physical.vehicle ~= state.vehicle
        or physical.source ~= state.source
        or physical.index ~= state.sourceIndex
        or physical.fillType ~= state.request.product.fillTypeIndex
        or physical.sequence ~= state.request.cycleKey.cycleSeq
        or physical.incidentId == nil
        or not finite(physical.observed) or physical.observed <= 0
        or not finite(physical.eligible) or physical.eligible <= 0
        or physical.eligible > physical.observed
        or not finite(physical.commanded)
        or physical.commanded ~= state.public.expectedCommandedLitres
        or not finite(physical.before) or not finite(physical.after)
        or physical.before - physical.after ~= physical.observed then
        state.public.state, state.public.held =
            "held", "FALLBACK_PHYSICAL_MISMATCH"
        state.public.residualLitres = finite(physical.observed)
            and physical.observed or 0
        return nil, state.public.held
    end
    state.fallbackPhysical = { source = physical.source,
        index = physical.index, fillType = physical.fillType,
        before = physical.before, after = physical.after,
        observed = physical.observed, eligible = physical.eligible,
        commanded = physical.commanded,
        fullDose = physical.fullDose == true,
        clampResidual = physical.clampResidual,
        incidentId = physical.incidentId,
        sequence = physical.sequence,
        nativeEndDt = physical.nativeEndDt,
        lineage = physical.lineage, branch = physical.branch }
    state.fallbackDrainToken = drainToken
    return { observed = physical.observed,
        eligible = physical.eligible,
        commanded = physical.commanded,
        incidentId = physical.incidentId }
end

-- Build a private native plan from the server's already-decided cells and
-- the actual suppressed end. No caller can select cells or execute the plan,
-- and this step has no native or Soil side effect. The eventual first-effect
-- consumer must repeat authority checks and journal paint consequences.
function DURABLE_PROOFS._matchesFallbackNativeUnit(state, postDebit)
    local pinned = state.fallbackNativeUnit
    if pinned == nil then return true end
    local carrier = rawget(state.source, "spec_fillUnit")
    local units = type(carrier) == "table" and rawget(carrier, "fillUnits")
    if type(units) ~= "table" or rawget(units, state.sourceIndex) ~= pinned then return false end
    local physical, claim = state.fallbackPhysical, DURABLE_PROOFS[state.fallbackClaimToken]
    local expected = postDebit and physical and physical.after or claim and claim.before
    local level, fill = rawget(pinned, "fillLevel"), rawget(pinned, "fillType")
    local product = state.request.product.fillTypeIndex
    if not finite(expected) or level ~= expected then return false end
    local unknown = type(FillType) == "table" and rawget(FillType, "UNKNOWN")
    return fill == product or postDebit and level == 0 and type(unknown) == "number"
        and fill == unknown and rawget(pinned, "lastValidFillType") == product
end

function DURABLE_PROOFS._matchesFallbackPaintRoute(state, route)
    local spec = rawget(state.vehicle, "spec_sprayer")
    return type(spec) == "table" and rawget(spec, "workAreaParameters") == route.wap
        and rawget(route.wap, "sprayType") == route.sprayType
        and rawget(route.wap, "sprayFillType") == route.fillType
        and g_sprayTypeManager == route.manager
        and HookManager == route.hooks and rawget(route.hooks, "resolveSpotNativeSprayRoute") == route.resolver
        and FSDensityMapUtil == route.density and rawget(route.density, "updateSprayArea") == route.paint
        and SoilSpotNativePainter == route.painter and rawget(route.painter, "execute") == route.execute
        and rawget(route.painter, route.prepareMethod) == route.prepare
        and (route.mineralPilot == nil
            or rawget(route.mineralPilot.resolver, "verifiedStockMineralPilot") == route.mineralPilot.approve)
        and (route.takeHerbicideResult == nil
            or rawget(route.painter, "takeHerbicideResult") == route.takeHerbicideResult
                and rawget(route.painter, "verifiedHerbicideCell") == route.verifiedHerbicideCell)
end

function DURABLE_PROOFS._verifyMineralPublication(state, ctx, phase)
    local route = state.fallbackPreflightRoute
    if route == nil or type(route.approve) ~= "function" then return false end
    local ok, approved = pcall(route.approve)
    if not ok or approved ~= true or state.public.state ~= phase
        or ctx.resolver ~= route.mineralPilot.resolver or ctx.capture ~= state.capture
        or state.capture.nextSequence[state.vehicle] ~= state.captureSequence
        or state.capture.active[state.vehicle] ~= nil or state.capture.terminal[state.vehicle] ~= nil
        or state.token.perm ~= F.permissionRevision(state.registry)
        or state.token.fingerprint ~= state.registry.geom.fingerprint
        or not DURABLE_PROOFS._matchesFallbackPaintRoute(state, route)
        or not DURABLE_PROOFS._matchesFallbackNativeUnit(state, true) then return false end
    local holds = F.holdState(state.registry)
    if holds.rollback or holds.migration then return false end
    for _, layer in ipairs(state.request.layers) do
        if state.registry.stores[layer] ~= state.stores[layer] then return false end
    end
    return true
end

function R.prepareFallbackPaint(reg, handle, ctx, preflight)
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then
        return nil, "UNKNOWN_RECEIPT"
    end
    if type(ctx) ~= "table" or ctx.isServer ~= true
        or g_server == nil or ctx.vehicle ~= state.vehicle
        or ctx.capture ~= state.capture or state.vehicle.isServer ~= true
        or state.public.state ~= "decided"
        or state.fallbackPrepared ~= true
        or (preflight == true) ~= (state.fallbackPhysical == nil)
        or (preflight ~= true and state.fallbackPaintPreflight ~= true)
        or state.fallbackPaintPlan ~= nil
        or type(DURABLE_PROOFS._verifyFallbackZero) ~= "function"
        or type(FSDensityMapUtil) ~= "table"
        or type(FSDensityMapUtil.updateSprayArea) ~= "function"
        or type(SoilSpotNativePainter) ~= "table"
        or type(SoilSpotNativePainter.prepare) ~= "function"
        or type(SoilSpotNativePainter.execute) ~= "function" then
        return nil, "FALLBACK_PAINT_UNAVAILABLE"
    end
    local units = state.source.spec_fillUnit and state.source.spec_fillUnit.fillUnits
    local nativeUnit = type(units) == "table" and rawget(units, state.sourceIndex)
    local direct = type(nativeUnit) == "table" and rawget(nativeUnit, "fillLevel") ~= nil
    local herbicide = state.herbicide
    if herbicide ~= nil and (not direct or not DURABLE_PROOFS._sameHerbicideReader(state, ctx.resolver)
        or type(herbicide.readback) ~= "function" or type(SoilSpotNativePainter.prepareHerbicide) ~= "function"
        or type(SoilSpotNativePainter.takeHerbicideResult) ~= "function" or type(herbicide.ledger) ~= "function"
        or type(SoilSpotNativePainter.verifiedHerbicideCell) ~= "function"
        or type(DURABLE_PROOFS._verifyHerbicideLedgerReady) ~= "function"
        or type(herbicide.protection) ~= "function" or state.coverage == nil) then
        return nil, "HERBICIDE_READBACK_UNAVAILABLE"
    end
    if state.fallbackNativeUnit ~= nil and (not direct or state.fallbackNativeUnit ~= nativeUnit)
        or direct and type(DURABLE_PROOFS._prepareFallbackPaintEffect) ~= "function" then
        return nil, "FALLBACK_PAINT_AUTHORITY_CHANGED"
    end
    if direct then state.fallbackNativeUnit = nativeUnit end
    if not DURABLE_PROOFS._matchesFallbackNativeUnit(state, preflight ~= true) then
        return nil, "FALLBACK_PAINT_AUTHORITY_CHANGED"
    end
    local ended = DURABLE_PROOFS._verifyFallbackZero(
        state.capture, state.fallbackEndedToken, state.vehicle,
        state.request.cycleKey.cycleSeq)
    if type(ended) ~= "table" or type(ended.units) ~= "table" then
        return nil, "FALLBACK_PAINT_AUTHORITY_CHANGED"
    end
    local captured = { vehicle = state.vehicle,
        sequence = state.request.cycleKey.cycleSeq, units = {} }
    for i, unit in ipairs(ended.units) do
        captured.units[i] = { index = unit.index,
            type = unit.workArea.type, workArea = unit.workArea,
            sweep = unit.sweep, nativeResult = { suppressed = true } }
    end
    local selected, coverageFields, coverageOrder = {}, {}, {}
    local weedCells = herbicide ~= nil and {} or nil
    for _, cell in ipairs(state.public.cells) do
        if cell.landed then
            local selectedIndex = state.landingUnits[cell.gx .. ":" .. cell.gz]
            if selectedIndex == false then return nil, "PAINT_OVERLAP_UNSUPPORTED" end
            if selectedIndex == nil then
                return nil, "FALLBACK_PAINT_AUTHORITY_CHANGED"
            end
            selected[#selected + 1] = { gx = cell.gx,
                gz = cell.gz, unitIndex = selectedIndex }
            local fieldId = cell.membership.fieldId
            if weedCells ~= nil then
                local snapshot = state.snapshots[cell.gx .. ":" .. cell.gz]
                if snapshot == nil or type(snapshot.weed) ~= "table" or snapshot.weed.eligiblePixels < 1 then
                    return nil, "HERBICIDE_READBACK_UNAVAILABLE"
                end
                weedCells[#selected] = { gx = cell.gx, gz = cell.gz, fieldId = fieldId, before = snapshot.weed }
            end
            if not coverageFields[fieldId] then
                coverageFields[fieldId] = true
                coverageOrder[#coverageOrder + 1] = fieldId
            end
        end
    end
    local readHerbicide
    if weedCells ~= nil then
        readHerbicide = function(index)
            local cell = weedCells[index]
            if cell == nil or not DURABLE_PROOFS._sameHerbicideReader(state, ctx.resolver) then return nil end
            return herbicide.readback(cell.gx, cell.gz, cell.fieldId, copy(cell.before))
        end
        if preflight then
            for index = 1, #weedCells do
                local read, result, current = pcall(readHerbicide, index)
                if not read or type(result) ~= "function" or type(current) ~= "function" then
                    return nil, "HERBICIDE_READBACK_UNAVAILABLE"
                end
                local checked, authorized = pcall(current)
                if not checked or authorized ~= true then return nil, "HERBICIDE_READBACK_UNAVAILABLE" end
            end
            local expected = state.public.expectedCommandedLitres
            local quotes, _, litresByField = DURABLE_PROOFS._previewHerbicideBudget(state, function(cell)
                if cell.landed then return expected * cell.share end
            end)
            local current, publish, staged
            if quotes then current, publish, staged = herbicide.ledger(litresByField) end
            if type(current) ~= "function" or type(publish) ~= "function" or not same(quotes, staged)
                or current() ~= true then return nil, "HERBICIDE_BUDGET_UNAVAILABLE" end
        end
    end
    if #selected == 0 then return nil, "FALLBACK_PAINT_UNAVAILABLE" end
    local coverage = state.coverage
    if coverage ~= nil then
        if ctx.resolver ~= coverage.resolver or type(coverage.ready) ~= "function"
            or type(coverage.write) ~= "function" or coverage.resolver.recordCoverage ~= coverage.write
            or coverage.resolver.coverageReady ~= coverage.ready then return nil, "SPOT_COVERAGE_UNAVAILABLE" end
        local checked, enabled = pcall(coverage.ready, coverageOrder)
        if not checked or enabled ~= true then return nil, "SPOT_COVERAGE_UNAVAILABLE" end
    end
    local wap = state.vehicle.spec_sprayer
        and state.vehicle.spec_sprayer.workAreaParameters
    if type(wap) ~= "table"
        or type(state.vehicle.getSprayerDoubledAmountActive)
            ~= "function" then
        return nil, "SPRAY_TYPE_UNAVAILABLE"
    end
    local doubledOk, doubled = pcall(
        state.vehicle.getSprayerDoubledAmountActive,
        state.vehicle, wap.sprayType)
    if not doubledOk or type(doubled) ~= "boolean" then
        return nil, "SPRAY_TYPE_UNAVAILABLE"
    end
    local mineralPilot = state.mineralRasterPilot
    local journal = SoilSpotIncidentJournal
    local pinLease = type(journal) == "table" and journal.pinIndexedPilot
    if mineralPilot ~= nil and (type(pinLease) ~= "function" or herbicide ~= nil or doubled or not direct
        or state.source ~= state.vehicle or state.request.product.sourceKind ~= "tank"
        or state.request.policy.cropTargets ~= true or #selected ~= 1 or #captured.units ~= 1
        or ctx.resolver ~= mineralPilot.resolver or type(mineralPilot.approve) ~= "function"
        or mineralPilot.resolver.verifiedStockMineralPilot ~= mineralPilot.approve
        or type(SoilSpotNativePainter.prepareMineralPilot) ~= "function") then
        return nil, "MINERAL_RASTER_UNAVAILABLE"
    end
    local prepareMethod = mineralPilot ~= nil and "prepareMineralPilot"
        or herbicide ~= nil and "prepareHerbicide" or "prepare"
    local route = { mineralPilot = mineralPilot, wap = wap, sprayType = wap.sprayType,
        fillType = wap.sprayFillType,
        manager = g_sprayTypeManager,
        hooks = HookManager,
        resolver = HookManager.resolveSpotNativeSprayRoute,
        density = FSDensityMapUtil,
        paint = FSDensityMapUtil.updateSprayArea,
        painter = SoilSpotNativePainter,
        execute = SoilSpotNativePainter.execute,
        takeHerbicideResult = herbicide ~= nil and SoilSpotNativePainter.takeHerbicideResult or nil,
        verifiedHerbicideCell = herbicide ~= nil and SoilSpotNativePainter.verifiedHerbicideCell or nil,
        prepareMethod = prepareMethod, prepare = SoilSpotNativePainter[prepareMethod] }
    local prior = state.fallbackPreflightRoute
    if prior ~= nil and (prior.wap ~= route.wap or prior.sprayType ~= route.sprayType
        or prior.fillType ~= route.fillType
        or prior.manager ~= route.manager
        or prior.hooks ~= route.hooks or prior.resolver ~= route.resolver
        or prior.density ~= route.density
        or prior.paint ~= route.paint
        or prior.painter ~= route.painter or prior.execute ~= route.execute
        or prior.takeHerbicideResult ~= route.takeHerbicideResult
        or prior.verifiedHerbicideCell ~= route.verifiedHerbicideCell
        or prior.prepareMethod ~= route.prepareMethod or prior.prepare ~= route.prepare) then
        return nil, "SPRAY_TYPE_UNAVAILABLE"
    end
    local plan, reason, routeReady
    if mineralPilot ~= nil then
        if preflight == true then
            local cell = selected[1]
            local verifyLease, leaseCurrent = pinLease(g_currentMission, state.vehicle,
                state.source, state.sourceIndex, state.request.product.fillTypeIndex)
            if type(verifyLease) ~= "function" or type(leaseCurrent) ~= "function" then
                return nil, "MINERAL_RASTER_AUTHORITY_CHANGED"
            end
            route.approve = function()
                if not verifyLease() then return false end
                local accepted, allowed = pcall(mineralPilot.approve, state.vehicle, state.sourceIndex,
                    { gx = cell.gx, gz = cell.gz, unitIndex = cell.unitIndex })
                return accepted and allowed == true and SoilSpotIncidentJournal == journal
                    and rawget(journal, "pinIndexedPilot") == pinLease and leaseCurrent()
                    and ctx.resolver == mineralPilot.resolver
                    and DURABLE_PROOFS._matchesFallbackPaintRoute(state, route)
            end
            if not route.approve() then return nil, "MINERAL_RASTER_AUTHORITY_CHANGED" end
            plan, reason, routeReady = route.prepare(state.vehicle, reg.geom, captured, selected, wap.sprayType,
                state.request.product.fillTypeIndex)
            if routeReady ~= nil then
                local mineralReady = routeReady
                routeReady = function() return mineralReady() and route.approve() end
            end
        elseif prior ~= nil then
            plan, routeReady = prior.plan, prior.ready
        end
    elseif herbicide ~= nil then
        if doubled then return nil, "SPRAY_TYPE_UNAVAILABLE" end
        plan, reason, routeReady = route.prepare(state.vehicle, reg.geom, captured, selected, wap.sprayType,
            state.request.product.fillTypeIndex, readHerbicide)
    else
        plan, reason, routeReady = route.prepare(state.vehicle, reg.geom, captured, selected, wap.sprayType,
            doubled and 2 or 1, state.request.product.fillTypeIndex)
    end
    if plan == nil then return nil, reason end
    if type(routeReady) ~= "function" or not routeReady()
        or not DURABLE_PROOFS._matchesFallbackPaintRoute(state, route) then
        return nil, "SPRAY_TYPE_UNAVAILABLE"
    end
    if herbicide ~= nil and (not DURABLE_PROOFS._sameHerbicideReader(state, ctx.resolver)
        or not DURABLE_PROOFS._matchesFallbackNativeUnit(state, preflight ~= true)) then
        return nil, "FALLBACK_PAINT_AUTHORITY_CHANGED"
    end
    if preflight == true then
        state.fallbackPreflightRoute = route
        route.ready, route.plan = routeReady, plan
        state.fallbackPaintPreflight = true
        return { cells = #selected, units = #captured.units }
    end
    state.fallbackPaintPlan = plan
    state.fallbackPaintExpectedCells = #selected
    state.fallbackPaintExecute = route.execute
    state.fallbackTakeHerbicideResult = route.takeHerbicideResult
    state.fallbackVerifiedHerbicideCell = route.verifiedHerbicideCell
    DURABLE_PROOFS._paintPlans[plan] = state
    return { cells = #selected, units = #captured.units }
end

function DURABLE_PROOFS._takeHerbicidePaintResult(state, paint)
    local take = state.fallbackTakeHerbicideResult
    if type(take) ~= "function" or type(SoilSpotNativePainter) ~= "table"
        or SoilSpotNativePainter.takeHerbicideResult ~= take then return nil end
    local ok, result = pcall(take, state.fallbackPaintPlan, state.vehicle)
    local expected = state.fallbackPaintExpectedCells
    if not ok or not dense(result, expected) or #result ~= expected then return nil end
    local consumed, counted, byCell = 0, 0, {}
    for _, cell in ipairs(state.public.cells) do
        if cell.landed then
            consumed = consumed + 1
            local key = cell.gx .. ":" .. cell.gz
            local evidence, snapshot = result[consumed], state.snapshots[key]
            if type(evidence) ~= "table" or evidence.gx ~= cell.gx or evidence.gz ~= cell.gz
                or evidence.unitIndex ~= state.landingUnits[key] or snapshot == nil or type(snapshot.weed) ~= "table"
                or evidence.weedPixels ~= snapshot.weed.eligiblePixels then return nil end
            counted = counted + evidence.weedPixels
            byCell[key] = evidence
        end
    end
    if consumed == expected and counted == paint.herbicidePixels then return result, byCell end
end
DURABLE_PROOFS._preflightFallbackPaint = R.prepareFallbackPaint

-- Captured by the painter at module composition. A forged public P.prepare
-- plan has no matching private receipt and cannot reach updateSprayArea.
function R.verifyFallbackPaintAuthority(plan, vehicle, index)
    local state = DURABLE_PROOFS._paintPlans[plan]
    if state == nil or state.fallbackPaintPlan ~= plan
        or state.vehicle ~= vehicle or not integer(index) or index < 1
        or state.fallbackPaintProcessing ~= true
        or state.public.state ~= "decided"
        or state.fallbackPhysical == nil
        or g_server == nil or g_currentMission == nil
        or type(DURABLE_PROOFS._verifyFallbackAfterDrain)
            ~= "function"
        or type(DURABLE_PROOFS._verifyFallbackPaintReady)
            ~= "function" then return false end
    if state.mineralRasterPilot ~= nil then
        local route = state.fallbackPreflightRoute
        if type(route) ~= "table" or route.plan ~= plan then return false end
        local verified, stillApproved = pcall(route.approve)
        if not verified or stillApproved ~= true
            or not DURABLE_PROOFS._matchesFallbackPaintRoute(state, route) then return false end
    end
    local claim = DURABLE_PROOFS[state.fallbackClaimToken]
    if claim == nil then return false end
    local expected = { reservation = claim.reservation,
        vehicle = state.vehicle, source = claim.source,
        index = claim.index, fillType = claim.fillType,
        before = claim.before, sequence = claim.sequence }
    local ok, current = pcall(DURABLE_PROOFS._verifyFallbackAfterDrain,
        state.fallbackClaimToken, expected)
    if not ok or current ~= true then return false end
    local physical = state.fallbackPhysical
    if physical.source ~= state.source
        or physical.index ~= state.sourceIndex
        or physical.fillType ~= state.request.product.fillTypeIndex
        or physical.sequence ~= state.request.cycleKey.cycleSeq
        or not sameEndedTankSource(state.vehicle,
            state.request.product, state.source, state.sourceIndex,
            { source = physical.source, index = physical.index,
              fillType = physical.fillType, after = physical.after }) then
        return false
    end
    if state.fallbackNativeUnit ~= nil then
        local prepare = DURABLE_PROOFS._prepareFallbackPaintEffect
        if type(prepare) ~= "function" then return false end
        local checked, entry = pcall(prepare, state.fallbackDrainToken, state.fallbackClaimToken, index)
        if not checked or type(entry) ~= "function" then return false end
        return true, entry
    end
    local live, ready = pcall(DURABLE_PROOFS._verifyFallbackPaintReady,
        state.fallbackDrainToken, state.fallbackClaimToken)
    return live and ready == true
end

-- Dormant positive vertical slice. It owns the one-use plan and publishes
-- native pixels plus Soil from the same privately measured source. The
-- unresolved journal row remains a hold until native stats/effects and a
-- durable settlement proof are composed; no gameplay caller is installed.
function R.applyFallbackPaint(reg, handle, ctx)
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then
        return nil, "UNKNOWN_RECEIPT"
    end
    if type(ctx) ~= "table" or ctx.isServer ~= true
        or g_server == nil or ctx.vehicle ~= state.vehicle
        or ctx.capture ~= state.capture
        or state.public.state ~= "decided"
        or state.fallbackPhysical == nil
        or state.fallbackPaintPlan == nil
        or state.fallbackPaintAttempted == true
        or type(SoilSpotNativePainter) ~= "table"
        or type(SoilSpotNativePainter.execute) ~= "function"
        or SoilSpotNativePainter.execute ~= state.fallbackPaintExecute
        or not integer(state.fallbackPaintExpectedCells)
        or state.fallbackPaintExpectedCells < 1 then
        return nil, "FALLBACK_PAINT_UNAVAILABLE"
    end
    -- Latch before the first mission, access or stats callback; none may
    -- reenter this handle and spend its one-use painter plan twice.
    state.fallbackPaintAttempted = true
    local physical = state.fallbackPhysical
    NEXT_EVIDENCE = NEXT_EVIDENCE + 1
    local ref = "spot-fallback-" .. NEXT_EVIDENCE
    local debitEvidence = { kind = "soilFallback",
        litres = physical.eligible,
        physicalLitres = physical.observed,
        ref = ref, source = physical.source,
        index = physical.index,
        fillTypeIndex = physical.fillType,
        sourceKind = state.request.product.sourceKind,
        sourceId = state.request.product.sourceId }
    local measured = { cycleKey = copy(state.request.cycleKey),
        fillTypeIndex = physical.fillType,
        sourceKind = state.request.product.sourceKind,
        sourceId = state.request.product.sourceId,
        litres = physical.eligible, debitedBy = "soil",
        nativeActive = false, nativeLitres = 0,
        evidence = { kind = "soilFallback",
            litres = physical.eligible, ref = ref } }
    state.public.physicalSourceLossLitres = physical.observed
    local statsOwner = DURABLE_PROOFS._paintStatsOwner(state)
    if statsOwner == nil then
        state.debitEvidence = debitEvidence
        recordDebit(state, measured, "STATS_FARM_UNAVAILABLE")
        return copy(state.public)
    end
    -- A whole-square plan is valid only for the full commanded dose. A dry
    -- short needs a separately proved reduced plan; do not paint first and
    -- discover the mismatch at Soil settlement.
    if not physical.fullDose then
        state.debitEvidence = debitEvidence
        recordDebit(state, measured, "FALLBACK_SHORT_SUPPLY")
        state.public.physicalSourceLossLitres = physical.observed
        state.public.residualLitres = physical.observed
        return copy(state.public)
    end
    local mission = g_currentMission
    local vehicle = state.vehicle
    local statsReady = type(mission) == "table"
        and type(mission.getFruitPixelsToSqm) == "function"
        and type(MathUtil) == "table"
        and type(MathUtil.areaToHa) == "function"
        and type(g_farmManager) == "table"
        and type(g_farmManager.updateFarmStats) == "function"
        and type(vehicle.updateLastWorkedArea) == "function"
        and finite(physical.nativeEndDt)
        and physical.nativeEndDt >= 0
    local pixelsOk, pixelToSqm = false, nil
    if statsReady then
        pixelsOk, pixelToSqm = pcall(
            mission.getFruitPixelsToSqm, mission)
    end
    if not statsReady or not pixelsOk
        or not finite(pixelToSqm) or pixelToSqm <= 0 then
        state.debitEvidence = debitEvidence
        recordDebit(state, measured, "STATS_UNAVAILABLE")
        return copy(state.public)
    end
    state.fallbackPaintProcessing = true
    local ok, paint, reason, detail = pcall(
        state.fallbackPaintExecute,
        state.fallbackPaintPlan, state.vehicle)
    state.fallbackPaintProcessing = false
    state.debitEvidence = debitEvidence
    if not ok or type(paint) ~= "table"
        or paint.completed ~= state.fallbackPaintExpectedCells
        or not finite(paint.total) or paint.total <= 0
        or not finite(paint.changed) or paint.changed < 0
        or paint.changed > paint.total then
        recordDebit(state, measured, "NATIVE_PAINT_FAILED")
        state.public.paintFailure = ok and reason or nil
        if not ok then
            state.public.paintFailure = "NATIVE_PAINT_EXCEPTION"
        elseif state.public.paintFailure == nil then
            state.public.paintFailure = "PAINT_REPORT_INCOMPLETE"
        end
        state.public.paintProgress = type(detail) == "table"
            and copy(detail) or nil
        return copy(state.public)
    end
    state.public.nativePaint = { changed = paint.changed,
        total = paint.total, completed = paint.completed }
    if state.mineralRasterPilot ~= nil
        and not DURABLE_PROOFS._verifyMineralPublication(state, ctx, "decided") then
        recordDebit(state, measured, "MINERAL_RASTER_AUTHORITY_CHANGED")
        return copy(state.public)
    end
    local publishHerbicideLedger
    if state.herbicide ~= nil then
        state.herbicidePaintResult, state.herbicideVerifiedCells = DURABLE_PROOFS._takeHerbicidePaintResult(state, paint)
        if state.herbicidePaintResult == nil then
            recordDebit(state, measured, "HERBICIDE_RASTER_UNVERIFIED")
            return copy(state.public)
        end
        -- Allocate the measured eligible cycle dose by the sealed delivery
        -- shares. The per-cell raster witness identifies the square, and is
        -- never reported as a separate physical meter.
        local allocated, sum = {}, 0
        for _, evidence in ipairs(state.herbicidePaintResult) do
            allocated[evidence.gx .. ":" .. evidence.gz] = true
        end
        local function measuredLitresAt(cell)
            if not allocated[cell.gx .. ":" .. cell.gz] then return nil end
            local litres = measured.litres * cell.share
            sum = sum + litres
            return litres
        end
        local quotes, _, litresByField = DURABLE_PROOFS._previewHerbicideBudget(state, measuredLitresAt)
        if quotes == nil or math.abs(sum - measured.litres) > 1e-9 then
            recordDebit(state, measured, "HERBICIDE_BUDGET_UNAVAILABLE")
            return copy(state.public)
        end
        state.public.herbicideFieldForecast = quotes
        local prepared, current, publish, staged = pcall(state.herbicide.ledger, litresByField)
        if not prepared or type(current) ~= "function" or type(publish) ~= "function" or not same(quotes, staged) then
            recordDebit(state, measured, "HERBICIDE_BUDGET_UNAVAILABLE")
            return copy(state.public)
        end
        publishHerbicideLedger = publish
    end
    paint.statOwner = statsOwner
    local endedOk, ended = pcall(DURABLE_PROOFS._verifyFallbackZero,
        state.capture, state.fallbackEndedToken,
        state.vehicle, state.request.cycleKey.cycleSeq)
    if not endedOk or type(ended) ~= "table"
        or type(ended.units) ~= "table" then
        recordDebit(state, measured, "FALLBACK_END_UNAVAILABLE")
        return copy(state.public)
    end
    local units = {}
    for i, unit in ipairs(ended.units) do
        units[i] = { index = unit.index, workArea = unit.workArea,
            sweep = unit.sweep, nativeResult = {
                suppressed = true, nativePath = false,
                changedArea = 0, totalArea = 0 } }
    end
    local paired = { units = units, meter = {
        source = physical.source, index = physical.index,
        fillType = physical.fillType, after = physical.after } }
    local settledOk, result, settleWhy = pcall(settleCore,
        reg, handle, measured, ctx, paired, paint)
    if not settledOk or result == nil then
        recordDebit(state, measured,
            settledOk and (settleWhy or "FALLBACK_SETTLEMENT_REFUSED")
                or "FALLBACK_SETTLEMENT_EXCEPTION")
        return copy(state.public)
    end
    if result.state == "held" then
        recordDebit(state, measured, result.held)
    end
    state.public.physicalSourceLossLitres = physical.observed
    state.public.physicalCommandResidualLitres = physical.observed - physical.commanded
    if result.state ~= "settled" then return copy(state.public) end
    -- Soil is committed, but farm stats and durable settlement are not yet
    -- complete. Reentrant consumers must not observe a finished receipt.
    state.public.state = "publishing"
    if publishHerbicideLedger ~= nil then
        state.herbicideLedgerPending = true
        local published, complete = pcall(publishHerbicideLedger, function()
            return DURABLE_PROOFS._herbicideLedgerPhase(state)
                and DURABLE_PROOFS._verifyHerbicideLedgerReady(state.fallbackDrainToken, state.fallbackClaimToken)
                and DURABLE_PROOFS._herbicideLedgerPhase(state)
                and DURABLE_PROOFS._sameHerbicideReader(state, ctx.resolver)
                and DURABLE_PROOFS._matchesFallbackNativeUnit(state, true)
        end)
        state.herbicideLedgerPending = nil
        if not published or complete ~= true then
            recordDebit(state, measured, "HERBICIDE_BUDGET_UNAVAILABLE")
            return copy(state.public)
        end
        state.public.herbicidePressurePublished = true
    end
    -- These are the four authoritative native end effects for a successful
    -- sprayed pass. An exception or partial result is uncertain and never
    -- retried automatically; the fallbackObserved journal stays unresolved.
    local areaOk, ha = pcall(MathUtil.areaToHa,
        paint.changed, pixelToSqm)
    local stats = { { "sprayedHectares", ha },
        { "sprayedTime", physical.nativeEndDt / 60000 },
        { "sprayUsage", physical.eligible } }
    local statsOk = areaOk and finite(ha) and ha >= 0
    local workAreaSpec = vehicle.spec_workArea
    local workedBefore = type(workAreaSpec) == "table"
        and workAreaSpec.lastWorkedArea or nil
    statsOk = statsOk and finite(workedBefore)
        and workedBefore >= -1
    for _, row in ipairs(stats) do
        if statsOk then
            local okStat, _, session = pcall(
                g_farmManager.updateFarmStats, g_farmManager,
                statsOwner, row[1], row[2])
            statsOk = okStat and finite(session)
        end
    end
    if statsOk then
        local workedOk = pcall(vehicle.updateLastWorkedArea,
            vehicle, paint.changed)
        statsOk = workedOk
            and vehicle.spec_workArea == workAreaSpec
            and workAreaSpec.lastWorkedArea
                == math.max(workedBefore, paint.changed)
    end
    if not statsOk then
        state.public.state, state.public.held =
            "held", "POSTPAINT_STATS_FAILED"
        state.public.residualLitres = physical.observed
        return copy(state.public)
    end
    local coverage = state.coverage
    if coverage ~= nil then
        local byField, order = {}, {}
        for _, cell in ipairs(state.public.cells) do
            if cell.landed then
                local id = cell.membership.fieldId
                local field = byField[id]
                if field == nil then
                    field = { points = {}, litres = 0 }
                    byField[id], order[#order + 1] = field, id
                end
                field.points[#field.points + 1] = { x = cell.cx, z = cell.cz }
                field.litres = field.litres + cell.litres
            end
        end
        for _, id in ipairs(order) do
            local field = byField[id]
            local sourceCurrent = sameEndedTankSource(vehicle, state.request.product,
                state.source, state.sourceIndex, { source = physical.source, index = physical.index,
                    fillType = physical.fillType, after = physical.after })
            local checked, allowed = pcall(DURABLE_PROOFS._verifyFallbackCoverageScope,
                state.fallbackDrainToken, state.fallbackClaimToken)
            local called, counted = false, nil
            if sourceCurrent and checked and allowed == true and ctx.resolver == coverage.resolver
                and coverage.resolver.recordCoverage == coverage.write then
                called, counted = pcall(coverage.write, id, field.points, field.litres)
            end
            if not called or counted ~= true then
                state.public.state, state.public.held = "held", "POSTPAINT_COVERAGE_FAILED"
                state.public.residualLitres = physical.observed
                return copy(state.public)
            end
        end
    end
    if publishHerbicideLedger ~= nil then
        local valid, current = pcall(DURABLE_PROOFS._verifyFallbackCoverageScope,
            state.fallbackDrainToken, state.fallbackClaimToken)
        local notified, protected = false, nil
        if valid and current == true and DURABLE_PROOFS._sameHerbicideReader(state, ctx.resolver)
            and DURABLE_PROOFS._matchesFallbackNativeUnit(state, true) then
            notified, protected = pcall(state.herbicide.protection, copy(state.public.herbicideFieldForecast))
        end
        if not notified or protected ~= true then
            state.public.state, state.public.held = "held", "POSTPAINT_PROTECTION_FAILED"
            state.public.residualLitres = physical.observed
            return copy(state.public)
        end
    end
    if not sameEndedTankSource(vehicle, state.request.product,
        state.source, state.sourceIndex, { source = physical.source,
            index = physical.index, fillType = physical.fillType,
            after = physical.after }) then
        state.public.state, state.public.held =
            "held", "POSTPAINT_SOURCE_CHANGED"
        state.public.residualLitres = physical.observed
        return copy(state.public)
    end
    if DURABLE_PROOFS._paintStatsOwner(state) ~= statsOwner then
        state.public.state, state.public.held =
            "held", "STATS_FARM_CHANGED"
        state.public.residualLitres = physical.observed
        return copy(state.public)
    end
    local validateMineral
    if state.mineralRasterPilot ~= nil then
        validateMineral = function()
            return DURABLE_PROOFS._verifyMineralPublication(state, ctx, "publishing")
        end
        if not validateMineral() then
            state.public.state, state.public.held = "held", "MINERAL_RASTER_AUTHORITY_CHANGED"
            state.public.residualLitres = physical.observed
            return copy(state.public)
        end
    end
    state.fallbackStatsCompleted = true
    state.durableProof = { mission = mission, registry = reg, verifyPublication = validateMineral,
        vehicle = vehicle, source = physical.source,
        index = physical.index, fillType = physical.fillType,
        before = physical.before, after = physical.after,
        delta = physical.observed,
        sequence = state.request.cycleKey.cycleSeq,
        lineage = physical.lineage, branch = physical.branch,
        incidentId = physical.incidentId }
    local proof = R.takeDurableProof(reg, handle)
    local written, path = pcall(
        SoilSpotIncidentJournal.writeSettlement,
        mission, physical.lineage, physical.branch,
        physical.incidentId, proof)
    if not written or type(path) ~= "string" then
        state.public.state, state.public.held =
            "held", "POSTPAINT_SETTLEMENT_FAILED"
        state.public.residualLitres = physical.observed
        return copy(state.public)
    end
    state.public.state = "settled"
    if type(vehicle.updateSprayerEffects) == "function" then
        local visualOk = pcall(vehicle.updateSprayerEffects, vehicle)
        if not visualOk then
            state.public.visualWarning = "SPRAYER_EFFECTS_FAILED"
        end
    end
    return copy(state.public)
end

-- One private end-to-settlement transaction for the eventual permanent-gate
-- controller. The caller supplies only its captured handle/context and the
-- opaque token from the exact end finalizer. Every physical mutation remains
-- owned by the signed journal and every effect remains one-use.
DURABLE_PROOFS._fallbackAuthorize = R.authorizeFallback
DURABLE_PROOFS._fallbackPreflight = R.prepareFallbackPaint
DURABLE_PROOFS._fallbackAccept = R.acceptFallbackPhysical
DURABLE_PROOFS._fallbackApply = R.applyFallbackPaint
function R.finishFallbackCycle(reg, handle, ctx)
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg then
        return nil, "UNKNOWN_RECEIPT"
    end
    if state.fallbackFinishAttempted == true
        or type(ctx) ~= "table" or ctx.capture ~= state.capture
        or ctx.vehicle ~= state.vehicle or ctx.isServer ~= true
        or state.public.state ~= "decided"
        or type(DURABLE_PROOFS._beginFallbackIntent) ~= "function"
        or type(DURABLE_PROOFS._performFallbackDrain) ~= "function" then
        return nil, "FALLBACK_CYCLE_UNAVAILABLE"
    end
    state.fallbackFinishAttempted = true
    local function refused(reason, observed, unknownPhysical)
        if state.public.state == "decided" then
            state.public.state = "held"
            state.public.held = reason or "FALLBACK_CYCLE_FAILED"
            if finite(observed) and observed > 0 then
                state.public.physicalSourceLossLitres = observed
                state.public.residualLitres = observed
            elseif unknownPhysical then
                state.public.physicalOutcomeUnknown = true
            end
        end
        return copy(state.public), state.public.held
    end
    local ok, prepared, why, claim, reservation = pcall(
        DURABLE_PROOFS._fallbackAuthorize, reg, handle, ctx)
    if not ok or prepared ~= true then
        -- Without a verified zero-native-end claim, physical consequences of
        -- the native predecessor are still unknown to this receipt.
        return refused(ok and why or "FALLBACK_PREPARE_EXCEPTION",
            nil, true)
    end
    local preflightOk, preflight, preflightWhy = pcall(
        DURABLE_PROOFS._fallbackPreflight,
        reg, handle, ctx, true)
    if not preflightOk or type(preflight) ~= "table" then
        return refused(preflightOk and preflightWhy
            or "FALLBACK_PREFLIGHT_EXCEPTION")
    end
    local intentOk, drainToken, intentWhy = pcall(
        DURABLE_PROOFS._beginFallbackIntent, reservation, claim)
    if not intentOk or drainToken == nil then
        return refused(intentOk and intentWhy or "FALLBACK_INTENT_EXCEPTION")
    end
    local drainOk, drained, drainWhy, observed = pcall(
        DURABLE_PROOFS._performFallbackDrain, drainToken)
    if not drainOk or type(drained) ~= "table" then
        return refused(drainOk and drainWhy or "FALLBACK_DRAIN_EXCEPTION",
            drainOk and observed or nil, true)
    end
    state.public.physicalSourceLossLitres = drained.observed
    local accepted, physical, physicalWhy = pcall(
        DURABLE_PROOFS._fallbackAccept,
        reg, handle, ctx, drainToken)
    if not accepted or type(physical) ~= "table" then
        return refused(accepted and physicalWhy
            or "FALLBACK_PHYSICAL_EXCEPTION", drained.observed, true)
    end
    local planned, plan, planWhy = pcall(
        DURABLE_PROOFS._fallbackPreflight,
        reg, handle, ctx)
    if not planned or type(plan) ~= "table" then
        return refused(planned and planWhy
            or "FALLBACK_PLAN_EXCEPTION", drained.observed, true)
    end
    local painted, outcome, paintWhy = pcall(
        DURABLE_PROOFS._fallbackApply,
        reg, handle, ctx)
    if not painted or type(outcome) ~= "table" then
        return refused(painted and paintWhy
            or "FALLBACK_PAINT_EXCEPTION", drained.observed, true)
    end
    return outcome
end

-- The journal captures this function at module composition. A caller-made
-- table or a later replacement of the public class entry cannot substitute
-- for the claim minted from the paired native end.
function R.verifyFallbackAuthorization(claimToken, expected)
    local row = DURABLE_PROOFS[claimToken]
    if row == nil or row.fallbackClaim ~= true or row.used
        or type(expected) ~= "table"
        or row.mission ~= g_currentMission
        or row.reg ~= row.state.registry
        or row.reservation ~= expected.reservation
        or row.state.vehicle ~= expected.vehicle
        or row.state.fallbackPaintPreflight ~= true
        or row.source ~= expected.source or row.index ~= expected.index
        or row.fillType ~= expected.fillType
        or row.before ~= expected.before
        or row.sequence ~= expected.sequence
        or (row.state.request.product.sourceKind ~= "tank"
            and row.state.request.product.sourceKind ~= "connected") then
        return false
    end
    local ok, valid = pcall(checkFallback, row.reg,
        row.handle, row.ctx, true)
    if not ok or valid ~= true then return false end
    -- The scoped mineral pilot carries the same before image across the
    -- write-ahead consume. A late approval can revalidate it, never recapture it.
    if row.state.mineralRasterPilot == nil or row.state.fallbackPreflightRoute == nil then
        local planned, summary = pcall(DURABLE_PROOFS._preflightFallbackPaint,
            row.reg, row.handle, row.ctx, true)
        if not planned or type(summary) ~= "table" then return false end
    end
    ok, valid = pcall(checkFallback, row.reg,
        row.handle, row.ctx, true)
    if not ok or valid ~= true then return false end
    if not DURABLE_PROOFS._matchesFallbackNativeUnit(row.state, false) then return false end
    local route = row.state.fallbackPreflightRoute
    if type(route) ~= "table" or not DURABLE_PROOFS._matchesFallbackPaintRoute(row.state, route) then return false end
    local function stillPaintable()
        return row.state.fallbackPreflightRoute == route
            and DURABLE_PROOFS._matchesFallbackPaintRoute(row.state, route)
            and DURABLE_PROOFS._sameHerbicideReader(row.state, row.ctx.resolver)
            and route.ready()
    end
    return true, { requested = row.state.public.expectedCommandedLitres,
        farmId = row.state.farmId,
        sourceKind = row.state.request.product.sourceKind,
        stillPaintable = stillPaintable }, row.state.fallbackNativeUnit
end
DURABLE_PROOFS._verifyFallback = R.verifyFallbackAuthorization

function R.consumeFallbackAuthorization(claimToken, expected)
    local valid, command, nativeUnit = DURABLE_PROOFS._verifyFallback(claimToken,
        expected)
    if not valid then
        return false
    end
    DURABLE_PROOFS[claimToken].used = true
    return true, command, nativeUnit
end

-- Captured by the journal at composition, so a public class-table swap
-- cannot validate a stale cycle after outcome IO and before first paint.
-- Physical source/level/product readback is checked by the journal itself.
function R.verifyFallbackAfterDrain(claimToken, expected, publicationPhase)
    local row = DURABLE_PROOFS[claimToken]
    if row == nil or row.fallbackClaim ~= true or row.used ~= true
        or type(expected) ~= "table"
        or row.mission ~= g_currentMission
        or row.reg ~= row.state.registry
        or row.reservation ~= expected.reservation
        or row.state.vehicle ~= expected.vehicle
        or row.source ~= expected.source or row.index ~= expected.index
        or row.fillType ~= expected.fillType
        or row.before ~= expected.before
        or row.sequence ~= expected.sequence then
        return false
    end
    local ok, valid = pcall(checkFallback, row.reg,
        row.handle, row.ctx, true, true, publicationPhase)
    return ok and valid == true
end
DURABLE_PROOFS._verifyFallbackAfterDrain = R.verifyFallbackAfterDrain

-- A genuine paired physical receipt and completed Soil publication are both
-- necessary to mint this one-use proof. It is an in-process link for the
-- dormant journal; it is not a persisted recovery or gameplay permit.
function R.takeDurableProof(reg, handle)
    local state = PRIVATE[handle]
    local completed = state ~= nil
        and (state.public.state == "settled"
            or state.public.state == "publishing"
                and (state.closedJournalPending == true
                    or state.fallbackPaintAttempted == true
                        and state.fallbackStatsCompleted == true))
    if not completed or state.registry ~= reg
        or state.durableProof == nil or g_server == nil
        or state.durableProof.mission ~= g_currentMission then
        return nil, "NO_SETTLEMENT_PROOF"
    end
    local token = setmetatable({}, HANDLE_META)
    DURABLE_PROOFS[token] = state.durableProof
    state.durableProof = nil
    return token
end

-- Admitted but all-closed is a genuine zero physical cycle. Publish the
-- terminal journal phase in the same owned completion path; a settled view
-- alone would strand the preceding intent/observed pair and block rearm.
function R.settleClosedAndJournal(reg, handle, ctx)
    local state = PRIVATE[handle]
    if state == nil or state.registry ~= reg or not state.postAdmission
        or state.public.state ~= "decided"
        or state.public.expectedCommandedLitres ~= 0
        or type(SoilSpotIncidentJournal) ~= "table"
        or type(DURABLE_PROOFS._writeNoAdmissionSettlement)
            ~= "function"
        or SoilSpotIncidentJournal.writeSettlement
            ~= DURABLE_PROOFS._writeNoAdmissionSettlement then
        return nil, "CLOSED_CYCLE_UNAVAILABLE"
    end
    local result, reason = R.settle(reg, handle, ctx)
    if type(result) ~= "table" or result.state ~= "settled" then
        return result, reason
    end
    local identity = state.durableProof
    if type(identity) ~= "table" or identity.delta ~= 0
        or identity.before ~= identity.after
        or type(identity.lineage) ~= "string"
        or type(identity.branch) ~= "string"
        or type(identity.incidentId) ~= "string" then
        state.public.state = "held"
        state.public.held = "JOURNAL_SETTLEMENT_UNAVAILABLE"
        return copy(state.public), state.public.held
    end
    -- The core has committed zero Soil operations, but the public terminal
    -- state is not valid until journal write/readback succeeds. Lua callbacks
    -- during IO may read this view; they must see an in-progress state.
    state.public.state = "publishing"
    state.closedJournalPending = true
    local proof = R.takeDurableProof(reg, handle)
    state.closedJournalPending = nil
    if proof == nil then
        state.public.state = "held"
        state.public.held = "JOURNAL_SETTLEMENT_UNAVAILABLE"
        return copy(state.public), state.public.held
    end
    local ok, path, writeReason = pcall(
        DURABLE_PROOFS._writeNoAdmissionSettlement,
        g_currentMission, identity.lineage, identity.branch,
        identity.incidentId, proof)
    if not ok or type(path) ~= "string" then
        state.public.state = "held"
        state.public.held = ok and writeReason
            or "JOURNAL_SETTLEMENT_FAILED"
        return copy(state.public), state.public.held
    end
    state.public.state = "settled"
    return copy(state.public)
end

function R.consumeDurableProof(token, expected)
    local saved = DURABLE_PROOFS[token]
    if saved == nil or type(expected) ~= "table"
        or saved.mission ~= g_currentMission
        or saved.vehicle ~= expected.vehicle
        or saved.source ~= expected.source
        or saved.index ~= expected.index
        or saved.fillType ~= expected.fillType
        or saved.before ~= expected.before
        or saved.after ~= expected.after
        or saved.delta ~= expected.delta
        or saved.sequence ~= expected.sequence
        or saved.lineage ~= expected.lineage
        or saved.branch ~= expected.branch
        or saved.incidentId ~= expected.incidentId then
        return false
    end
    DURABLE_PROOFS[token] = nil
    if saved.verifyPublication ~= nil then return saved.verifyPublication() end
    return true
end

-- A WorkArea loop with no admitted sprayer unit has no decision, command or
-- permit. Close only the exact private zero native end and its signed journal
-- incident; no Soil, raster, stats, stock or money effect is issued here.
function R.closeNoAdmission(capture, vehicle, closedToken)
    if g_server == nil or g_currentMission == nil
        or type(vehicle) ~= "table" or vehicle.isServer ~= true
        or type(SoilSpotCycleCapture) ~= "table"
        or type(capture) ~= "table"
        or getmetatable(capture) ~= SoilSpotCycleCapture
        or type(HookManager) ~= "table"
        or type(HookManager.sprayerSpotEndFinalizerMatches) ~= "function"
        or type(HookManager._sprayerSpotAdapter) ~= "table"
        or SoilSpotCycleCapture.endFinalizerOwner(
            HookManager._sprayerSpotAdapter.onNativeEnd) ~= capture
        or not HookManager.sprayerSpotEndFinalizerMatches(
            HookManager._sprayerSpotAdapter.onNativeEnd)
        or type(SoilSpotIncidentJournal) ~= "table"
        or type(consumeJournalReservation) ~= "function"
        or type(DURABLE_PROOFS._takeNoAdmissionReceipt) ~= "function"
        or SoilSpotCycleCapture.takePhysicalReceipt
            ~= DURABLE_PROOFS._takeNoAdmissionReceipt
        or type(DURABLE_PROOFS._writeNoAdmissionSettlement)
            ~= "function"
        or SoilSpotIncidentJournal.writeSettlement
            ~= DURABLE_PROOFS._writeNoAdmissionSettlement then
        return nil, "NO_ADMISSION_END_UNAVAILABLE"
    end
    local sequence = capture.nextSequence[vehicle]
    if not integer(sequence) or sequence < 1
        or capture.active[vehicle] ~= nil
        or capture.terminal[vehicle] ~= nil then
        return nil, "NO_ADMISSION_END_UNAVAILABLE"
    end
    local taken = DURABLE_PROOFS._takeNoAdmissionReceipt(
        capture, closedToken, vehicle, sequence, true)
    if type(taken) ~= "table" or taken.closedNoWork ~= true
        or taken.suppressionVerified ~= true
        or taken.noAdmitted ~= false
        or type(taken.units) ~= "table" or #taken.units ~= 0
        or type(taken.meter) ~= "table"
        or taken.journalReservation == nil then
        return nil, "NO_ADMISSION_END_UNAVAILABLE"
    end
    local meter = taken.meter
    if meter.commanded ~= 0 or meter.delta ~= 0
        or meter.clampResidual ~= 0 or meter.nativeActive ~= false
        or not finite(meter.before) or meter.before < 0
        or meter.after ~= meter.before
        or not sameEndedTankSource(vehicle,
            { fillTypeIndex = meter.fillType },
            meter.source, meter.index, meter) then
        return nil, "NO_ADMISSION_END_UNAVAILABLE"
    end
    local ok, identity = pcall(consumeJournalReservation,
        taken.journalReservation, {
            vehicle = vehicle, source = meter.source,
            index = meter.index, fillType = meter.fillType,
            sequence = sequence, before = meter.before,
            after = meter.after, delta = 0 })
    if not ok or type(identity) ~= "table" then
        return nil, "JOURNAL_RESERVATION_REQUIRED"
    end
    local proof = setmetatable({}, HANDLE_META)
    DURABLE_PROOFS[proof] = { mission = g_currentMission,
        vehicle = vehicle, source = meter.source,
        index = meter.index, fillType = meter.fillType,
        before = meter.before, after = meter.after, delta = 0,
        sequence = sequence, lineage = identity.lineage,
        branch = identity.branch, incidentId = identity.incidentId }
    local savedOk, saved, reason = pcall(
        DURABLE_PROOFS._writeNoAdmissionSettlement,
        g_currentMission, identity.lineage, identity.branch,
        identity.incidentId, proof)
    if not savedOk or saved == nil then
        return nil, savedOk and reason or "JOURNAL_SETTLEMENT_FAILED"
    end
    return { state = "settled", physicalSourceLossLitres = 0,
        debit = { litres = 0, by = "native" }, writes = 0,
        soilCredit = 0, incidentId = identity.incidentId }
end

-- A live caller has only the paired end path. Historical test fixtures can
-- inspect the private core without exporting a caller-measurement API.
R.settle = R.settlePhysical
if type(SoilSpotIncidentJournal) == "table"
    and type(SoilSpotIncidentJournal.bindFallbackAuthorization)
        == "function" then
    SoilSpotIncidentJournal.bindFallbackAuthorization(
        R.verifyFallbackAuthorization, R.consumeFallbackAuthorization,
        R.verifyFallbackAfterDrain)
end
end -- module-private scope; the test runner concatenates loads into one Lua chunk
