-- 2 m Phase 2, slice C: the APPLICATION-RECEIPT GATE (a design and test checkpoint),
-- corrected through the D2 owner-policy model migration. Native per-area capture remains a production gate.
-- (QUEUE-20261130-BRIAN-SOIL-2M-P2C-GEORGE-GATE. The dormant receipt now exists;
-- independent source review and the real controller lifecycle remain open.)
--
-- WHAT THIS BAR IS. The contract for ONE server-owned per-cycle application receipt, written BEFORE
-- the module existed. A cycle is one sprayer or spreader pass of one product from one source. The
-- receipt ties, in one object: the product and its source, a sample token, the store identity and
-- fine generation of every layer it may touch, the membership version, the permission revision and the
-- resolver epoch it decided under, each server-admitted WorkArea's swept 2 m cells, the proposed
-- 2 m SOIL-CREDIT allocation per WorkArea, the physical DEBIT, the soil CREDIT and the UNCREDITED
-- litres. The original red was the named absence of src/grid/SoilApplicationReceipt.lua;
-- the module is now on this bar's load line. Presence-safe checks still fail by name if it is removed.
--
-- WHAT THIS BAR IS NOT. It does not cut a gameplay consumer over, retire a path or claim 2 m gameplay.
-- The gate id 2M-P2CDE-ACTIVATION stands: the six at-cutover retirements stay
-- LIVE and no production consumer reads this receipt until D (committed save bundle) and E (MP snapshot
-- and delta) are reconciled in the SAME tree. Nothing here is a native-engine claim: it is source,
-- tests and a model run under fengari.
--
-- WHAT CHANGED FROM THE FIRST CHECKPOINT (the seven material corrections, each a named group below)
--   1. PHYSICAL APPLICATION IS NOT AGRONOMIC NEED. A server-admitted independent unit closes when
--      all known squares need no treatment, or needy ground shares it with unknown/unsupported
--      ground. An open indivisible unit deposits on every supported swept square, including one
--      already at target. A closed unit has zero spend and effect. (R1, D2)
--   2. THE SWEPT CELLS COME FROM THE ACTUAL WORK-AREA PARALLELOGRAM, never from a section centre: a
--      convex clip against each 2 m cell with an exact overlap area. (R5-SWEEP-*)
--   3. OWNERSHIP AND GEOMETRY INVALIDATION IS BOUND. Parcel ownership is never field membership, gaps
--      stay withheld, and the real SoilFertilitySystem:onFieldOwnershipChanged hook (sale and
--      acquisition) is driven by its own test file, not by the model's direct notePermissionChange.
--   4. A REAL ATOMIC STORE TRANSACTION. The receipt's membership and layer writes commit together or
--      leave the exact prior state, through applyBatch (the in-bar batch is a sufficiency proof; the
--      production primitive waits for review and never reuses the save machinery). (R10)
--   5. EVERY DECISION INPUT IS COMPARE-AND-SWAPPED per cell, with the membership version, never one
--      global counter. A cell that moves into or out of the target, a crop or growth change and an
--      owner change all hold; an unrelated cell change does NOT. (R11)
--   6. A DERIVED OR COARSE BASELINE (exact=false) IS UNKNOWN until P2-D, never treated as measured. (R4)
--   7. THE LAYER DOMAIN IS the established min, max and 254-step quantisation rule, applied
--      deterministically with boundary, overflow, negative-effect and non-finite controls. (R7)
--
-- HOW THE RED IS BUILT (so the bar can be trusted, not only read)
--   * Every contract row is a function of an API. It runs three ways: against the REAL module (RED by
--     named absence today), against an in-bar REFERENCE MODEL written on top of the real, accepted P2-B
--     store (every row GREEN, which proves the bar is satisfiable and that the store primitives it leans
--     on exist), and against FAULT MODELS, each one wrong in exactly one named way, which must each be
--     refused by the rows that name them. The old design is itself one of those faults (centre sample,
--     deficit weights, a shared global counter, no batch) and the new rows fail it.
--   * The reference model is NOT the design's production code.
--
-- GROUPS
--   C    controls that PASS now: the stub inventory selects its six fixture carrier layers, the store
--        facts the receipt rests on (membership and entry budgets, exact aggregate bytes, a loadBundle
--        replaces the store objects, an autosave raises no hold, the hold bits are real), the sweep
--        oracle against hand-computed areas, and the layer-domain rule.
--   R1   opposing adjacent 2 m cells decided in ONE pass, allocation by swept area, credit is not a valve.
--   R2   a client may not decide, set a rate, name a field or apply; a closed request schema.
--   R3   the closed refusal table (38 codes: 22 reject, 9 withhold, 7 hold), every code distinct.
--   R4   no silent old-scalar fallback; an unknown or derived baseline is withheld, never inherited.
--   R5   the swept-cell enumeration, real membership provenance and the invalidation causes.
--   R6   the farmland domain read from SERVER map data (non-dense ids), validated before any write.
--   R7   the receipt ties it all; the layer domain; the write is all-or-none; the view is a copy.
--   R8   the controls that stay SEPARATELY identified: 1154 debit, 1174 one cycle key (a counter, never
--        g_time), 1175 native credit, and George Q13 (wap.isActive is not debit evidence).
--   R9   the barrier and D/E strictness: the receipt never calls loadRecord, loadBundle, recoverBundle
--        or acknowledgeHold; a held migration is a direct bar row and stays visible.
--   R10  the atomic store transaction.
--   R11  per-cell compare-and-swap of every decision input.
--   R12  the rollback hold (a direct row, never acknowledged), an autosave alone does not hold, and a
--        store replacement makes the receipt stale and the debit is never replayed.
--   M    the reference model passes EVERY row above.
--   F    fault models: each deliberately wrong in one named way, each refused by its named rows.
--
-- MEASUREMENT REGIME, STATED WITH THE FIGURES. This runs under fengari (Lua 5.3 in JavaScript), not the
-- engine's C Lua 5.1. It tests decisions, writes and refusals of the store at 2 m on the 2048 m test
-- map. It does NOT measure heap, native fruit-read cost per cell, real boom geometry, or real farmland
-- ids on 1.25.1. Those are the open native questions in DESIGN.md. The model is written Lua 5.1 style.
--
-- The load line is the store alone. The inventory is NOT loaded: a stub of the same global (only six of
-- the real inventory's twenty fine-authority carrier layers plus four non-carriers, the predicate
-- copied) is built in this file, and the Node gate compares each stub row to the real inventory row of
-- the same name, so a drift is a red check. Keeping the inventory and the value-map module off this
-- bar's text is what keeps the accepted P2-A and P2-B selections exactly what they were. The layer
-- domain table below is a copy that the Node gate compares to the real value maps.
--!load: src/grid/SoilFineGrid.lua, src/target/SoilSpotCycleCapture.lua, src/grid/SoilApplicationReceipt.lua

local FG = SoilFineGrid

-- T.ok takes a BOOLEAN. A row handed a function VALUE is truthy and passes without running its
-- body. chk runs the body and turns a raise into a FAIL carrying the error text, so a missing
-- module fails the row by name instead of aborting the bar.
local function chk(fn, ...)
  local ok, res = pcall(fn, ...)
  if not ok then return nil, "raised: " .. tostring(res) end
  return res == true, "returned " .. tostring(res)
end

local function fail(msg) error(msg, 0) end
local function expect(cond, msg) if not cond then error(msg, 0) end end
local function short(v)
  local t = tostring(v)
  if #t > 60 then t = string.sub(t, 1, 57) .. "..." end
  return t
end
local function expectEq(got, want, what)
  if got ~= want then error(tostring(what) .. ": got " .. short(got) .. " want " .. short(want), 0) end
end
local function near(a, b)
  return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= 1e-9 * (1 + math.abs(b))
end
local function expectNear(got, want, what)
  if not near(got, want) then error(tostring(what) .. ": got " .. tostring(got) .. " want ~" .. tostring(want), 0) end
end

local function sortedKeys(set)
  local out = {}
  for k in pairs(set) do out[#out + 1] = k end
  table.sort(out)
  return out
end

local function deepCopy(v, seen)
  if type(v) ~= "table" then return v end
  seen = seen or {}
  if seen[v] then return seen[v] end
  local out = {}
  seen[v] = out
  for k, x in pairs(v) do out[deepCopy(k, seen)] = deepCopy(x, seen) end
  return out
end

-- Presence-safe access to the module. When it is absent every row that needs it raises
-- ABSENT:<name>, so absence is a named FAIL and never a vacuous pass.
local function realApi()
  if type(SoilApplicationReceipt) ~= "table" then
    error("ABSENT:SoilApplicationReceipt (src/grid/SoilApplicationReceipt.lua is not created yet)", 0)
  end
  return SoilApplicationReceipt
end

local function need(api, name)
  local f = (type(api) == "table") and api[name] or nil
  if type(f) ~= "function" then error("ABSENT:" .. name, 0) end
  return f
end


-- ---------------------------------------------------------------------------------------------
-- THE SPEC: the closed refusal table and the request bounds. The real module must reproduce the
-- codes and levels exactly (R3-TABLE). reject: the call is refused whole and nothing changes.
-- withhold: one CELL is left out of the SOIL CREDIT of the cycle: nothing is written for it, and it
-- is named in the receipt. It says NOTHING about the sprayer: the litres that physically landed on
-- a withheld cell are still counted, as UNCREDITED litres. hold: the cycle is HELD after the
-- physical debit, so the debit is recorded and nothing is written.
-- The three IDENTITY codes are the vocabulary for the server's farmland DOMAIN (the set of real
-- farmland ids read from the map data, never from a client): FARMLAND_DOMAIN_INVALID is a malformed domain
-- answer, FARMLAND_DOMAIN_UNAVAILABLE is no domain at all and FARMLAND_ID_EXCEEDS_CARRIER is a map
-- id the sidecar width cannot hold.
-- ---------------------------------------------------------------------------------------------
local SPEC = {
  NOT_SERVER = "reject", CLIENT_AUTHORITY = "reject", CLIENT_FIELD = "reject", BAD_REQUEST = "reject",
  UNKNOWN_POLICY = "reject", UNKNOWN_LAYER = "reject", UNKNOWN_RECEIPT = "reject",
  ALREADY_SETTLED = "reject", NOT_DECIDED = "reject", CYCLE_MISMATCH = "reject",
  PRODUCT_MISMATCH = "reject", OVER_CREDIT = "reject", FARMLAND_DOMAIN_INVALID = "reject",
  FARMLAND_DOMAIN_UNAVAILABLE = "reject", FARMLAND_ID_EXCEEDS_CARRIER = "reject",
  BAD_REGISTRY = "reject", BAD_MEASURE = "reject", DUPLICATE_CYCLE = "reject",
  DOUBLE_DEBIT = "reject", NATIVE_INACTIVE = "reject", SWEEP_BOUNDS = "reject",
  NO_DEBIT_EVIDENCE = "reject",
  UNKNOWN_MEMBERSHIP = "withhold", AMBIGUOUS_MEMBERSHIP = "withhold", OFF_FIELD = "withhold",
  UNKNOWN_GEOMETRY = "withhold", RESYNCING = "withhold", UNKNOWN_VALUE = "withhold",
  UNKNOWN_CROP = "withhold", AMBIGUOUS_CROP = "withhold", FARMLAND_ID_RANGE = "withhold",
  STALE_TOKEN = "hold", STALE_GENERATION = "hold", PERMISSION_CHANGED = "hold",
  CELL_CHANGED = "hold", MIGRATION_HOLD = "hold", ROLLBACK_HOLD = "hold", WRITE_REFUSED = "hold",
  MEASUREMENT_MISMATCH = "hold",
}
local BEHAVIOUR = {
  reject = "refused whole: no state is created or changed and no litre is recorded",
  withhold = "named in the receipt without a write or credit; an indivisible unit sharing it with needy ground closes with zero spend",
  hold = "held after the physical debit: the debit is recorded, nothing is written, the cause stays visible",
}
-- workAreas: boom workAreas of one pass. cellsPerSection: 2 m cells one work-area parallelogram may
-- intersect. cells: the entries over the whole request. bboxCells: the cell count of the bounding
-- box of ONE parallelogram, checked BEFORE any cell is enumerated.
local LIMITS = { workAreas = 16, cellsPerSection = 256, cells = 1024, bboxCells = 4096 }

local function isInt(x)
  return type(x) == "number" and x == x and x > -1e15 and x < 1e15 and math.floor(x) == x
end
local function isFin(x)
  return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

-- ---------------------------------------------------------------------------------------------
-- THE LAYER DOMAIN. Copied from the shipped value-map module (its layer definitions, encode and decode) and
-- cross-checked against it by the Node gate, so a drift is a red check. A written value is
-- CLAMPED to [min, max] and then QUANTISED to the map's 254 steps, the rule the value map already
-- applies. rawFloor is a display floor of the raw byte and is NOT part of this value domain (an
-- open point in DESIGN.md). Every value the receipt writes goes through Q. An infinite sum is
-- clamped like any other out-of-range value; only NaN has no answer.
-- ---------------------------------------------------------------------------------------------
local DOMAIN = {
  nitrogen = { min = 0, max = 100 }, phosphorus = { min = 0, max = 100 },
  potassium = { min = 0, max = 100 }, pH = { min = 5.0, max = 7.5 },
  pestPressure = { min = 0, max = 100 }, diseasePressure = { min = 0, max = 100 },
}
local RAW_MIN, RAW_SPAN = 1, 254
local function Q(layer, v)
  local d = DOMAIN[layer]
  if d == nil or v ~= v or type(v) ~= "number" then return nil end
  if v < d.min then v = d.min elseif v > d.max then v = d.max end
  local raw = RAW_MIN + math.floor((v - d.min) / (d.max - d.min) * RAW_SPAN + 0.5)
  return d.min + (raw - RAW_MIN) / RAW_SPAN * (d.max - d.min)
end

-- ---------------------------------------------------------------------------------------------
-- THE SWEEP: the 2 m cells ONE work-area parallelogram intersects, with the overlap AREA of each.
-- The engine builds one parallelogram per work area from three nodes (start, width, height); the
-- fourth corner is width + height - start. Every intersected cell comes from a convex clip of that
-- parallelogram against the cell square, so a cell the sweep only grazes is a cell, and a cell it
-- does not touch is not. Cells off the grid are LISTED (onMap = false) because litres land there
-- too. A section's centre is NEVER the authority for the cells it swept.
-- ---------------------------------------------------------------------------------------------
local function clipAxis(poly, ax, bound, ge)
  local out, n = {}, #poly
  for i = 1, n do
    local a, b = poly[i], poly[i % n + 1]
    local da, db = a[ax] - bound, b[ax] - bound
    if not ge then da, db = -da, -db end
    local ina, inb = da >= 0, db >= 0
    if ina then out[#out + 1] = a end
    if ina ~= inb then
      local t = da / (da - db)
      out[#out + 1] = { x = a.x + (b.x - a.x) * t, z = a.z + (b.z - a.z) * t }
    end
  end
  return out
end

local function polyArea(poly)
  local s = 0
  for i = 1, #poly do
    local a, b = poly[i], poly[i % #poly + 1]
    s = s + (a.x * b.z - b.x * a.z)
  end
  return math.abs(s) / 2
end

local function sweepCells(F, geom, sw, unbounded)
  local s, w, h = sw.start, sw.width, sw.height
  local poly = {
    { x = s.x, z = s.z }, { x = w.x, z = w.z },
    { x = w.x + h.x - s.x, z = w.z + h.z - s.z }, { x = h.x, z = h.z },
  }
  local total = polyArea(poly)
  if not isFin(total) or total < 1e-6 then return nil, "BAD_REQUEST" end
  local cs = geom.cellSize
  local ox = F.cellCentre(geom, 0, 0) - cs / 2
  local oz = select(2, F.cellCentre(geom, 0, 0)) - cs / 2
  local minx, maxx, minz, maxz = math.huge, -math.huge, math.huge, -math.huge
  for _, p in ipairs(poly) do
    if p.x < minx then minx = p.x end
    if p.x > maxx then maxx = p.x end
    if p.z < minz then minz = p.z end
    if p.z > maxz then maxz = p.z end
  end
  local gx0, gx1 = math.floor((minx - ox) / cs), math.floor((maxx - ox) / cs)
  local gz0, gz1 = math.floor((minz - oz) / cs), math.floor((maxz - oz) / cs)
  local nbox = (gx1 - gx0 + 1) * (gz1 - gz0 + 1)
  if not isFin(nbox) or (nbox > LIMITS.bboxCells and not unbounded) then return nil, "SWEEP_BOUNDS" end
  local cells = {}
  for gx = gx0, gx1 do
    for gz = gz0, gz1 do
      local x0, z0 = ox + gx * cs, oz + gz * cs
      local p = clipAxis(clipAxis(clipAxis(clipAxis(poly, "x", x0, true), "x", x0 + cs, false), "z", z0, true), "z", z0 + cs, false)
      local a = (#p >= 3) and polyArea(p) or 0
      if a > 1e-9 then cells[#cells + 1] = { gx = gx, gz = gz, area = a } end
    end
  end
  if #cells > LIMITS.cellsPerSection and not unbounded then return nil, "SWEEP_BOUNDS" end
  return { cells = cells, area = total }
end

-- ---------------------------------------------------------------------------------------------
-- The stub inventory. The SAME global the store's registry reads (getsFineGridStore and rows), so
-- the real registry builds from it. The predicate is COPIED from the real one: kind "layer" AND
-- disposition "fine-authority". The per-cell record row cd15 also carries fine-authority and is
-- NOT a carrier, because a rule keyed on disposition alone would sweep it in. The real inventory
-- has TWENTY fine-authority layers; this fixture keeps the six a receipt effect or policy names
-- here (nitrogen, phosphorus, potassium, pH, pestPressure, diseasePressure), so it is a SUBSET of
-- the real carrier set and never a different one. The Node gate compares each of these ten rows
-- (name, kind, disposition) to the real inventory row of the same name, so the stub cannot drift
-- quietly.
-- ---------------------------------------------------------------------------------------------
local function invRow(name, kind, disposition) return { name = name, kind = kind, disposition = disposition } end
local STUB_ROWS = {
  invRow("nitrogen", "layer", "fine-authority"), invRow("phosphorus", "layer", "fine-authority"),
  invRow("potassium", "layer", "fine-authority"), invRow("pH", "layer", "fine-authority"),
  invRow("pestPressure", "layer", "fine-authority"), invRow("diseasePressure", "layer", "fine-authority"),
  invRow("zoneData", "zone", "derived-view"), invRow("cd15", "record", "fine-authority"),
  invRow("fieldScalars", "scalar", "derived-view"), invRow("nativeWeedMap", "native-map", "native-authority"),
}
local CARRIERS = { "diseasePressure", "nitrogen", "pH", "pestPressure", "phosphorus", "potassium" }
AuthorityDisposition = {
  rows = STUB_ROWS,
  getsFineGridStore = function(row)
    return type(row) == "table" and row.kind == "layer" and row.disposition == "fine-authority"
  end,
}

-- ---------------------------------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------------------------------
local FILL, SOURCE_ID = 7, "tank-A"
-- The farmland ids of the fixture map: NON-DENSE on purpose (1..12 and 40, a hole from 13 to 39),
-- because a real map's ids are not dense. The server reads them from g_farmlandManager (never from a
-- client) and the resolver below stands in for that read.
local MAP_IDS = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 40 }

-- The resolver is the server's answer to "which field is this 2 m cell", "which crop (and growth)
-- is on it" and "which farmland ids exist". It is a STUB of what the production sampler will be;
-- this bar fixes only the SHAPE of its answers and what the receipt does with each.
local function newResolver()
  local R = { cells = {}, crops = {}, ep = 1, calls = 0, cropCalls = 0, domainCalls = 0, domainIds = {} }
  for _, id in ipairs(MAP_IDS) do R.domainIds[id] = true end
  local function k(gx, gz) return gx .. ":" .. gz end
  function R.resolve(gx, gz)
    R.calls = R.calls + 1
    return R.cells[k(gx, gz)] or { kind = "unknown" }
  end
  function R.cropAt(gx, gz)
    R.cropCalls = R.cropCalls + 1
    return R.crops[k(gx, gz)] or { kind = "unknown" }
  end
  function R.epoch() return R.ep end
  function R.farmlandDomain()
    R.domainCalls = R.domainCalls + 1
    if R.domainAnswer ~= nil then return R.domainAnswer end
    local ids = {}
    for id in pairs(R.domainIds) do ids[id] = true end
    return { ids = ids }
  end
  function R.field(gx, gz, farmlandId) R.cells[k(gx, gz)] = { kind = "field", farmlandId = farmlandId } end
  function R.answer(gx, gz, t) R.cells[k(gx, gz)] = t end
  function R.crop(gx, gz, fruitIndex, growth)
    R.crops[k(gx, gz)] = { kind = "crop", fruitIndex = fruitIndex, growth = growth or 3 }
  end
  function R.cropAnswer(gx, gz, t) R.crops[k(gx, gz)] = t end
  return R
end

local function newWorld(o)
  o = o or {}
  local geom = FG.resolveGeometry(o.terrain or 2048)
  if geom == nil then fail("fixture: no geometry") end
  local reg, why = FG.newAuthorityStores(geom, STUB_ROWS, o.channels and { membershipChannels = o.channels } or nil)
  if reg == nil then fail("fixture: no registry (" .. tostring(why) .. ")") end
  local W = { geom = geom, reg = reg, seq = 0, res = newResolver(), areaIndexByLabel = {}, nextAreaIndex = 0 }
  g_server = g_server or {}
  WorkAreaType = { SPRAYER = 1 }
  getWorldTranslation = function(node) return node.x, 0, node.z end
  W.vehicle = { id = SOURCE_ID, isServer = true,
    spec_workArea = { workAreas = {} },
    getActiveFarm = function() return 5 end,
    getIsAccessibleAtWorldPosition = function() return true end,
    getFillUnitFillType = function(self) return self.fillType or FILL end,
    getFillUnitFillLevel = function(self) return self.level or 100 end }
  W.vehicle.spec_sprayer = { workAreaParameters = {
    sprayVehicle = W.vehicle, sprayVehicleFillUnitIndex = 1,
    sprayFillType = FILL } }
  HookManager = { SPRAYER_GATE_SITE = "sprayer overlap gate",
    workAreaRecord = function(area) return area._gate end }
  W.ctx = { isServer = true, vehicle = W.vehicle,
    resolver = W.res, admissions = {} }
  local cs = geom.cellSize
  local ox = FG.cellCentre(geom, 0, 0) - cs / 2
  local oz = select(2, FG.cellCentre(geom, 0, 0)) - cs / 2

  -- A cell the store already knows: its field and its MEASURED value on one layer.
  function W.put(layer, gx, gz, fieldId, value)
    local s = reg.stores[layer]
    if s == nil then fail("fixture: no layer " .. tostring(layer)) end
    local okm, whym = FG.setMembership(s, gx, gz, fieldId)
    if not okm then fail("fixture: setMembership " .. tostring(whym)) end
    if not FG.set(s, gx, gz, value, fieldId) then fail("fixture: set refused at " .. gx .. "," .. gz) end
  end
  -- A cell whose value on a layer is only a COARSE legacy baseline (derived, not measured): the
  -- field owns the cell, and the layer answers from a 4 m record that covers it.
  function W.coarse(layer, gx, gz, fieldId, value)
    local s = reg.stores[layer]
    local okm = FG.setMembership(s, gx, gz, fieldId)
    if not okm then fail("fixture: coarse setMembership refused") end
    local sess, why2 = FG.beginImport(s, { fieldId = fieldId, layer = layer, coarseSize = 4, origin = "CENTRED", gridSource = "fixture-4m" })
    if sess == nil then fail("fixture: beginImport " .. tostring(why2)) end
    FG.addLegacyCell(sess, math.floor(gx / 2), math.floor(gz / 2), value)
    local n, why3 = FG.commitImport(s, sess)
    if n == nil then fail("fixture: commitImport " .. tostring(why3)) end
    if not FG.isDerived(s, gx, gz) then fail("fixture: the cell is not derived") end
  end
  -- Drop every membership entry and keep every VALUE. This is the real plough or geometry-reload
  -- state: the cells are still measured, but nothing says which field they belong to until the
  -- server re-derives it.
  function W.forget(cause)
    local ok = FG.invalidateMembershipAll(reg, cause or "geometry")
    if not ok then fail("fixture: invalidateMembershipAll refused") end
  end
  function W.get(layer, gx, gz) return FG.get(reg.stores[layer], gx, gz) end
  function W.owner(gx, gz) return FG.membershipOf(reg.stores[CARRIERS[1]], gx, gz) end
  function W.centre(gx, gz) return FG.cellCentre(geom, gx, gz) end

  -- A work-area parallelogram, and the rectangle that covers exactly the cells gx0..gx1 by gz0..gz1.
  function W.poly(id, start, width, height, o2)
    if W.areaIndexByLabel[id] == nil then
      W.nextAreaIndex = W.nextAreaIndex + 1
      W.areaIndexByLabel[id] = W.nextAreaIndex
    end
    local s = { id = id, nativeIndex = W.areaIndexByLabel[id], actuated = true, sweep = {
      start = { x = start[1], z = start[2] }, width = { x = width[1], z = width[2] },
      height = { x = height[1], z = height[2] } } }
    if o2 and o2.actuated ~= nil then s.actuated = o2.actuated end
    if o2 and o2.sectionIndex ~= nil then s.sectionIndex = o2.sectionIndex end
    return s
  end
  function W.rect(id, gx0, gz0, gx1, gz1, o2)
    local x0, z0 = ox + gx0 * cs, oz + gz0 * cs
    local x1, z1 = ox + (gx1 + 1) * cs, oz + (gz1 + 1) * cs
    return W.poly(id, { x0, z0 }, { x1, z0 }, { x0, z1 }, o2)
  end
  function W.sec(id, cells, o2)
    local gx0, gz0, gx1, gz1 = math.huge, math.huge, -math.huge, -math.huge
    for _, c in ipairs(cells) do
      gx0, gz0 = math.min(gx0, c.gx), math.min(gz0, c.gz)
      gx1, gz1 = math.max(gx1, c.gx), math.max(gz1, c.gz)
    end
    if (gx1 - gx0 + 1) * (gz1 - gz0 + 1) ~= #cells then fail("fixture: the cells of " .. id .. " are not a rectangle") end
    return W.rect(id, gx0, gz0, gx1, gz1, o2)
  end
  function W.req(o2)
    o2 = o2 or {}
    W.seq = W.seq + 1
    local vehicleKey, cycleSeq = o2.vehicle or "veh-1", o2.seq or W.seq
    local capture = SoilSpotCycleCapture.new()
    W.ctx.capture, W.ctx.endedToken = capture, nil
    local areas = o2.workAreas and deepCopy(o2.workAreas) or nil
    -- Fixture-only stand-in for WorkArea's server per-area processing callback.
    -- The public request loses its actuated flag; open reads the cycle-scoped
    -- completed admission record, never the configured/onStart snapshot.
    local admission = { vehicleKey = vehicleKey, cycleSeq = cycleSeq, phase = "prepared",
      vehicle = W.vehicle, prepared = {},
      processed = {}, early = {}, earlySweeps = {} }
    W.vehicle.id = o2.sourceId or SOURCE_ID
    W.vehicle.spec_sprayer.workAreaParameters.sprayFillType = o2.fill or FILL
    W.vehicle.fillType = o2.fill or FILL
    local commandedUnits = {}
    for _, s in ipairs(areas or {}) do
      local label = s.id
      local index = s.nativeIndex or W.areaIndexByLabel[s.id]
      if index ~= nil then
        local stableId = vehicleKey .. ":" .. index
        if o2.commandUnits and o2.commandUnits[label] ~= nil then
          commandedUnits[#commandedUnits + 1] = { id = stableId, index = index,
            sweep = deepCopy(s.sweep), rate = o2.commandUnits[label], revision = 1 }
        end
        admission.early[stableId] = true
        admission.earlySweeps[stableId] = deepCopy(s.sweep)
        local realWorkArea = { index = index, type = 1,
          functionName = "processSprayerArea", start = s.sweep.start,
          width = s.sweep.width, height = s.sweep.height }
        local gate = { active = true, site = HookManager.SPRAYER_GATE_SITE,
          wrapper = function() end, predecessor = function() end }
        realWorkArea._gate = gate
        realWorkArea.processingFunction = gate.wrapper
        W.vehicle.spec_workArea.workAreas[index] = realWorkArea
        if s.actuated == true then
          admission.prepared[stableId] = { workArea = realWorkArea }
          admission.processed[stableId] = { sweep = deepCopy(s.sweep) }
        end
        s.id, s.nativeIndex, s.actuated = stableId, index, nil
      end
    end
    local gateSet = {}
    for index, live in ipairs(W.vehicle.spec_workArea.workAreas) do
      gateSet[index] = live._gate
    end
    if type(cycleSeq) == "number" and cycleSeq >= 1
        and cycleSeq % 1 == 0 then
      local attached, attachWhy = capture:attachAdmissions(W.vehicle, gateSet)
      if attached ~= true then
        fail("fixture: permanent admission attach " .. tostring(attachWhy))
      end
      capture.nextSequence[W.vehicle] = cycleSeq - 1
      capture:begin(W.vehicle)
    end
    W.ctx.admissions[vehicleKey .. "\0" .. cycleSeq] = admission
    W.ctx.workArea = W.vehicle.spec_workArea.workAreas[areas and areas[1] and areas[1].nativeIndex or 1]
    if o2.commandUnits ~= nil then
      W.ctx.commands = W.ctx.commands or {}
      W.ctx.commands[vehicleKey .. "\0" .. cycleSeq] = {
        unit = "L_PER_M2", revision = 1,
        vehicleKey = vehicleKey, cycleSeq = cycleSeq,
        fillTypeIndex = o2.fill or FILL,
        sourceKind = o2.sourceKind or "tank", sourceId = o2.sourceId or SOURCE_ID,
        units = commandedUnits,
      }
    end
    return {
      cycleKey = { vehicleKey = vehicleKey, cycleSeq = cycleSeq },
      product = { fillTypeIndex = o2.fill or FILL, sourceKind = o2.sourceKind or "tank", sourceId = o2.sourceId or SOURCE_ID },
      policy = o2.policy or { kind = "belowTarget", layer = "nitrogen", target = 50 },
      effects = o2.effects or { { layer = "nitrogen", perUnit = 2 } },
      workAreas = areas,
    }
  end
  -- The measured physical side of one cycle. A debit needs EVIDENCE: a measured tank delta, a
  -- verified external receipt, or a successful Soil fallback debit. wap.isActive is necessary, and
  -- is NOT enough: nativeActive alone is not evidence.
  function W.measured(request, litres, o2)
    o2 = o2 or {}
    local m = {
      cycleKey = deepCopy(request.cycleKey), fillTypeIndex = request.product.fillTypeIndex,
      sourceId = request.product.sourceId, litres = litres,
      debitedBy = o2.debitedBy or "native", nativeActive = true, nativeLitres = litres,
    }
    if o2.nativeActive ~= nil then m.nativeActive = o2.nativeActive end
    if o2.nativeLitres ~= nil then m.nativeLitres = o2.nativeLitres end
    if o2.debitedBy == "soil" and o2.nativeActive == nil then m.nativeActive = false end
    if o2.debitedBy == "soil" and o2.nativeLitres == nil then m.nativeLitres = 0 end
    if o2.evidence ~= nil then
      m.evidence = o2.evidence
    elseif o2.partialSourceRef ~= nil then
      m.evidence = { kind = "partialSourceReceipt", litres = litres, ref = o2.partialSourceRef }
      W.ctx.partialSourceReceipts = W.ctx.partialSourceReceipts or {}
      W.ctx.partialSourceReceipts[o2.partialSourceRef] = {
        cycleKey = deepCopy(request.cycleKey), fillTypeIndex = request.product.fillTypeIndex,
        sourceId = request.product.sourceId, litres = litres, verified = true,
      }
    elseif not o2.noEvidence then
      m.evidence = { kind = (m.debitedBy == "soil") and "soilFallback" or "tankDelta", litres = litres }
    end
    return m
  end
  return W
end

-- The exact bytes a save would write for the whole bundle. Two states with the same key are the
-- same state as far as persistence is concerned.
local function bundleKey(reg)
  local b = FG.serialiseBundle(reg)
  local parts = { b.membership }
  for _, k in ipairs(sortedKeys(b.layers)) do parts[#parts + 1] = k .. "=" .. b.layers[k] end
  return table.concat(parts, "\0")
end

-- The cell of a decision. The cell list is the receipt's TOP-LEVEL list of distinct cells; the
-- section a row names is accepted for readability and the cell is looked up by position alone.
local function cellIn(d, sid, gx, gz)
  for _, c in ipairs(d.cells or {}) do
    if c.gx == gx and c.gz == gz then return c end
  end
  return nil
end

local function mustCell(d, sid, gx, gz)
  local c = cellIn(d, sid, gx, gz)
  if c == nil then fail("no cell " .. gx .. "," .. gz .. " in the receipt") end
  return c
end

-- The distinct pairs the rows share.
local function pair(W, x1, z1, v1, x2, z2, v2, layer, fid)
  layer = layer or "nitrogen"
  fid = fid or 5
  W.put(layer, x1, z1, fid, v1)
  W.put(layer, x2, z2, fid, v2)
  return { gx = x1, gz = z1 }, { gx = x2, gz = z2 }
end

-- ---------------------------------------------------------------------------------------------
-- THE ATOMIC STORE TRANSACTION. The existing store has per-cell writes only (membership and one
-- value layer at a time), so a settle written cell by cell can stop half way: an earlier layer
-- committed, a later one refused, the sidecar already carrying owners for cells whose values never
-- landed. Settle therefore needs ONE transaction over membership and every layer.
--
-- This in-bar version is a SUFFICIENCY PROOF only, built from the public store API on a scratch
-- copy of the registry: it stages, validates against the exact aggregate bytes, and only then
-- replays onto the live stores. The real primitive (FG.applyBatch, or an equivalent stage and swap
-- inside the store module) is NOT in this checkpoint and belongs to the production slice after
-- George has reviewed this contract. It never uses beginBundle, loadBundle, recoverBundle or
-- acknowledgeHold: those are save and load machinery, and calling them would replace the store
-- objects, bump generations and move holds.
--
-- ops: a list of
--   { kind = "membership", gx, gz, fieldId }
--   { kind = "value", layer, gx, gz, value, fieldId }
-- returns true, { ops = n, bytes = exact aggregate bytes after the commit } or nil, code, detail.
-- ---------------------------------------------------------------------------------------------
local BATCH_CODES = { "BAD_REGISTRY", "BATCH_BAD_OP", "BATCH_DUPLICATE", "BATCH_CONFLICT", "BATCH_REFUSED", "BATCH_OVER_BUDGET" }

local function newBatch(F, faults)
  faults = faults or {}
  local B = {}

  local function okReg(reg)
    return type(reg) == "table" and type(reg.stores) == "table" and type(reg.geom) == "table"
      and type(reg.sc) == "table" and type(reg.layers) == "table"
  end

  local function canon(reg, ops)
    if type(ops) ~= "table" or #ops < 1 or #ops > 8192 then return nil, "BATCH_BAD_OP" end
    local seen, mem, val, all = {}, {}, {}, {}
    local fieldAt = {}
    for i = 1, #ops do
      local o = ops[i]
      if type(o) ~= "table" or not isInt(o.gx) or not isInt(o.gz) or not (isInt(o.fieldId) and o.fieldId >= 1) then
        return nil, "BATCH_BAD_OP"
      end
      local key
      if o.kind == "membership" then
        key = "m:" .. o.gx .. ":" .. o.gz
      elseif o.kind == "value" then
        if type(o.layer) ~= "string" or reg.stores[o.layer] == nil or not isFin(o.value) then return nil, "BATCH_BAD_OP" end
        key = "v:" .. o.layer .. ":" .. o.gx .. ":" .. o.gz
      else
        return nil, "BATCH_BAD_OP"
      end
      local cell = o.gx .. ":" .. o.gz
      if fieldAt[cell] ~= nil and fieldAt[cell] ~= o.fieldId and not faults.batchNoConflict then return nil, "BATCH_CONFLICT" end
      fieldAt[cell] = o.fieldId
      if seen[key] ~= nil and not faults.batchNoDuplicate then
        local p = seen[key]
        if p.fieldId ~= o.fieldId or p.value ~= o.value then return nil, "BATCH_CONFLICT" end
        return nil, "BATCH_DUPLICATE"
      end
      seen[key] = o
      local c = { kind = o.kind, layer = o.layer, gx = o.gx, gz = o.gz, value = o.value, fieldId = o.fieldId }
      all[#all + 1] = c
      if o.kind == "membership" then mem[#mem + 1] = c else val[#val + 1] = c end
    end
    if faults.batchNoCanon then return all end
    local function byCell(a, b) if a.gx ~= b.gx then return a.gx < b.gx end return a.gz < b.gz end
    table.sort(mem, byCell)
    table.sort(val, function(a, b)
      if a.layer ~= b.layer then return a.layer < b.layer end
      return byCell(a, b)
    end)
    local out = {}
    for _, o in ipairs(mem) do out[#out + 1] = o end
    for _, o in ipairs(val) do out[#out + 1] = o end
    return out
  end

  local function run(target, list, faultAt)
    local first = target.stores[target.layers[1]]
    if faultAt == 0 then return nil, "INJECTED_LIVE_FAILURE" end
    for i, o in ipairs(list) do
      if o.kind == "membership" then
        local ok, why = F.setMembership(first, o.gx, o.gz, o.fieldId)
        if not ok then return nil, tostring(why) end
      else
        if not F.set(target.stores[o.layer], o.gx, o.gz, o.value, o.fieldId) then
          return nil, "SET_REFUSED:" .. o.layer .. ":" .. o.gx .. ":" .. o.gz
        end
      end
      if faultAt == i then return nil, "INJECTED_LIVE_FAILURE" end
    end
    if faultAt == #list + 1 then return nil, "INJECTED_LIVE_FAILURE" end
    return true
  end

  local function restoreObject(dst, src)
    for k in pairs(dst) do dst[k] = nil end
    for k, v in pairs(src) do dst[k] = v end
  end

  -- A reference reversible commit. The real primitive must own every store's private state and
  -- prove equivalent restoration; a successful scratch run alone is never a commit guarantee.
  function B.applyBatch(reg, ops, injection)
    if not okReg(reg) then return nil, "BAD_REGISTRY" end
    local list, code = canon(reg, ops)
    if list == nil then return nil, code end
    if faults.batchNoStage then
      -- writes straight onto the live stores: a later refusal leaves the earlier writes behind
      local ok, why = run(reg, list)
      if not ok then return nil, "BATCH_REFUSED", why end
      return true, { ops = #list, bytes = F.bundleBytes(reg) }
    end
    local scratch = deepCopy(reg)
    if faults.batchNoBytes then scratch.agg.budget = math.huge end
    local ok, why = run(scratch, list)
    if not ok then return nil, "BATCH_REFUSED", why end
    local bytes = F.bundleBytes(scratch)
    local budget = F.aggregateBudget(reg)
    if not faults.batchNoBytes and budget ~= nil and bytes > budget then
      return nil, "BATCH_OVER_BUDGET", { bytes = bytes, budget = budget }
    end
    local before, side, stores = deepCopy(reg), reg.sc, {}
    for _, layer in ipairs(reg.layers) do stores[layer] = reg.stores[layer] end
    if faults.batchNoBytes then reg.agg.budget = math.huge end
    local faultAt = injection and injection.faultAtLiveOp or nil
    ok, why = run(reg, list, faultAt)
    if not ok then
      if not faults.liveReplay then
        restoreObject(side, before.sc)
        for _, layer in ipairs(reg.layers) do
          restoreObject(stores[layer], before.stores[layer])
          stores[layer].sc = side
          reg.stores[layer] = stores[layer]
        end
        restoreObject(reg.agg, before.agg)
        reg.sc = side
      end
      if faults.batchAggSwap then reg.agg = deepCopy(reg.agg) end
      if not faults.noRollbackHold and not F.holdState(reg).rollback then reg.sc.hold = (reg.sc.hold or 0) + 2 end
      return nil, "ROLLBACK_HOLD", why
    end
    if faults.batchNoBytes then reg.agg.budget = before.agg.budget end
    if faults.batchUsesLoad then F.loadBundle(reg, F.serialiseBundle(reg)) end
    return true, { ops = #list, bytes = F.bundleBytes(reg) }
  end

  return B
end

-- ---------------------------------------------------------------------------------------------
-- THE REFERENCE MODEL. A complete in-bar implementation of the contract on top of the real,
-- accepted P2-B store. It is NOT the production module and ships nowhere: it proves the contract
-- is satisfiable and gives every row a green side, and a table of single-fault variants (FAULTS)
-- proves that each row refuses the design it is meant to refuse.
-- ---------------------------------------------------------------------------------------------
local function mk(list)
  local t = {}
  for _, k in ipairs(list) do t[k] = true end
  return t
end

local REQ_KEYS = mk({ "cycleKey", "product", "policy", "effects", "workAreas" })
local CYCLE_KEYS = mk({ "vehicleKey", "cycleSeq" })
local PRODUCT_KEYS = mk({ "fillTypeIndex", "sourceKind", "sourceId" })
local POLICY_KEYS = mk({ "kind", "layer", "target", "crop" })
local EFFECT_KEYS = mk({ "layer", "perUnit" })
local WORK_AREA_KEYS = mk({ "id", "nativeIndex", "sectionIndex", "sweep" })
local SWEEP_KEYS = mk({ "start", "width", "height" })
local POS_KEYS = mk({ "x", "z" })
local MEASURED_KEYS = mk({ "cycleKey", "fillTypeIndex", "sourceId", "litres", "debitedBy", "nativeActive",
  "nativeLitres", "evidence" })
local EVIDENCE_KEYS = mk({ "kind", "litres", "ref" })
local EVIDENCE_KINDS = mk({ "tankDelta", "externalReceipt", "soilFallback", "partialSourceReceipt" })

-- A client may not decide, set a rate, name a field, close a valve or apply. These are the names
-- that would carry such a thing; any of them anywhere in a request is a refusal BY NAME.
local CLIENT_KEYS = mk({ "mask", "masks", "rate", "rates", "decision", "decisions", "apply", "applied",
  "application", "enabled", "active", "credit", "soilCredit", "writes", "litres", "on", "off",
  "allocationShare", "creditMask", "valve", "valves", "closed", "share", "shares" })
local MEASURED_CLIENT = mk({ "mask", "masks", "rate", "rates", "decision", "decisions", "apply", "applied",
  "application", "enabled", "credit", "soilCredit", "writes", "cells", "allocationShare", "creditMask",
  "valve", "valves", "closed" })
local FIELD_KEYS = mk({ "fieldId", "farmlandId", "field", "fieldIndex", "farmland" })

local POLICY_KINDS = mk({ "belowTarget", "aboveTarget", "uniform" })

local function nonEmptyString(x) return type(x) == "string" and x ~= "" end
local function isRegistry(reg)
  return type(reg) == "table" and type(reg.stores) == "table" and type(reg.geom) == "table"
    and type(reg.sc) == "table" and type(reg.layers) == "table"
end

local function same(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not same(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local UNKNOWN = { kind = "unknown" }

local function newModel(F, faults)
  faults = faults or {}
  local M = {}
  local PRIV = setmetatable({}, { __mode = "k" })
  local CYCLES = setmetatable({}, { __mode = "k" })
  local DOMAIN_CACHE = setmetatable({}, { __mode = "k" })
  local HMETA = { __metatable = "SoilApplicationReceipt.handle" }
  M.store = newBatch(F, faults)

  local function keysOk(t, allowed, clientSet)
    for k in pairs(t) do
      if type(k) ~= "string" then return nil, "BAD_REQUEST" end
      if clientSet[k] then return nil, "CLIENT_AUTHORITY" end
      if FIELD_KEYS[k] and not faults.clientField then return nil, "CLIENT_FIELD" end
    end
    for k in pairs(t) do
      if not allowed[k] and not faults.openSchema and not (faults.clientField and FIELD_KEYS[k]) then return nil, "BAD_REQUEST" end
    end
    return true
  end

  -- ---- the server's farmland domain: the set of real farmland ids from the MAP DATA --------------
  local function domainOf(reg, ctx)
    local res = ctx.resolver
    if faults.cacheDomain and DOMAIN_CACHE[reg] ~= nil then return DOMAIN_CACHE[reg] end
    if faults.noRange then return { ids = {}, maxId = reg.sc.maxId, count = 0, open = true } end
    if type(res) ~= "table" or type(res.farmlandDomain) ~= "function" then return nil, "FARMLAND_DOMAIN_UNAVAILABLE" end
    local a = res.farmlandDomain()
    if a == nil then return nil, "FARMLAND_DOMAIN_UNAVAILABLE" end
    if faults.lenientProbe then
      local lids, lmx, ln = {}, 0, 0
      if type(a) == "table" and type(a.ids) == "table" then
        for k in pairs(a.ids) do if type(k) == "number" then lids[k] = true; ln = ln + 1; if k > lmx then lmx = k end end end
      end
      return { ids = lids, maxId = lmx, count = ln }
    end
    if type(a) ~= "table" or type(a.ids) ~= "table" then return nil, "FARMLAND_DOMAIN_INVALID" end
    for k in pairs(a) do if k ~= "ids" then return nil, "FARMLAND_DOMAIN_INVALID" end end
    local ids, mx, n = {}, 0, 0
    for k, v in pairs(a.ids) do
      if not (isInt(k) and k >= 1) or v ~= true then return nil, "FARMLAND_DOMAIN_INVALID" end
      ids[k] = true
      n = n + 1
      if k > mx then mx = k end
    end
    if n == 0 then return nil, "FARMLAND_DOMAIN_INVALID" end
    if mx > reg.sc.maxId then return nil, "FARMLAND_ID_EXCEEDS_CARRIER" end
    if faults.denseRange then
      for i = 1, mx do ids[i] = true end
    end
    local dom = { ids = ids, maxId = mx, count = n }
    if faults.cacheDomain then DOMAIN_CACHE[reg] = dom end
    return dom
  end

  local function validateRequest(reg, req, ctx)
    if type(req) ~= "table" then return nil, "BAD_REQUEST" end
    local ok, code = keysOk(req, REQ_KEYS, CLIENT_KEYS)
    if not ok then return nil, code end

    local ck = req.cycleKey
    if type(ck) ~= "table" then return nil, "BAD_REQUEST" end
    local allowedCycle = CYCLE_KEYS
    if faults.gTimeKey then allowedCycle = mk({ "vehicleKey", "cycleSeq", "gTime" }) end
    ok, code = keysOk(ck, allowedCycle, CLIENT_KEYS)
    if not ok then return nil, code end
    if not nonEmptyString(ck.vehicleKey) or not (isInt(ck.cycleSeq) and ck.cycleSeq >= 0) then return nil, "BAD_REQUEST" end
    local admission = ctx.admissions and ctx.admissions[ck.vehicleKey .. "\0" .. ck.cycleSeq]
    if type(admission) ~= "table" or admission.phase ~= "prepared" or admission.vehicleKey ~= ck.vehicleKey
        or admission.cycleSeq ~= ck.cycleSeq or type(admission.processed) ~= "table" then return nil, "BAD_REQUEST" end

    local pr = req.product
    if type(pr) ~= "table" then return nil, "BAD_REQUEST" end
    ok, code = keysOk(pr, PRODUCT_KEYS, CLIENT_KEYS)
    if not ok then return nil, code end
    if not (isInt(pr.fillTypeIndex) and pr.fillTypeIndex >= 1) or not nonEmptyString(pr.sourceKind) or not nonEmptyString(pr.sourceId) then
      return nil, "BAD_REQUEST"
    end

    local po = req.policy
    if type(po) ~= "table" then return nil, "BAD_REQUEST" end
    ok, code = keysOk(po, POLICY_KEYS, CLIENT_KEYS)
    if not ok then return nil, code end
    if type(po.kind) ~= "string" then return nil, "BAD_REQUEST" end
    if not POLICY_KINDS[po.kind] then return nil, "UNKNOWN_POLICY" end
    if po.kind == "uniform" then
      if po.layer ~= nil or po.target ~= nil then return nil, "BAD_REQUEST" end
    else
      if type(po.layer) ~= "string" then return nil, "BAD_REQUEST" end
      if reg.stores[po.layer] == nil then return nil, "UNKNOWN_LAYER" end
      if not isFin(po.target) then return nil, "BAD_REQUEST" end
    end
    if po.crop ~= nil and not (isInt(po.crop) and po.crop >= 1) then return nil, "BAD_REQUEST" end

    local ef = req.effects
    if type(ef) ~= "table" or #ef < 1 or #ef > 8 then return nil, "BAD_REQUEST" end
    local seenLayer = {}
    for i = 1, #ef do
      local e = ef[i]
      if type(e) ~= "table" then return nil, "BAD_REQUEST" end
      ok, code = keysOk(e, EFFECT_KEYS, CLIENT_KEYS)
      if not ok then return nil, code end
      if type(e.layer) ~= "string" then return nil, "BAD_REQUEST" end
      if reg.stores[e.layer] == nil and not faults.layerUnchecked then return nil, "UNKNOWN_LAYER" end
      if DOMAIN[e.layer] == nil and not faults.layerUnchecked then return nil, "UNKNOWN_LAYER" end
      if (not isFin(e.perUnit) and not faults.nonFinite) or seenLayer[e.layer] then return nil, "BAD_REQUEST" end
      seenLayer[e.layer] = true
    end

    local secs = req.workAreas
    if type(secs) ~= "table" or #secs < 1 then return nil, "BAD_REQUEST" end
    if not faults.limitsIgnored and #secs > LIMITS.workAreas then return nil, "BAD_REQUEST" end
    local seenId, seenSection, outSecs, anyActuated, totalCells = {}, {}, {}, false, 0
    for i = 1, #secs do
      local s = secs[i]
      if type(s) ~= "table" then return nil, "BAD_REQUEST" end
      ok, code = keysOk(s, WORK_AREA_KEYS, CLIENT_KEYS)
      if not ok then return nil, code end
      if not (isInt(s.nativeIndex) and s.nativeIndex >= 1)
          or s.id ~= ck.vehicleKey .. ":" .. s.nativeIndex or seenId[s.id] then return nil, "BAD_REQUEST" end
      if s.sectionIndex ~= nil and (not isInt(s.sectionIndex) or s.sectionIndex < 1) then return nil, "BAD_REQUEST" end
      seenId[s.id] = true
      local captured = admission.processed[s.id]
      local sw = s.sweep
      if type(sw) ~= "table" then return nil, "BAD_REQUEST" end
      ok, code = keysOk(sw, SWEEP_KEYS, CLIENT_KEYS)
      if not ok then return nil, code end
      local pts = {}
      for _, name in ipairs({ "start", "width", "height" }) do
        local p = sw[name]
        if type(p) ~= "table" then return nil, "BAD_REQUEST" end
        ok, code = keysOk(p, POS_KEYS, CLIENT_KEYS)
        if not ok then return nil, code end
        if not isFin(p.x) or not isFin(p.z) then return nil, "BAD_REQUEST" end
        pts[name] = { x = p.x, z = p.z }
      end
      if captured ~= nil then
        if type(captured) ~= "table" or type(captured.sweep) ~= "table" then return nil, "BAD_REQUEST" end
        local authoritative = faults.earlySweepGeometry and admission.earlySweeps[s.id] or captured.sweep
        if type(authoritative) ~= "table" then return nil, "BAD_REQUEST" end
        if not faults.admissionGeometrySwap and not same(sw, authoritative) then return nil, "BAD_REQUEST" end
        if not faults.admissionGeometrySwap then
          for _, name in ipairs({ "start", "width", "height" }) do
            pts[name] = { x = authoritative[name].x, z = authoritative[name].z }
          end
        end
      end
      local swept, why = sweepCells(F, reg.geom, pts, faults.limitsIgnored)
      if swept == nil then return nil, why end
      local actuated = captured ~= nil
      if faults.earlySnapshot then actuated = admission.early[s.id] == true end
      if faults.sectionDedup and s.sectionIndex ~= nil and seenSection[s.sectionIndex] then actuated = false end
      if faults.sectionForcesActive and s.sectionIndex ~= nil then actuated = true end
      if faults.sectionUnindexedRefused and s.sectionIndex == nil then return nil, "BAD_REQUEST" end
      if s.sectionIndex ~= nil then seenSection[s.sectionIndex] = true end
      if actuated then anyActuated = true end
      totalCells = totalCells + #swept.cells
      outSecs[#outSecs + 1] = { id = s.id, nativeIndex = s.nativeIndex,
        sectionIndex = s.sectionIndex, actuated = actuated, sweep = pts, swept = swept }
    end
    if not anyActuated then return nil, "BAD_REQUEST" end
    if not faults.limitsIgnored and totalCells > LIMITS.cells then return nil, "SWEEP_BOUNDS" end
    if not faults.requestOrder then table.sort(outSecs, function(a, b) return a.id < b.id end) end

    local layers, seenL = {}, {}
    for i = 1, #ef do
      if not seenL[ef[i].layer] then seenL[ef[i].layer] = true; layers[#layers + 1] = ef[i].layer end
    end
    if po.layer ~= nil and not seenL[po.layer] then layers[#layers + 1] = po.layer end
    local effects = {}
    for i = 1, #ef do effects[i] = { layer = ef[i].layer, perUnit = ef[i].perUnit } end
    return {
      cycleKey = { vehicleKey = ck.vehicleKey, cycleSeq = ck.cycleSeq, gTime = ck.gTime },
      product = { fillTypeIndex = pr.fillTypeIndex, sourceKind = pr.sourceKind, sourceId = pr.sourceId },
      policy = { kind = po.kind, layer = po.layer, target = po.target, crop = po.crop },
      effects = effects, workAreas = outSecs, layers = layers,
    }
  end

  local function stateOf(h)
    if type(h) ~= "table" then return nil end
    if faults.forgeable then return PRIV[h] or h end
    return PRIV[h]
  end

  local function copyOut(st)
    if faults.sharedView then return st.pub end
    return deepCopy(st.pub)
  end

  -- ---- public: refusal table, barrier ---------------------------------------------------------
  function M.refusal(code)
    local lvl = SPEC[code]
    if lvl == nil then return nil end
    if faults.tableDrift and code == "STALE_TOKEN" then lvl = "withhold" end
    return { code = code, level = lvl, behaviour = BEHAVIOUR[lvl] }
  end
  function M.refusalCodes() return sortedKeys(SPEC) end
  function M.barrier() return { id = "2M-P2CDE-ACTIVATION", gameplayAuthority = faults.barrierOpen == true } end

  -- ---- open -------------------------------------------------------------------------------------
  function M.open(reg, request, ctx)
    if type(ctx) ~= "table" or (ctx.isServer ~= true and not faults.clientAccepted) then return nil, "NOT_SERVER" end
    if not isRegistry(reg) then return nil, "BAD_REGISTRY" end
    local domain, dcode = domainOf(reg, ctx)
    if domain == nil then return nil, dcode end
    if faults.rejectRegisters and type(request) == "table" and type(request.cycleKey) == "table"
        and type(request.cycleKey.vehicleKey) == "string" then
      CYCLES[reg] = CYCLES[reg] or {}
      CYCLES[reg][request.cycleKey.vehicleKey .. "\0" .. tostring(request.cycleKey.cycleSeq)] = true
    end
    local clean, code
    if faults.clientRate and type(request) == "table" and request.rate ~= nil then
      local copy = {}
      for k, v in pairs(request) do copy[k] = v end
      copy.rate = nil
      clean, code = validateRequest(reg, copy, ctx)
    else
      clean, code = validateRequest(reg, request, ctx)
    end
    if clean == nil then return nil, code end
    local key = clean.cycleKey.vehicleKey .. "\0" .. clean.cycleKey.cycleSeq
    if faults.gTimeKey then key = key .. "\0" .. tostring(clean.cycleKey.gTime) end
    if faults.gTimeIdentity then key = clean.cycleKey.vehicleKey .. "\0t" .. tostring(ctx.gTime) end
    CYCLES[reg] = CYCLES[reg] or {}
    if CYCLES[reg][key] and not faults.dupAllowed then return nil, "DUPLICATE_CYCLE" end
    CYCLES[reg][key] = true
    local pub = {
      cycleKey = { vehicleKey = clean.cycleKey.vehicleKey, cycleSeq = clean.cycleKey.cycleSeq },
      product = deepCopy(clean.product), policy = deepCopy(clean.policy), effects = deepCopy(clean.effects),
      state = "open", workAreas = {}, cells = {}, writes = 0,
      geometry = { cellSize = reg.geom.cellSize, fingerprint = reg.geom.fingerprint, dim = reg.geom.dim },
    }
    if faults.gTimeKey and clean.cycleKey.gTime ~= nil then pub.cycleKey.gTime = clean.cycleKey.gTime end
    if faults.aliasRequest and type(request) == "table" then clean.policy, clean.effects = request.policy, request.effects end
    local st = { reg = reg, req = clean, layers = clean.layers, pub = pub, key = key, stores = {}, openTime = ctx.gTime }
    local h
    if faults.forgeable then
      st.cycleKey, st.workAreas = pub.cycleKey, pub.workAreas
      h = st
    else
      h = setmetatable({}, HMETA)
      PRIV[h] = st
    end
    return h
  end

  -- ---- the inputs of one cell's decision, read ONE cell at a time -------------------------------
  local function normAnswer(a)
    a = a or UNKNOWN
    return { kind = a.kind, farmlandId = a.farmlandId }
  end
  local function normCrop(a)
    a = a or UNKNOWN
    return { kind = a.kind, fruitIndex = a.fruitIndex, growth = a.growth }
  end
  -- A value is KNOWN only when it is MEASURED. A coarse legacy baseline answers get() with a number
  -- but is derived, not measured, and a derived value is not a baseline for a fine-grid credit.
  local function valueOf(reg, l, gx, gz)
    local s = reg.stores[l]
    local v = F.get(s, gx, gz)
    local m = F.isMeasured(s, gx, gz) and true or false
    if v ~= nil and not m and not faults.derivedAsMeasured then return { v = nil, m = false, derived = true } end
    if v == 0 and faults.zeroUnknown then return { v = nil, m = m } end
    return { v = v, m = m }
  end

  local function eligible(policy, pv)
    if policy.kind == "uniform" then return true end
    if policy.kind == "belowTarget" then return pv < policy.target end
    return pv > policy.target
  end

  -- Evaluates one cell and returns the decision and the exact inputs it read (the CAS snapshot).
  local function evalCell(st, reg, res, domain, c, rx, rz)
    local req = st.req
    local gx, gz = c.gx, c.gz
    local out = { gx = gx, gz = gz, state = "withhold", area = c.area, onMap = true }
    local snap = {}
    if not F.onGrid(reg.geom, gx, gz) then
      out.onMap = false
      out.reason = "OFF_FIELD"
      if faults.offMapResolved and res then res.resolve(gx, gz) end
      return out, snap
    end
    out.cx, out.cz = F.cellCentre(reg.geom, gx, gz)
    local stored = F.membershipOf(reg.stores[st.layers[1]], rx, rz)
    snap.owner = stored
    local fid, source, reason
    local a
    if stored == nil or faults.resolverFirst then
      a = res and res.resolve(rx, rz) or UNKNOWN
      snap.ans = normAnswer(a)
    end
    if stored ~= nil and not (a ~= nil and a.kind == "field") then
      fid, source = stored, "stored"
    else
      local kind = (type(a) == "table" and type(a.kind) == "string") and a.kind or "unknown"
      if kind == "field" then fid, source = a.farmlandId, "resolver"
      elseif kind == "none" and faults.gapJoined and st.lastFid ~= nil then fid, source = st.lastFid, "resolver"
      elseif kind == "none" then reason = "OFF_FIELD"
      elseif kind == "ambiguous" then reason = "AMBIGUOUS_MEMBERSHIP"
      elseif kind == "nogeometry" then reason = "UNKNOWN_GEOMETRY"
      elseif kind == "resyncing" then reason = "RESYNCING"
      elseif kind == "parcel" and faults.parcelAsField then fid, source = a.farmlandId, "resolver"
      else reason = "UNKNOWN_MEMBERSHIP" end
    end
    if fid == nil then
      out.reason = faults.codeCollapse and "UNKNOWN_MEMBERSHIP" or reason
      return out, snap
    end
    local inRange
    if domain.open then inRange = true else inRange = isInt(fid) and domain.ids[fid] == true end
    if not inRange then
      out.reason = "FARMLAND_ID_RANGE"
      return out, snap
    end
    out.membership = { fieldId = fid, source = source }
    st.lastFid = fid
    if req.policy.crop ~= nil then
      local ca
      if faults.cropFirst and st.firstCrop ~= nil then ca = st.firstCrop else ca = res and res.cropAt(rx, rz) or UNKNOWN end
      if st.firstCrop == nil then st.firstCrop = ca end
      snap.crop = normCrop(ca)
      if ca.kind == "crop" then
        if ca.fruitIndex ~= req.policy.crop then
          out.state, out.reason = "skip", "crop-mismatch"
          return out, snap
        end
      elseif ca.kind == "ambiguous" then out.reason = "AMBIGUOUS_CROP"; return out, snap
      else out.reason = "UNKNOWN_CROP"; return out, snap end
    end
    local pv
    if req.policy.kind ~= "uniform" then
      snap.pv = valueOf(reg, req.policy.layer, rx, rz)
      pv = snap.pv.v
      if pv == nil and faults.inheritValue and st.lastPv ~= nil then pv = st.lastPv end
      if pv ~= nil then st.lastPv = pv end
      if pv == nil then out.reason = "UNKNOWN_VALUE"; return out, snap end
      out.policyValue = pv
    end
    local atTarget = not eligible(req.policy, pv)
    snap.eff = {}
    local before = {}
    for _, e in ipairs(req.effects) do
      local r = valueOf(reg, e.layer, gx, gz)
      if r.v == nil and faults.effectUnknownZero then r = { v = 0, m = r.m } end
      st.lastEff = st.lastEff or {}
      if r.v == nil and faults.inheritValue and st.lastEff[e.layer] ~= nil then r = { v = st.lastEff[e.layer], m = false } end
      if r.v ~= nil then st.lastEff[e.layer] = r.v end
      snap.eff[e.layer] = r
      if r.v == nil then out.reason = "UNKNOWN_VALUE"; return out, snap end
      before[e.layer] = r.v
    end
    out.state, out.before = atTarget and "skip" or "treat", before
    if atTarget then out.reason = "at-target" end
    return out, snap
  end

  -- The same reads again, at settle, for exactly the inputs the decision used.
  local function resnap(st, reg, res, c, snap0, rx, rz)
    local req = st.req
    local now = {}
    if not F.onGrid(reg.geom, c.gx, c.gz) then return now end
    now.owner = F.membershipOf(reg.stores[st.layers[1]], rx, rz)
    if snap0.ans ~= nil then now.ans = normAnswer(res and res.resolve(rx, rz) or UNKNOWN) end
    if snap0.crop ~= nil then now.crop = normCrop(res and res.cropAt(rx, rz) or UNKNOWN) end
    if snap0.pv ~= nil then now.pv = valueOf(reg, req.policy.layer, rx, rz) end
    if snap0.eff ~= nil then
      now.eff = {}
      for _, e in ipairs(req.effects) do now.eff[e.layer] = valueOf(reg, e.layer, c.gx, c.gz) end
    end
    return now
  end

  -- ---- decide: read only ------------------------------------------------------------------------
  function M.decide(reg, h, ctx)
    if type(ctx) ~= "table" or (ctx.isServer ~= true and not faults.clientAccepted) then return nil, "NOT_SERVER" end
    local st = stateOf(h)
    if st == nil or st.reg ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if st.pub.state == "settled" or st.pub.state == "held" then return nil, "ALREADY_SETTLED" end
    if st.pub.state == "decided" and not faults.decideRecompute then return copyOut(st) end

    local res = ctx.resolver
    local domain, dcode = domainOf(reg, ctx)
    if domain == nil then return nil, dcode end
    local pub, req = st.pub, st.req
    local function act(s) return s.actuated == true or faults.ignoreActuated == true end

    -- the physical side: each ACTUATED section lays product over the area of its own parallelogram
    local actuatedArea = 0
    for _, s in ipairs(req.workAreas) do
      if act(s) then actuatedArea = actuatedArea + s.swept.area end
    end
    local agg, order = {}, {}
    for _, s in ipairs(req.workAreas) do
      if act(s) then
        for _, c in ipairs(s.swept.cells) do
          local key = c.gx .. ":" .. c.gz
          if faults.dupCells then key = s.id .. ":" .. key end
          if agg[key] == nil then
            agg[key] = { gx = c.gx, gz = c.gz, area = 0 }
            order[#order + 1] = agg[key]
          end
          agg[key].area = agg[key].area + c.area
        end
      end
    end
    if not faults.requestOrder then
      table.sort(order, function(a, b) if a.gx ~= b.gx then return a.gx < b.gx end return a.gz < b.gz end)
    end

    local centre = {}
    if faults.centreSample then
      for _, s in ipairs(req.workAreas) do
        local sw = s.sweep
        local mx = (sw.start.x + sw.width.x + sw.height.x + (sw.width.x + sw.height.x - sw.start.x)) / 4
        local mz = (sw.start.z + sw.width.z + sw.height.z + (sw.width.z + sw.height.z - sw.start.z)) / 4
        local gx, gz = F.cellOfWorld(reg.geom, mx, mz)
        centre[s.id] = { gx = gx, gz = gz }
      end
    end
    local sectionOf = {}
    if faults.centreSample then
      for _, s in ipairs(req.workAreas) do
        for _, c in ipairs(s.swept.cells) do sectionOf[c.gx .. ":" .. c.gz] = sectionOf[c.gx .. ":" .. c.gz] or s.id end
      end
    end

    local cellsOut, snaps = {}, {}
    local firstOut
    for _, c in ipairs(order) do
      local rx, rz = c.gx, c.gz
      if faults.centreSample then
        local cc = centre[sectionOf[c.gx .. ":" .. c.gz]]
        if cc ~= nil and cc.gx ~= nil then rx, rz = cc.gx, cc.gz end
      end
      local out, snap = evalCell(st, reg, res, domain, c, rx, rz)
      if out ~= nil then
        out.snap, out.rx, out.rz = snap, rx, rz
        if faults.firstCell and firstOut ~= nil and out.onMap and (out.state == "treat" or out.state == "skip")
            and (firstOut.state == "treat" or firstOut.state == "skip") then
          out.state, out.reason, out.before = firstOut.state, firstOut.reason, deepCopy(firstOut.before)
          if out.state == "treat" and out.before == nil then out.state = "skip" end
        end
        if firstOut == nil and out.onMap then firstOut = out end
        cellsOut[#cellsOut + 1] = out
      end
    end

    -- The independently controllable physical unit closes when every known
    -- square is at target, or when a needy square shares it with unknown ground.
    -- A section that remains open lands on every supported square in its sweep.
    local byKey = {}
    for _, o in ipairs(cellsOut) do byKey[o.gx .. ":" .. o.gz] = o end
    local secOut = {}
    local physicalAreaByKey = {}
    actuatedArea = 0
    for _, s in ipairs(req.workAreas) do
      local anyTreat, unknown = false, false
      for _, c in ipairs(s.swept.cells) do
        local o = byKey[c.gx .. ":" .. c.gz]
        if o == nil or o.state == "withhold"
            or (o.state == "skip" and o.reason ~= "at-target") then unknown = true end
        if o ~= nil and o.state == "treat" then anyTreat = true end
      end
      local applying = act(s) and anyTreat and (not unknown or faults.ignoreUnknown == true)
      if faults.closeValve then applying = false end
      local sec = { id = s.id, nativeIndex = s.nativeIndex, sectionIndex = s.sectionIndex,
        actuated = applying, areaM2 = s.swept.area, cells = {}, creditMask = {},
        allocationShare = 0 }
      if applying then actuatedArea = actuatedArea + s.swept.area end
      for _, c in ipairs(s.swept.cells) do
        local o = byKey[c.gx .. ":" .. c.gz]
        sec.cells[#sec.cells + 1] = { gx = c.gx, gz = c.gz, area = c.area }
        local supported = o ~= nil and (o.state == "treat"
            or (o.state == "skip" and o.reason == "at-target"))
        sec.creditMask[#sec.creditMask + 1] = applying and supported or false
        if applying and supported then
          local key = c.gx .. ":" .. c.gz
          physicalAreaByKey[key] = (physicalAreaByKey[key] or 0) + c.area
          o.landed = true
        end
      end
      if faults.valveFields then sec.mask = sec.creditMask; sec.closed = not sec.actuated end
      secOut[#secOut + 1] = sec
    end

    -- the physical share of each cell
    for _, o in ipairs(cellsOut) do
      o.share = (actuatedArea > 0) and ((physicalAreaByKey[o.gx .. ":" .. o.gz] or 0) / actuatedArea) or 0
    end
    for _, sec in ipairs(secOut) do
      sec.allocationShare = (sec.actuated and actuatedArea > 0) and (sec.areaM2 / actuatedArea) or 0
      if faults.equalShares and sec.actuated then sec.allocationShare = 1 / #req.workAreas end
    end
    -- Strict D2 command witness is server-private and precedes the measured debit.
    -- The legacy gate rows still need migration to this contract before cutover.
    local commandKey = req.cycleKey.vehicleKey .. "\0" .. req.cycleKey.cycleSeq
    local command = ctx.commands and ctx.commands[commandKey]
    if command ~= nil then
      if command.unit ~= "L_PER_M2"
          or command.vehicleKey ~= req.cycleKey.vehicleKey
          or command.cycleSeq ~= req.cycleKey.cycleSeq
          or command.fillTypeIndex ~= req.product.fillTypeIndex
          or command.sourceId ~= req.product.sourceId
          or not isInt(command.revision) then
        return nil, "BAD_REQUEST"
      end
      st.command = deepCopy(command)
      pub.command = deepCopy(command)
      pub.expectedCommandedLitres = 0
      local addressed, count = {}, 0
      if type(command.units) ~= "table" then st.commandMismatch = true end
      local units = type(command.units) == "table" and command.units or {}
      for _, unit in ipairs(units) do
        count = count + 1
        if type(unit) ~= "table" or type(unit.id) ~= "string" or addressed[unit.id]
            or not isInt(unit.index) or not isFin(unit.rate) or unit.rate < 0
            or unit.revision ~= command.revision then
          st.commandMismatch = true
        else
          addressed[unit.id] = unit
        end
      end
      if count ~= #secOut then st.commandMismatch = true end
      for i, sec in ipairs(secOut) do
        local unit = addressed[sec.id]
        local area = req.workAreas[i]
        if unit == nil or unit.index ~= sec.nativeIndex
            or not same(unit.sweep, area.sweep)
            or (unit.rate > 0) ~= sec.actuated then
          st.commandMismatch = true
        end
        sec.commandedLitres = unit and isFin(unit.rate) and unit.rate >= 0
          and sec.areaM2 * unit.rate or 0
        pub.expectedCommandedLitres = pub.expectedCommandedLitres + sec.commandedLitres
      end
      pub.commandSetMismatch = st.commandMismatch == true
    end
    if faults.deficitWeights then
      local sumW = 0
      for _, o in ipairs(cellsOut) do
        if o.state == "treat" and o.policyValue ~= nil then
          o.w = math.abs(req.policy.target - o.policyValue)
          if o.w <= 0 then o.w = 1 end
          sumW = sumW + o.w
        end
      end
      for _, o in ipairs(cellsOut) do
        o.share = (o.state == "treat" and sumW > 0) and (o.w / sumW) or 0
        o.w = nil
      end
    end

    local stores = {}
    for _, l in ipairs(st.layers) do st.stores[l] = reg.stores[l] end
    pub.token = {
      mv = F.membershipVersion(reg.sc), mg = F.membershipGeneration(reg.sc),
      perm = F.permissionRevision(reg), fingerprint = reg.geom.fingerprint,
      epoch = (res and res.epoch()) or 0, generations = {},
    }
    for _, l in ipairs(st.layers) do pub.token.generations[l] = reg.stores[l].generation end
    st.token = deepCopy(pub.token)
    st.cellState = {}
    for _, o in ipairs(cellsOut) do
      st.cellState[o.gx .. ":" .. o.gz] = { snap = o.snap, rx = o.rx, rz = o.rz }
      o.snap, o.rx, o.rz = nil, nil, nil
    end
    if faults.lossyReceipt then pub.token.perm = nil end
    pub.workAreas = secOut
    pub.cells = cellsOut
    pub.state = "decided"
    if faults.writeOnDecide then
      for _, o in ipairs(cellsOut) do
        if o.state == "treat" then F.setMembership(reg.stores[st.layers[1]], o.gx, o.gz, o.membership.fieldId) end
      end
    end
    return copyOut(st)
  end

  function M.view(reg, h)
    local st = stateOf(h)
    if st == nil or st.reg ~= reg then return nil, "UNKNOWN_RECEIPT" end
    return copyOut(st)
  end

  -- The controller must ask this before any native paint or source withdrawal.
  -- Settlement still handles an unexpected physical consequence as a held
  -- residual; it never retroactively treats this permit as a litre meter.
  function M.authorizePhysical(reg, h, ctx)
    if type(ctx) ~= "table" or ctx.isServer ~= true then return nil, "NOT_SERVER" end
    local st = stateOf(h)
    if st == nil or st.reg ~= reg then return nil, "UNKNOWN_RECEIPT" end
    if st.pub.state ~= "decided" then return nil, "NOT_DECIDED" end
    if st.command == nil then return nil, "COMMAND_MISSING" end
    if st.commandMismatch and not faults.ignoreCommandUnitSet then
      return nil, "COMMAND_MISMATCH"
    end
    local key = st.req.cycleKey.vehicleKey .. "\0" .. st.req.cycleKey.cycleSeq
    if not same(ctx.commands and ctx.commands[key], st.command) then
      return nil, "COMMAND_MISMATCH"
    end
    return deepCopy(st.command)
  end

  -- ---- settle -----------------------------------------------------------------------------------
  local function checkEvidence(m)
    local ev = m.evidence
    if ev == nil then
      if m.litres > 0 and not faults.nativeActiveEnough then return nil, "NO_DEBIT_EVIDENCE" end
      return true
    end
    if type(ev) ~= "table" then return nil, "BAD_MEASURE" end
    for k in pairs(ev) do
      if type(k) ~= "string" or not EVIDENCE_KEYS[k] then return nil, "BAD_MEASURE" end
    end
    if not EVIDENCE_KINDS[ev.kind] or not (isFin(ev.litres) and ev.litres >= 0) then return nil, "BAD_MEASURE" end
    if faults.nativeActiveEnough then return true end
    if ev.litres > m.litres + 1e-9 or ev.litres < m.litres - 1e-9 then return nil, "NO_DEBIT_EVIDENCE" end
    if m.debitedBy == "soil" then
      if ev.kind ~= "soilFallback" then return nil, "NO_DEBIT_EVIDENCE" end
    else
      if ev.kind == "soilFallback" then return nil, "NO_DEBIT_EVIDENCE" end
      if (ev.kind == "externalReceipt" or ev.kind == "partialSourceReceipt")
          and not nonEmptyString(ev.ref) then return nil, "NO_DEBIT_EVIDENCE" end
    end
    return true
  end

  local function checkMeasured(st, m, ctx)
    if type(m) ~= "table" then return nil, "BAD_MEASURE" end
    for k in pairs(m) do
      if type(k) ~= "string" then return nil, "BAD_MEASURE" end
      if MEASURED_CLIENT[k] and not faults.measuredClient then return nil, "CLIENT_AUTHORITY" end
      if FIELD_KEYS[k] and not faults.measuredClient then return nil, "CLIENT_FIELD" end
    end
    for k in pairs(m) do
      if not MEASURED_KEYS[k] and not faults.measuredClient then return nil, "BAD_MEASURE" end
    end
    local ck = m.cycleKey
    if type(ck) ~= "table" then return nil, "BAD_MEASURE" end
    for k in pairs(ck) do
      if not CYCLE_KEYS[k] and not (faults.gTimeKey and k == "gTime") then return nil, "BAD_MEASURE" end
    end
    if not nonEmptyString(ck.vehicleKey) or not isInt(ck.cycleSeq) then return nil, "BAD_MEASURE" end
    if not (isInt(m.fillTypeIndex) and nonEmptyString(m.sourceId)) then return nil, "BAD_MEASURE" end
    if not (isFin(m.litres) and m.litres >= 0) then return nil, "BAD_MEASURE" end
    if m.debitedBy ~= "native" and m.debitedBy ~= "soil" then return nil, "BAD_MEASURE" end
    if type(m.nativeActive) ~= "boolean" then return nil, "BAD_MEASURE" end
    if not (isFin(m.nativeLitres) and m.nativeLitres >= 0) then return nil, "BAD_MEASURE" end
    local cycleBad
    if faults.gTimeIdentity then cycleBad = (ctx ~= nil and ctx.gTime ~= st.openTime)
    else cycleBad = ck.vehicleKey ~= st.pub.cycleKey.vehicleKey or ck.cycleSeq ~= st.pub.cycleKey.cycleSeq end
    if cycleBad and not faults.ignoreCycle then return nil, "CYCLE_MISMATCH" end
    if m.fillTypeIndex ~= st.pub.product.fillTypeIndex or m.sourceId ~= st.pub.product.sourceId then return nil, "PRODUCT_MISMATCH" end
    if m.debitedBy == "soil" then
      if (m.nativeActive == true or m.nativeLitres > 0) and not faults.allowSoilWhileNative then return nil, "DOUBLE_DEBIT" end
    else
      if m.nativeActive ~= true then return nil, "NATIVE_INACTIVE" end
      if m.litres > m.nativeLitres + 1e-9 and not faults.overCredit then return nil, "OVER_CREDIT" end
    end
    return checkEvidence(m)
  end

  -- Physical truth first: every cell carries the litres that landed on it, credited or not.
  local function distribute(st, L)
    local pub = st.pub
    local credited, uncredited, offMap = 0, 0, 0
    for _, c in ipairs(pub.cells) do
      c.litres = L * c.share
      c.credited = false
      if not c.onMap then offMap = offMap + c.litres else uncredited = uncredited + c.litres end
    end
    pub.soilCredit, pub.uncredited, pub.offMapLitres = credited, uncredited, offMap
  end

  local function record(st, m, code)
    local pub = st.pub
    local active = false
    for _, section in ipairs(pub.workAreas or {}) do
      if section.actuated then active = true; break end
    end
    if not active and m.litres > 0 then pub.residualLitres = m.litres end
    pub.debit = { litres = m.litres, by = m.debitedBy }
    pub.evidence = m.evidence and deepCopy(m.evidence) or nil
    pub.soilDrain = (m.debitedBy == "soil" or faults.doubleDebit) and m.litres or 0
    if m.debitedBy == "soil" and faults.noSoilDebit then pub.soilDrain = 0 end
    pub.nativeCredit = (m.debitedBy == "native") and m.nativeLitres or 0
    pub.writes = 0
    if code == "MEASUREMENT_MISMATCH" or code == "COMMAND_MISMATCH" then
      -- An unexplained cycle delta cannot be assigned to any WorkArea or cell.
      pub.residualLitres = m.litres
      for _, c in ipairs(pub.cells) do c.litres, c.credited = 0, false end
      pub.soilCredit, pub.uncredited, pub.offMapLitres = 0, 0, 0
    else
      distribute(st, m.litres)
    end
    if code ~= nil then pub.state, pub.held = "held", code end
  end

  function M.settle(reg, h, measured, ctx)
    if type(ctx) ~= "table" or (ctx.isServer ~= true and not faults.clientAccepted) then return nil, "NOT_SERVER" end
    local st = stateOf(h)
    if st == nil or st.reg ~= reg then return nil, "UNKNOWN_RECEIPT" end
    local pub = st.pub
    if (pub.state == "settled" or pub.state == "held") and not faults.settleTwice then return nil, "ALREADY_SETTLED" end
    if pub.state == "open" then return nil, "NOT_DECIDED" end
    local ok, code = checkMeasured(st, measured, ctx)
    if not ok then return nil, code end

    local res = ctx.resolver
    local function held(c)
      record(st, measured, c)
      local hs = F.holdState(reg)
      pub.holds = { migration = hs.migration, rollback = hs.rollback }
      if faults.ackHold and (c == "MIGRATION_HOLD" or c == "ROLLBACK_HOLD") then
        F.acknowledgeHold(reg, c == "MIGRATION_HOLD" and "migration" or "rollback")
      end
      return copyOut(st)
    end

    local hs = F.holdState(reg)
    if not faults.ignoreMigration and hs.migration == true and not faults.writeOnHold then return held("MIGRATION_HOLD") end
    if not faults.ignoreRollback and hs.rollback == true and not faults.writeOnHold then return held("ROLLBACK_HOLD") end

    if not faults.cacheStores then
      for _, l in ipairs(st.layers) do
        if reg.stores[l] ~= st.stores[l] then return held("STALE_GENERATION") end
        if faults.generationHolds and reg.stores[l].generation ~= st.token.generations[l] then return held("STALE_GENERATION") end
      end
    end
    local tk = st.token
    local stale = tk.fingerprint ~= reg.geom.fingerprint
    if not faults.ignoreMv and F.membershipVersion(reg.sc) ~= tk.mv then stale = true end
    if not faults.ignoreEpoch and ((res and res.epoch()) or 0) ~= tk.epoch then stale = true end
    if faults.permFirst and F.permissionRevision(reg) ~= tk.perm then return held("PERMISSION_CHANGED") end
    if stale then return held("STALE_TOKEN") end
    if not faults.ignorePerm and F.permissionRevision(reg) ~= tk.perm then return held("PERMISSION_CHANGED") end

    -- compare-and-swap on EVERY decision input of EVERY listed cell, not on a counter
    if not faults.ignoreCas and not faults.globalCounter then
      for _, c in ipairs(pub.cells) do
        local cs = st.cellState[c.gx .. ":" .. c.gz]
        local watch = not (faults.casTreatedOnly and c.state ~= "treat")
        if watch and cs ~= nil then
          local now = resnap(st, reg, res, c, cs.snap, cs.rx, cs.rz)
          local was = cs.snap
          if faults.casOwnerOnly then
            if now.owner ~= was.owner then return held("CELL_CHANGED") end
          else
            if faults.casNoCrop then
              local t = {}
              for k, v in pairs(was) do if k ~= "crop" then t[k] = v end end
              was, now.crop = t, nil
            end
            if not same(now, was) then return held("CELL_CHANGED") end
          end
        end
      end
    end
    if faults.globalCounter and F.membershipGeneration(reg.sc) ~= tk.mg then return held("CELL_CHANGED") end

    local L = measured.litres
    if st.command ~= nil then
      local commandKey = st.req.cycleKey.vehicleKey .. "\0" .. st.req.cycleKey.cycleSeq
      local now = ctx.commands and ctx.commands[commandKey]
      if not same(now, st.command) then return held("COMMAND_MISMATCH") end
      if st.commandMismatch and not faults.ignoreCommandUnitSet then
        return held("COMMAND_MISMATCH")
      end
      local delta = L - pub.expectedCommandedLitres
      pub.commandDeltaLitres = delta
      if delta > 1e-9 and not faults.ignoreCommandMismatch then
        pub.residualLitres = L
        return held("MEASUREMENT_MISMATCH")
      end
      if delta < -1e-9 then
        local ev = measured.evidence
        local proof = ev and ctx.partialSourceReceipts and ctx.partialSourceReceipts[ev.ref]
        if (measured.evidence == nil or measured.evidence.kind ~= "partialSourceReceipt")
            or (not faults.trustClientPartialReceipt and
              (proof == nil or proof.verified ~= true or proof.litres ~= L
                or proof.fillTypeIndex ~= pub.product.fillTypeIndex
                or proof.sourceId ~= pub.product.sourceId
                or not same(proof.cycleKey, pub.cycleKey)))
            or faults.ignorePartialClassification then
          pub.residualLitres = L
          return held("MEASUREMENT_MISMATCH")
        end
        pub.shortSupply = { requested = pub.expectedCommandedLitres, delivered = L,
          sourceRef = measured.evidence.ref, allocation = "derived-from-cycle" }
      end
    end

    local physicalArea = 0
    for _, section in ipairs(pub.workAreas) do
      if section.actuated then physicalArea = physicalArea + section.areaM2 end
    end
    if physicalArea == 0 and L > 0 then
      pub.residualLitres = L
      return held("MEASUREMENT_MISMATCH")
    end
    local treat = {}
    for _, c in ipairs(pub.cells) do
      if c.landed == true and c.before ~= nil and (not faults.dropAtTarget or c.state == "treat") then
        treat[#treat + 1] = c
      end
    end

    if not faults.debitAfterBatch then record(st, measured, nil) else distribute(st, L) end
    if (L <= 0 and not faults.zeroLitresWrites) or #treat == 0 then
      pub.state = "settled"
      if faults.forceSpendClosed and #treat == 0 then pub.debit.litres = 1 end
      if faults.nativeCreditTouch then pub.nativeCredit = pub.soilCredit end
      return copyOut(st)
    end

    -- Option P: the credit of a cell is the litres that PHYSICALLY landed on it
    local ops = {}
    local after = {}
    for _, c in ipairs(treat) do
      local fid = c.membership.fieldId
      if F.membershipOf(reg.stores[st.layers[1]], c.gx, c.gz) == nil then
        ops[#ops + 1] = { kind = "membership", gx = c.gx, gz = c.gz, fieldId = fid }
      end
      after[c] = {}
      for _, e in ipairs(pub.effects) do
        local raw = c.before[e.layer] + e.perUnit * c.litres
        local nv
        if faults.noClamp then nv = raw else nv = Q(e.layer, raw) end
        if faults.clampOnly then
          local d = DOMAIN[e.layer]
          nv = raw
          if nv < d.min then nv = d.min elseif nv > d.max then nv = d.max end
        end
        if nv == nil or nv ~= nv then
          pub.state, pub.held = "held", "WRITE_REFUSED"
          pub.soilCredit, pub.writes = 0, 0
          return copyOut(st)
        end
        after[c][e.layer] = nv
        ops[#ops + 1] = { kind = "value", layer = e.layer, gx = c.gx, gz = c.gz, value = nv, fieldId = fid }
      end
    end
    local good, bcode
    if faults.perCellWrites then
      -- the OLD design: write cell by cell, stopping at the first refusal
      good = true
      local written = 0
      for _, o in ipairs(ops) do
        local r
        if o.kind == "membership" then r = F.setMembership(reg.stores[st.layers[1]], o.gx, o.gz, o.fieldId)
        else r = F.set(reg.stores[o.layer], o.gx, o.gz, o.value, o.fieldId) end
        if not r then good, bcode = false, "BATCH_REFUSED"; break end
        written = written + 1
      end
      pub.writes = written
    else
      good, bcode = M.store.applyBatch(reg, ops, { faultAtLiveOp = ctx.injectCommitFaultAt })
      if good then pub.writes = #ops end
    end
    if not good then
      pub.state, pub.held = "held", bcode == "ROLLBACK_HOLD" and "ROLLBACK_HOLD" or "WRITE_REFUSED"
      pub.soilCredit = 0
      if not faults.perCellWrites then pub.writes = 0 end
      pub.holds = F.holdState(reg)
      return copyOut(st)
    end
    if faults.debitAfterBatch then record(st, measured, nil) end
    if faults.touchOtherLayers then
      for _, c in ipairs(treat) do
        for _, l in ipairs(reg.layers) do
          local isEffect = false
          for _, e in ipairs(pub.effects) do if e.layer == l then isEffect = true end end
          if not isEffect then
            local v = F.get(reg.stores[l], c.gx, c.gz)
            if v ~= nil then F.set(reg.stores[l], c.gx, c.gz, v + 1, c.membership.fieldId) end
          end
        end
      end
    end
    local credit = 0
    for _, c in ipairs(treat) do
      c.after = after[c]
      c.credited = true
      credit = credit + c.litres
    end
    pub.state = "settled"
    pub.soilCredit = faults.overCredit and (L * 2) or credit
    pub.uncredited = math.max(0, pub.debit.litres - pub.soilCredit - pub.offMapLitres)
    if faults.nativeCreditTouch then pub.nativeCredit = pub.soilCredit end
    if faults.callsLoad then F.loadBundle(reg, F.serialiseBundle(reg)) end
    return copyOut(st)
  end

  return M
end

-- ---------------------------------------------------------------------------------------------
-- Row helpers
-- ---------------------------------------------------------------------------------------------
local OBSERVED = {}
local function note(code) if code ~= nil then OBSERVED[code] = true end end

local function deepEq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not deepEq(v, b[k]) then return false end end
  for k in pairs(b) do if a[k] == nil then return false end end
  return true
end

local function noteView(d)
  for _, c in ipairs(d.cells or {}) do
    if c.state == "withhold" then note(c.reason) end
  end
  if d.held ~= nil then note(d.held) end
end

local function refused(api, h, code, want, what)
  if h ~= nil then fail(what .. ": expected refusal " .. want .. " but a result came back") end
  note(code)
  expectEq(code, want, what)
end

local function begin2(api, W, request)
  local h, c1 = need(api, "open")(W.reg, request, W.ctx)
  if h == nil then fail("open refused: " .. tostring(c1)) end
  local d, c2 = need(api, "decide")(W.reg, h, W.ctx)
  if d == nil then fail("decide refused: " .. tostring(c2)) end
  noteView(d)
  return h, d
end

local function bind2(api, W, h, request, decision)
  if api ~= SoilApplicationReceipt then return decision end
  local key = request.cycleKey.vehicleKey .. "\0" .. request.cycleKey.cycleSeq
  local command = W.ctx.commands and W.ctx.commands[key]
  if command == nil then return nil, "COMMAND_MISSING" end
  return api.bindCommand(W.reg, h, command, W.ctx)
end

local function permit2(api, W, h, request)
  if api ~= SoilApplicationReceipt then
    return need(api, "authorizePhysical")(W.reg, h, W.ctx)
  end
  local first
  for _, area in ipairs(request.workAreas) do
    W.ctx.workArea = W.vehicle.spec_workArea.workAreas[area.nativeIndex]
    local permit, reason = api.authorizePhysical(W.reg, h, W.ctx, area.id)
    if permit == nil then return nil, reason end
    first = first or permit
  end
  return first
end

local function preparePhysical(api, W, h, request, litres)
  if api ~= SoilApplicationReceipt then return true end
  local decision = api.view(W.reg, h)
  if decision.command ~= nil then return true end
  local key = request.cycleKey.vehicleKey .. "\0" .. request.cycleKey.cycleSeq
  local totalArea = 0
  for _, area in ipairs(decision.workAreas or {}) do
    if area.actuated then totalArea = totalArea + area.areaM2 end
  end
  W.ctx.commands = W.ctx.commands or {}
  if W.ctx.commands[key] == nil then
    local units = {}
    for _, area in ipairs(decision.workAreas or {}) do
      local reqArea
      for _, candidate in ipairs(request.workAreas) do
        if candidate.id == area.id then reqArea = candidate; break end
      end
      units[#units + 1] = { id = area.id, index = area.nativeIndex,
        sweep = deepCopy(reqArea.sweep), revision = 1,
        rate = area.actuated and (litres > 0 and litres / totalArea or 1) or 0 }
    end
    W.ctx.commands[key] = { unit = "L_PER_M2", revision = 1,
      vehicleKey = request.cycleKey.vehicleKey,
      cycleSeq = request.cycleKey.cycleSeq,
      fillTypeIndex = request.product.fillTypeIndex,
      sourceKind = request.product.sourceKind,
      sourceId = request.product.sourceId, units = units }
  end
  local bound, why = api.bindCommand(W.reg, h, W.ctx.commands[key], W.ctx)
  if bound == nil then return nil, why end
  return permit2(api, W, h, request)
end

local function settleOf(api, W, h, request, litres, mo)
  local m = W.measured(request, litres, mo)
  if api == SoilApplicationReceipt then
    -- Real-module path: modeled predecessor and one paired end. HookManager's
    -- exact installed wrapper is separately exercised by R8; this fixture
    -- cannot claim native-engine or whole-cycle physical proof.
    local decision = api.view(W.reg, h)
    if decision.command == nil then
      local prepared, why = preparePhysical(api, W, h, request, litres)
      if prepared == nil then fail("prework refused: " .. tostring(why)) end
    end
    local bound = api.view(W.reg, h)
    if bound ~= nil then
      local initialLevel = mo and mo.initialLevel or 1000000000
      W.vehicle.level = initialLevel
      local capture = W.ctx.capture
      local zeroGrant
      if bound.expectedCommandedLitres == 0 then
        zeroGrant = capture:sealSuppression(W.vehicle)
      end
      local wrapped = SoilSpotCycleCapture.wrapProcessor(capture,
        function(vehicle_)
          vehicle_.spec_sprayer.workAreaParameters.isActive = true
          return 1, 1
        end, function() return true end, zeroGrant)
      local admission = W.ctx.admissions[request.cycleKey.vehicleKey
        .. "\0" .. request.cycleKey.cycleSeq]
      for _, area in ipairs(request.workAreas) do
        -- Native invokes every admitted WorkArea; a commanded closed sibling
        -- still reaches the permanent gate and must be suppressed there.
        if admission.prepared[area.id] ~= nil then
          local live = W.vehicle.spec_workArea.workAreas[area.nativeIndex]
          live.preprocessingFunction(W.vehicle, live, 16)
          wrapped(W.vehicle, live, 16)
        end
      end
      if type(litres) == "number" and litres >= 0 and litres < 1000000000 then
        W.vehicle.level = W.vehicle.level - litres
      end
      local actual = initialLevel - W.vehicle.level
      local savedHook, receipt = HookManager, {}
      HookManager = setmetatable({ consumeSprayerSpotNativeEndEvidence =
        function(sealed, matched, vehicle_)
          if sealed ~= receipt or matched ~= capture
              or vehicle_ ~= W.vehicle then return nil end
          return { source = W.vehicle, index = 1,
            fillType = request.product.fillTypeIndex,
            before = initialLevel, after = W.vehicle.level,
            delta = actual, commanded = bound.expectedCommandedLitres,
            clampResidual = 0, nativeActive = actual > 0 }
        end }, { __index = savedHook })
      local finalizer = SoilSpotCycleCapture.makeEndFinalizer(capture)
      local finished = finalizer({}, W.vehicle, receipt)
      local outcome = SoilSpotCycleCapture.takeEndOutcome(capture, W.vehicle)
      HookManager = savedHook
      W.ctx.endedToken = outcome and outcome.token
      if not finished then
        fail("modeled private end refused: outcome=" .. tostring(outcome and outcome.reason)
          .. " captureFault=" .. tostring(capture:faultFor(W.vehicle))
          .. " expected=" .. tostring(bound.expectedCommandedLitres)
          .. " actual=" .. tostring(actual))
      end
      if mo and mo.deferSettle then return W.ctx.endedToken end
    end
    local r, code = api.settle(W.reg, h, W.ctx)
    if r == nil then fail("settle refused: " .. tostring(code)) end
    noteView(r)
    return r
  end
  local r, code = need(api, "settle")(W.reg, h, m, W.ctx)
  if r == nil then fail("settle refused: " .. tostring(code)) end
  noteView(r)
  return r
end

-- State/refusal controls must call the production paired API with its actual
-- server context. The historical reference model still receives its measured
-- carrier; production cannot accept one from a caller.
local function attemptSettle(api, W, h, request, litres, mo)
  if api == SoilApplicationReceipt then
    return api.settle(W.reg, h, W.ctx)
  end
  return need(api, "settle")(W.reg, h,
    W.measured(request, litres, mo), W.ctx)
end

-- Physical litres are conserved: what the debit says went through the sprayer is exactly what the
-- cells say landed, and each litre is credited, uncredited on the field, or off the map.
local function conserve(r, what)
  what = what or "receipt"
  expect(type(r.debit) == "table", what .. ": no debit")
  local sum = 0
  for _, c in ipairs(r.cells or {}) do sum = sum + (c.litres or 0) end
  expectNear(sum + (r.residualLitres or 0), r.debit.litres,
    what .. ": cell allocations plus explicit mismatch equal physical debit")
  expectNear((r.soilCredit or 0) + (r.uncredited or 0) + (r.offMapLitres or 0)
    + (r.residualLitres or 0), r.debit.litres,
    what .. ": credited + uncredited + off-map + residual is the physical debit")
end

local function expectHeld(r, code, litres)
  expectEq(r.state, "held", "state")
  expectEq(r.held, code, "held cause; commanded=" .. tostring(r.expectedCommandedLitres)
    .. " delta=" .. tostring(r.commandDeltaLitres)
    .. " native=" .. tostring(r.nativeCredit)
    .. " residual=" .. tostring(r.residualLitres))
  expectEq(r.writes, 0, "writes on a held cycle")
  expectEq(r.soilCredit, 0, "soil credit on a held cycle")
  expect(type(r.debit) == "table", "a held cycle must still record the physical debit")
  expectNear(r.debit.litres, litres, "recorded debit")
  conserve(r, "held receipt")
end

local function reasons(d)
  local out = {}
  for _, c in ipairs(d.cells) do out[c.gx .. ":" .. c.gz] = c.reason end
  return out
end

local function sec1(W, cells) return W.sec("S1", cells) end

-- Two adjacent cells, both in field 5, with values v1 and v2 on nitrogen.
local function opposing(W, gx1, gz1, v1, gx2, gz2, v2)
  return pair(W, gx1, gz1, v1, gx2, gz2, v2)
end

-- A world where every cell has its VALUE and no membership (a plough or a geometry reload),
-- so the resolver is the only thing that can say which field a cell is in.
local function forgottenWorld(cellsAndValues, fid)
  local W = newWorld()
  for _, cv in ipairs(cellsAndValues) do
    W.put("nitrogen", cv[1], cv[2], fid or 5, cv[3])
    W.res.field(cv[1], cv[2], fid or 5)
  end
  W.forget("plough")
  return W
end

local function withSpies(names, fn)
  local counts, saved = {}, {}
  for _, n in ipairs(names) do
    counts[n] = 0
    saved[n] = FG[n]
    FG[n] = function(...) counts[n] = counts[n] + 1; return saved[n](...) end
  end
  local ok, err = pcall(fn)
  for _, n in ipairs(names) do FG[n] = saved[n] end
  if not ok then error(err, 0) end
  return counts
end

-- Every ownership and value of the cells a receipt may touch, as one comparable string.
local function cellsKey(W, cells, layers)
  local parts = {}
  for _, c in ipairs(cells) do
    parts[#parts + 1] = c.gx .. ":" .. c.gz .. "=" .. tostring(W.owner(c.gx, c.gz))
    for _, l in ipairs(layers) do parts[#parts + 1] = l .. tostring(W.get(l, c.gx, c.gz)) end
  end
  return table.concat(parts, ";")
end

-- The identities of the live store objects of a registry, to prove none was replaced.
local function storeIds(reg)
  local out = { sc = reg.sc, agg = reg.agg }
  for _, l in ipairs(reg.layers) do out[l] = reg.stores[l] end
  return out
end
local function sameStores(reg, ids)
  if reg.sc ~= ids.sc or reg.agg ~= ids.agg then return false end
  for _, l in ipairs(reg.layers) do if reg.stores[l] ~= ids[l] then return false end end
  return true
end

local ROWS = {}
local ROW_BY_ID = {}
local function row(id, fn)
  local r = { id = id, fn = fn }
  ROWS[#ROWS + 1] = r
  ROW_BY_ID[id] = r
end

local function runRow(r, api, S)
  local ok, res = pcall(r.fn, api, S)
  if not ok then return false, tostring(res) end
  if res ~= true then return false, "the row did not return true (" .. tostring(res) .. ")" end
  return true
end

-- =============================================================================================
-- GROUP R1: opposing adjacent 2 m cells decided in ONE pass. A physically
-- active indivisible unit lands on both supported cells, including at target.
-- =============================================================================================
local function opposingRow(id, gx1, v1, gx2, v2, wantA, wantB)
  row(id, function(api)
    local W = newWorld()
    local A, B = opposing(W, gx1, 200, v1, gx2, 200, v2)
    local req = W.req({ workAreas = { sec1(W, { A, B }) } })
    local h, d = begin2(api, W, req)
    local a = mustCell(d, "S1", gx1, 200)
    local b = mustCell(d, "S1", gx2, 200)
    expectEq(a.state, wantA, "the cell at gx " .. gx1)
    expectEq(b.state, wantB, "the cell at gx " .. gx2)
    local treatCell, skipCell = a, b
    if wantA == "skip" then treatCell, skipCell = b, a end
    expectEq(skipCell.reason, "at-target", "the skipped cell's reason")
    expectNear(treatCell.cx - skipCell.cx, (treatCell.gx - skipCell.gx) * 2, "the cells are 2 m apart")
    local s = d.workAreas[1]
    expectEq(#s.creditMask, 2, "credit mask length")
    expectEq(s.creditMask[1], true, "the first supported landing is credited")
    expectEq(s.creditMask[2], true, "the second supported landing is credited")
    expectEq(s.actuated, true, "mixed known section physically applies")
    expectNear(s.allocationShare, 1, "the section's whole share of the pass")
    local r = settleOf(api, W, h, req, 10)
    expectEq(r.state, "settled", "state")
    expectEq(r.writes, 2, "both physically landed values are written")
    expectNear(mustCell(r, "S1", treatCell.gx, 200).litres, 5, "litres that landed on the treated cell")
    expectNear(mustCell(r, "S1", skipCell.gx, 200).litres, 5, "litres that landed on the skipped cell")
    expectNear(r.soilCredit, 10, "both supported landings have Soil effect")
    expectNear(r.uncredited, 0, "no at-target landing disappears")
    conserve(r)
    expectNear(W.get("nitrogen", treatCell.gx, 200), Q("nitrogen", 20 + 2 * 5), "the treated cell")
    local prior = (skipCell.gx == gx1) and v1 or v2
    expectNear(W.get("nitrogen", skipCell.gx, 200), Q("nitrogen", prior + 2 * 5),
      "the at-target neighbour also receives product")
    return true
  end)
end
opposingRow("R1-OPPOSING-SAME-TILE", 100, 20, 101, 80, "treat", "skip")
opposingRow("R1-OPPOSING-ACROSS-TILE-EDGE", 31, 20, 32, 80, "treat", "skip")
opposingRow("R1-OPPOSING-MIRRORED", 100, 80, 101, 20, "skip", "treat")
opposingRow("R1-OPPOSING-MIRRORED-ACROSS-EDGE", 31, 80, 32, 20, "skip", "treat")

row("R1-OPPOSING-ABOVE-TARGET", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 80, 101, 200, 20)
  local req = W.req({ policy = { kind = "aboveTarget", layer = "nitrogen", target = 50 },
    effects = { { layer = "nitrogen", perUnit = -2 } }, workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "the high cell")
  expectEq(mustCell(d, "S1", 101, 200).state, "skip", "the low cell")
  local r = settleOf(api, W, h, req, 10)
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 80 - 2 * 5), "the high cell is reduced by what landed on it")
  expectNear(W.get("nitrogen", 101, 200), Q("nitrogen", 20 - 2 * 5),
    "the low cell also receives the coarse physical pass")
  conserve(r)
  return true
end)

row("R1-TWO-WORKAREAS-ONE-CELL-EACH", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { W.sec("S1", { A }), W.sec("S2", { B }) } })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "section S1")
  expectEq(mustCell(d, "S2", 101, 200).state, "skip", "section S2")
  expectEq(d.workAreas[1].creditMask[1], true, "S1 credit eligibility")
  expectEq(d.workAreas[2].creditMask[1], false, "S2 credit eligibility")
  expectEq(d.workAreas[1].actuated, true, "S1 applies")
  expectEq(d.workAreas[2].actuated, false, "independent at-target section closes")
  expectNear(d.workAreas[1].allocationShare, 1, "S1 carries the pass")
  expectNear(d.workAreas[2].allocationShare, 0, "closed S2 carries none")
  local r = settleOf(api, W, h, req, 8)
  expectEq(r.writes, 1, "writes; state=" .. tostring(r.state)
    .. " held=" .. tostring(r.held) .. " expected="
    .. tostring(r.expectedCommandedLitres))
  expectNear(mustCell(r, "S2", 101, 200).litres, 0, "S2 receives no product")
  expectNear(r.soilCredit, 8, "all physical product lands on S1")
  expectNear(r.uncredited, 0, "no hidden spend")
  conserve(r)
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 20 + 2 * 8), "S1 cell")
  expectEq(W.get("nitrogen", 101, 200), 80, "S2 cell")
  return true
end)

row("R1-SHARE-IS-BY-SWEPT-AREA", function(api)
  local W = newWorld()
  for gx = 100, 102 do W.put("nitrogen", gx, 200, 5, 10) end
  local req = W.req({ policy = { kind = "uniform" }, effects = { { layer = "nitrogen", perUnit = 1 } },
    workAreas = { W.sec("S1", { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }), W.sec("S2", { { gx = 102, gz = 200 } }) } })
  local h, d = begin2(api, W, req)
  expectNear(d.workAreas[1].areaM2, 8, "S1 swept area")
  expectNear(d.workAreas[2].areaM2, 4, "S2 swept area")
  expectNear(d.workAreas[1].allocationShare, 8 / 12, "S1 share: a wider section carries a larger share")
  expectNear(d.workAreas[2].allocationShare, 4 / 12, "S2 share")
  local r = settleOf(api, W, h, req, 12)
  for gx = 100, 102 do expectNear(mustCell(r, "S1", gx, 200).litres, 4, "litres on the cell at gx " .. gx) end
  expectNear(r.soilCredit, 12, "credit")
  conserve(r)
  return true
end)

row("R1-SHARE-IS-NOT-THE-DEFICIT", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 10, 101, 200, 40)
  local req = W.req({ effects = { { layer = "nitrogen", perUnit = 0.5 } }, workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "A")
  expectEq(mustCell(d, "S1", 101, 200).state, "treat", "B")
  local r = settleOf(api, W, h, req, 50)
  expectNear(mustCell(r, "S1", 100, 200).litres, 25, "litres on A: the same area gets the same litres however far below target")
  expectNear(mustCell(r, "S1", 101, 200).litres, 25, "litres on B")
  expectNear(r.soilCredit, 50, "both cells treated, the whole pass is credited")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 10 + 0.5 * 25), "A")
  expectNear(W.get("nitrogen", 101, 200), Q("nitrogen", 40 + 0.5 * 25), "B")
  conserve(r)
  return true
end)

row("R1-UNACTUATED-WORKAREA-GETS-NO-LITRES", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 10, 101, 200, 10)
  local req = W.req({ policy = { kind = "uniform" }, workAreas = { W.sec("S1", { A }), W.sec("S2", { B }, { actuated = false }) } })
  local h, d = begin2(api, W, req)
  expectNear(d.workAreas[1].allocationShare, 1, "the one applying section carries the whole pass")
  expectNear(d.workAreas[2].allocationShare, 0, "a section that is not applying carries none")
  expectEq(d.workAreas[2].actuated, false, "and is reported as not applying, because the REQUEST said so")
  expectEq(d.workAreas[2].creditMask[1], false, "its cell is not credited")
  local r = settleOf(api, W, h, req, 10)
  expectNear(mustCell(r, "S1", 100, 200).litres, 10, "the whole pass lands under the applying section")
  expectEq(W.get("nitrogen", 101, 200), 10, "the cell under the closed section is untouched")
  conserve(r)
  return true
end)

row("R1-ALL-KNOWN-NO-NEED-CLOSES", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 60, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "skip", "A")
  expectEq(mustCell(d, "S1", 101, 200).state, "skip", "B")
  expectEq(d.workAreas[1].actuated, false, "known no-need section closes")
  expectNear(d.workAreas[1].allocationShare, 0, "closed section carries no share")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.state, "settled", "state")
  expectEq(r.writes, 0, "writes")
  expectNear(r.soilCredit, 0, "soil credit")
  expectNear(r.debit.litres, 0, "no physical pass occurs")
  expectNear(r.uncredited, 0, "no product to misreport")
  conserve(r)
  expectEq(bundleKey(W.reg), snap, "an all-skip pass writes nothing")
  return true
end)

-- D2 owner correction. The R1/R3-R12 model, physical-debit oracle and fault map
-- use the same rule; production receipt and native activation remain absent.
row("D2-ALL-KNOWN-NO-NEED-CLOSES-ZERO-DEBIT", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 60, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) },
    commandUnits = { S1 = 0 } })
  local h, d = begin2(api, W, req)
  expectEq(d.workAreas[1].actuated, false, "known all-at-target section closes")
  d = bind2(api, W, h, req, d)
  expect(d ~= nil, "closed unit command binds after decision")
  expect(permit2(api, W, h, req) ~= nil,
    "explicit zero unit command is valid before the closed pass")
  expectNear(d.workAreas[1].allocationShare, 0, "closed section has no physical share")
  local before = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.state, "settled", "zero-spend cycle settles")
  expectNear(r.debit.litres, 0, "no product leaves the source")
  expectNear(r.soilCredit, 0, "no product effect")
  expectEq(bundleKey(W.reg), before, "no Soil write")
  local W2 = newWorld()
  local C, D = opposing(W2, 100, 200, 60, 101, 200, 80)
  local req2 = W2.req({ workAreas = { sec1(W2, { C, D }) },
    commandUnits = { S1 = 0 } })
  local h2 = begin2(api, W2, req2)
  if api == SoilApplicationReceipt then
    local bound = bind2(api, W2, h2, req2, api.view(W2.reg, h2))
    expect(bound ~= nil and permit2(api, W2, h2, req2) ~= nil,
      "unexpected-debit control starts from an explicit closed command")
  end
  local unexpected = settleOf(api, W2, h2, req2, 1)
  expectHeld(unexpected, "MEASUREMENT_MISMATCH", 1)
  expectNear(unexpected.residualLitres, 1, "unexplained physical debit is visible")
  return true
end)

row("D2-ACTUAL-LANDING-AFFECTS-AT-TARGET-SQUARE", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) },
    commandUnits = { S1 = 1.25 } })
  local h, d = begin2(api, W, req)
  expectEq(d.workAreas[1].actuated, true, "mixed known section physically applies")
  d = bind2(api, W, h, req, d)
  expect(d ~= nil, "mixed known command binds after decision")
  expect(permit2(api, W, h, req) ~= nil,
    "landed-at-target physical pass has a complete command before paint")
  local r = settleOf(api, W, h, req, 10)
  expectNear(mustCell(r, "S1", 100, 200).litres, 5, "needy landing")
  expectNear(mustCell(r, "S1", 101, 200).litres, 5, "at-target landing")
  expectNear(r.soilCredit, 10, "both supported landings have Soil effect")
  expectNear(r.uncredited, 0, "at-target landing is not silently discarded")
  expectEq(W.get("nitrogen", 100, 200), Q("nitrogen", 30), "needy square effect")
  expectEq(W.get("nitrogen", 101, 200), Q("nitrogen", 90), "at-target square effect")
  conserve(r)
  return true
end)

row("D2-MIXED-UNKNOWN-INDIVISIBLE-SECTION-CLOSES", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 20)
  W.res.field(100, 200, 5)
  W.res.field(101, 200, 5)
  local req = W.req({ workAreas = { W.rect("S1", 100, 200, 101, 200) },
    commandUnits = { S1 = 0 } })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "known needy square")
  d = bind2(api, W, h, req, d)
  expect(d ~= nil, "mixed unknown command binds after decision")
  expect(permit2(api, W, h, req) ~= nil,
    "mixed-unknown closed unit has an explicit zero command")
  expectEq(mustCell(d, "S1", 101, 200).reason, "UNKNOWN_VALUE", "unknown neighbour")
  expectEq(d.workAreas[1].actuated, false, "Graham's mixed-unknown section closes")
  expectNear(d.workAreas[1].allocationShare, 0, "closed section has no physical share")
  local before = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 0)
  expectNear(r.debit.litres, 0, "zero physical spend")
  expectEq(bundleKey(W.reg), before, "no Soil effect")
  return true
end)

row("D2-OPEN-PLUS-CLOSED-UNEXPECTED-DEBIT-HOLDS", function(api)
  local function world()
    local W = newWorld()
    local A, B = opposing(W, 100, 200, 20, 101, 200, 80)
    local req = W.req({ workAreas = { W.sec("S1", { A }), W.sec("S2", { B }) },
      commandUnits = { S1 = 2, S2 = 0 } })
    local h, d = begin2(api, W, req)
    d = bind2(api, W, h, req, d)
    expect(d ~= nil, "complete open/closed command binds after decision")
    local permit, why = permit2(api, W, h, req)
    expect(permit ~= nil,
      "complete open/closed commands are permitted before paint: " .. tostring(why))
    expectEq(d.workAreas[1].actuated, true, "needy WorkArea opens")
    expectEq(d.workAreas[2].actuated, false, "at-target WorkArea closes")
    expectNear(d.workAreas[1].commandedLitres, 8, "server command for open unit")
    expectNear(d.workAreas[2].commandedLitres, 0, "explicit zero command for closed unit")
    expectNear(d.expectedCommandedLitres, 8, "one cycle command")
    return W, req, h
  end
  local W, req, h = world()
  local before = bundleKey(W.reg)
  local leaked = settleOf(api, W, h, req, 10)
  expectHeld(leaked, "MEASUREMENT_MISMATCH", 10)
  expectNear(leaked.commandDeltaLitres, 2, "the unexplained cycle excess")
  expectNear(leaked.residualLitres, 10, "no cell is assigned unproved product")
  expectEq(leaked.writes, 0, "no Soil publication on mixed-cycle mismatch")
  expectEq(bundleKey(W.reg), before, "the store remains unchanged")
  local W2, req2, h2 = world()
  local honest = settleOf(api, W2, h2, req2, 8)
  expectEq(honest.state, "settled", "matching measured cycle may settle")
  expectNear(mustCell(honest, "S1", 100, 200).litres, 8, "open cell receives only its commanded cycle")
  expectNear(mustCell(honest, "S2", 101, 200).litres, 0, "closed cell receives none")
  conserve(honest)
  return true
end)

row("D2-COMMANDED-SHORT-SUPPLY-IS-EXPLICIT", function(api)
  local function world()
    local W = newWorld()
    W.put("nitrogen", 100, 200, 5, 20)
    local req = W.req({ workAreas = { W.sec("S1", { { gx = 100, gz = 200 } }) },
      commandUnits = { S1 = 2 } })
    local h, d = begin2(api, W, req)
    d = bind2(api, W, h, req, d)
    expect(d ~= nil, "short-supply command binds after decision")
    local permit, why = permit2(api, W, h, req)
    expect(permit ~= nil,
      "short-supply case begins with valid physical command: " .. tostring(why))
    expectNear(d.expectedCommandedLitres, 8, "requested cycle litres")
    return W, req, h
  end
  local W, req, h = world()
  local short = settleOf(api, W, h, req, 6,
    { partialSourceRef = "tank:cycle:1", initialLevel = 6 })
  expectEq(short.state, "settled", "verified partial source settles")
  expectNear(short.shortSupply.requested, 8, "requested litres")
  expectNear(short.shortSupply.delivered, 6, "measured delivered litres")
  expectEq(short.shortSupply.allocation, "derived-from-cycle", "cell litres are not individually metered")
  expectNear(mustCell(short, "S1", 100, 200).litres, 6, "only proved physical quantity is allocated")
  conserve(short)
  local W2, req2, h2 = world()
  local before = bundleKey(W2.reg)
  if api == SoilApplicationReceipt then
    local claim = W2.measured(req2, 6)
    claim.sourceKind = req2.product.sourceKind
    local unknown, why = api.settle(W2.reg, h2, claim, W2.ctx)
    refused(api, unknown, why, "NOT_SERVER",
      "caller-reported short supply without a private tank delta")
  else
    local unknown = settleOf(api, W2, h2, req2, 6)
    expectHeld(unknown, "MEASUREMENT_MISMATCH", 6)
    expectNear(unknown.commandDeltaLitres, -2, "unexplained shortfall is signed")
  end
  expectEq(bundleKey(W2.reg), before, "unexplained shortfall publishes nothing")
  local W3, req3, h3 = world()
  local forged = settleOf(api, W3, h3, req3, 6, {
    evidence = { kind = "partialSourceReceipt", litres = 6, ref = "forged:client" },
    noEvidence = api == SoilApplicationReceipt,
  })
  expectHeld(forged, "MEASUREMENT_MISMATCH", 6)
  expectEq(forged.writes, 0, "a named but unverified source receipt cannot publish")
  if api == SoilApplicationReceipt then
    local W4, req4, h4 = world()
    local notEmpty = settleOf(api, W4, h4, req4, 6, { initialLevel = 7 })
    expectHeld(notEmpty, "MEASUREMENT_MISMATCH", 6)
    expectEq(notEmpty.writes, 0,
      "under-debit with stock still available is not a verified short supply")
  end
  return true
end)

row("D2-EQUAL-TOTAL-UNIT-SWAP-AND-SET-IDENTITY-HOLD", function(api)
  local variants = {
    { "equal-total A/B actuation swap", function(c) c.units[1].rate, c.units[2].rate = 0, 2 end },
    { "missing closed command", function(c) table.remove(c.units, 2) end },
    { "duplicate command", function(c) c.units[2] = deepCopy(c.units[1]) end },
    { "extra command", function(c) c.units[3] = deepCopy(c.units[2]) end },
    { "wrong WorkArea id", function(c) c.units[1].id = "veh-1:99" end },
    { "wrong WorkArea index", function(c) c.units[1].index = 99 end },
    { "wrong processing sweep", function(c) c.units[1].sweep.start.x = c.units[1].sweep.start.x + 2 end },
    { "wrong command revision", function(c) c.units[1].revision = 2 end },
  }
  for _, variant in ipairs(variants) do
    local W = newWorld()
    local A, B = opposing(W, 100, 200, 20, 101, 200, 80)
    local req = W.req({ workAreas = { W.sec("S1", { A }), W.sec("S2", { B }) },
      commandUnits = { S1 = 2, S2 = 0 } })
    local key = req.cycleKey.vehicleKey .. "\0" .. req.cycleKey.cycleSeq
    variant[2](W.ctx.commands[key])
    local h, d = begin2(api, W, req)
    local before = bundleKey(W.reg)
    if api == SoilApplicationReceipt then
      expectEq(d.command, nil, "decide cannot ingest " .. variant[1])
      local bound, reason = api.bindCommand(W.reg, h, W.ctx.commands[key], W.ctx)
      expectEq(bound, nil, variant[1] .. " is rejected at explicit binding")
      expectEq(reason, "COMMAND_MISMATCH", variant[1] .. " refuses before paint")
      W.ctx.workArea = W.vehicle.spec_workArea.workAreas[req.workAreas[1].nativeIndex]
      local permit, why = api.authorizePhysical(W.reg, h, W.ctx, req.workAreas[1].id)
      expectEq(permit, nil, variant[1] .. " never receives physical permit")
      expectEq(why, "COMMAND_MISSING", "rejected candidate was never published")
    else
      expectEq(d.commandSetMismatch, true, variant[1] .. " is visible before debit")
      local permit, reason = need(api, "authorizePhysical")(W.reg, h, W.ctx)
      expectEq(permit, nil, variant[1] .. " never receives physical permit")
      expectEq(reason, "COMMAND_MISMATCH", variant[1] .. " refuses before paint")
      local held = settleOf(api, W, h, req, 8)
      expectHeld(held, "COMMAND_MISMATCH", 8)
      expectNear(held.residualLitres, 8, variant[1] .. " keeps all measured litres unallocated")
      expectEq(held.writes, 0, variant[1] .. " publishes no Soil cells")
    end
    expectEq(bundleKey(W.reg), before, variant[1] .. " leaves persistent state unchanged")
  end
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { W.sec("S1", { A }), W.sec("S2", { B }) },
    commandUnits = { S1 = 2, S2 = 0 } })
  local h, d = begin2(api, W, req)
  local key = req.cycleKey.vehicleKey .. "\0" .. req.cycleKey.cycleSeq
  if api == SoilApplicationReceipt then
    expectEq(d.command, nil, "decide is command-free")
    expect(api.bindCommand(W.reg, h, W.ctx.commands[key], W.ctx) ~= nil,
      "the original unit set explicitly binds")
  else
    expectEq(d.commandSetMismatch, false, "the original unit set is complete")
  end
  W.ctx.commands[key].units[1].sweep.start.x = W.ctx.commands[key].units[1].sweep.start.x + 2
  W.ctx.workArea = W.vehicle.spec_workArea.workAreas[req.workAreas[1].nativeIndex]
  local permit, reason = need(api, "authorizePhysical")(W.reg, h, W.ctx,
    api == SoilApplicationReceipt and req.workAreas[1].id or nil)
  expectEq(permit, nil, "revised command has no physical permit")
  expectEq(reason, "COMMAND_MISMATCH", "command change is caught before paint")
  local before = bundleKey(W.reg)
  if api ~= SoilApplicationReceipt then
    local changed = settleOf(api, W, h, req, 8)
    expectHeld(changed, "COMMAND_MISMATCH", 8)
    expectNear(changed.residualLitres, 8, "changed command leaves all measured litres unallocated")
  end
  expectEq(bundleKey(W.reg), before, "revised command writes nothing")
  local Wmissing = newWorld()
  Wmissing.put("nitrogen", 100, 200, 5, 20)
  local missingReq = Wmissing.req({ workAreas = {
    Wmissing.sec("S1", { { gx = 100, gz = 200 } }) } })
  local missingHandle = begin2(api, Wmissing, missingReq)
  local noPermit, missingReason = need(api, "authorizePhysical")(
    Wmissing.reg, missingHandle, Wmissing.ctx,
    api == SoilApplicationReceipt and missingReq.workAreas[1].id or nil)
  expectEq(noPermit, nil, "unbound legacy request has no physical permit")
  expectEq(missingReason, "COMMAND_MISSING", "missing command is refused before paint")
  return true
end)

row("R1-CREDIT-IS-NOT-A-VALVE", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  local forbidden = { "mask", "masks", "rate", "rates", "closed", "valve", "valves", "open", "off", "on" }
  local function clean(t, where)
    for _, k in ipairs(forbidden) do expectEq(t[k], nil, where .. " carries no '" .. k .. "' (credit eligibility is not a valve)") end
  end
  clean(d, "the receipt")
  clean(d.workAreas[1], "the section")
  for _, c in ipairs(d.cells) do clean(c, "the cell") end
  local want = { "actuated", "allocationShare", "areaM2", "cells", "creditMask", "id", "nativeIndex" }
  local got = sortedKeys((function() local s = {} for k in pairs(d.workAreas[1]) do s[k] = true end return s end)())
  expectEq(table.concat(got, ","), table.concat(want, ","), "the section's fields")
  expectEq(#d.workAreas[1].cells, #d.workAreas[1].creditMask, "credit eligibility is aligned to the section's own cell list")
  return true
end)

row("R1-UNIFORM-PASS", function(api)
  local W = newWorld()
  local A, B = opposing(W, 100, 200, 10, 101, 200, 90)
  local req = W.req({ policy = { kind = "uniform" }, workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "A")
  expectEq(mustCell(d, "S1", 101, 200).state, "treat", "B")
  local r = settleOf(api, W, h, req, 10)
  expectNear(mustCell(r, "S1", 100, 200).litres, 5, "A share")
  expectNear(mustCell(r, "S1", 101, 200).litres, 5, "B share")
  expectNear(r.soilCredit, 10, "the whole pass is credited")
  expectNear(r.uncredited, 0, "nothing is uncredited")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 10 + 2 * 5), "A")
  expectNear(W.get("nitrogen", 101, 200), Q("nitrogen", 90 + 2 * 5), "B")
  conserve(r)
  return true
end)

-- =============================================================================================
-- GROUP R2: a client may not decide, set a rate, close a valve, name a field or apply
-- =============================================================================================
local function freshReq(W)
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  return W.req({ workAreas = { sec1(W, { A, B }) } })
end

local LOCATIONS = { "request", "cycleKey", "product", "policy", "effect", "section", "sweep", "sweepPos" }
local function inject(req, loc, key, value)
  if value == nil then value = true end
  if loc == "request" then req[key] = value
  elseif loc == "cycleKey" then req.cycleKey[key] = value
  elseif loc == "product" then req.product[key] = value
  elseif loc == "policy" then req.policy[key] = value
  elseif loc == "effect" then req.effects[1][key] = value
  elseif loc == "section" then req.workAreas[1][key] = value
  elseif loc == "sweep" then req.workAreas[1].sweep[key] = value
  else req.workAreas[1].sweep.start[key] = value end
end

row("R2-NOT-SERVER", function(api)
  local W = newWorld()
  local req = freshReq(W)
  local h, d = begin2(api, W, req)
  local snap = bundleKey(W.reg)
  local callsBefore = W.res.calls
  local variants = {
    { "client", { isServer = false, resolver = W.res } }, { "nil ctx", nil },
    { "empty ctx", {} }, { "truthy string", { isServer = "yes", resolver = W.res } },
  }
  for _, v in ipairs(variants) do
    local r1, c1 = need(api, "open")(W.reg, W.req({ seq = 900, workAreas = req.workAreas }), v[2])
    refused(api, r1, c1, "NOT_SERVER", "open as " .. v[1])
    local r2, c2 = need(api, "decide")(W.reg, h, v[2])
    refused(api, r2, c2, "NOT_SERVER", "decide as " .. v[1])
    local r3, c3 = need(api, "settle")(W.reg, h, W.measured(req, 10), v[2])
    refused(api, r3, c3, "NOT_SERVER", "settle as " .. v[1])
  end
  expectEq(bundleKey(W.reg), snap, "a client call changes nothing")
  expectEq(W.res.calls, callsBefore, "a client call does not even read the resolver")
  expectEq(need(api, "view")(W.reg, h).state, "decided", "the cycle is untouched by a client")
  return true
end)

row("R2-CLIENT-DECISION-KEYS", function(api)
  local W = newWorld()
  local keys = { "mask", "rate", "decision", "apply", "applied", "enabled", "active", "litres",
    "allocationShare", "creditMask", "valve", "closed", "share" }
  local ok0 = need(api, "open")(W.reg, freshReq(W), W.ctx)
  expect(ok0 ~= nil, "control: the same request without a client key must open")
  for _, loc in ipairs(LOCATIONS) do
    for _, key in ipairs(keys) do
      local req = freshReq(W)
      inject(req, loc, key)
      local h, code = need(api, "open")(W.reg, req, W.ctx)
      refused(api, h, code, "CLIENT_AUTHORITY", "key " .. key .. " at " .. loc)
    end
  end
  return true
end)

row("R2-CLIENT-FIELD", function(api)
  local W = newWorld()
  local keys = { "fieldId", "farmlandId", "field", "fieldIndex" }
  for _, loc in ipairs(LOCATIONS) do
    for _, key in ipairs(keys) do
      local req = freshReq(W)
      inject(req, loc, key, 5)
      local h, code = need(api, "open")(W.reg, req, W.ctx)
      refused(api, h, code, "CLIENT_FIELD", "key " .. key .. " at " .. loc)
    end
  end
  return true
end)

row("R2-CLOSED-SCHEMA", function(api)
  local W = newWorld()
  for _, loc in ipairs(LOCATIONS) do
    local req = freshReq(W)
    inject(req, loc, "zzzUnknown", 1)
    local h, code = need(api, "open")(W.reg, req, W.ctx)
    refused(api, h, code, "BAD_REQUEST", "unknown key at " .. loc)
  end
  local cases = {
    { "request is a string", function() return "x" end, "BAD_REQUEST" },
    { "request is nil", function() return nil end, "BAD_REQUEST" },
    { "no cycleKey", function(r) r.cycleKey = nil end, "BAD_REQUEST" },
    { "empty vehicleKey", function(r) r.cycleKey.vehicleKey = "" end, "BAD_REQUEST" },
    { "negative cycleSeq", function(r) r.cycleKey.cycleSeq = -1 end, "BAD_REQUEST" },
    { "fractional cycleSeq", function(r) r.cycleKey.cycleSeq = 1.5 end, "BAD_REQUEST" },
    { "string cycleSeq", function(r) r.cycleKey.cycleSeq = "3" end, "BAD_REQUEST" },
    { "NaN cycleSeq", function(r) r.cycleKey.cycleSeq = 0 / 0 end, "BAD_REQUEST" },
    { "a g_time in the cycle key", function(r) r.cycleKey.gTime = 12345 end, "BAD_REQUEST" },
    { "fillTypeIndex 0", function(r) r.product.fillTypeIndex = 0 end, "BAD_REQUEST" },
    { "no sourceId", function(r) r.product.sourceId = nil end, "BAD_REQUEST" },
    { "numeric sourceId", function(r) r.product.sourceId = 5 end, "BAD_REQUEST" },
    { "no policy", function(r) r.policy = nil end, "BAD_REQUEST" },
    { "numeric policy kind", function(r) r.policy.kind = 5 end, "BAD_REQUEST" },
    { "no target", function(r) r.policy.target = nil end, "BAD_REQUEST" },
    { "NaN target", function(r) r.policy.target = 0 / 0 end, "BAD_REQUEST" },
    { "infinite target", function(r) r.policy.target = math.huge end, "BAD_REQUEST" },
    { "uniform with a layer", function(r) r.policy = { kind = "uniform", layer = "nitrogen" } end, "BAD_REQUEST" },
    { "crop 0", function(r) r.policy.crop = 0 end, "BAD_REQUEST" },
    { "no effects", function(r) r.effects = {} end, "BAD_REQUEST" },
    { "NaN perUnit", function(r) r.effects[1].perUnit = 0 / 0 end, "BAD_REQUEST" },
    { "infinite perUnit", function(r) r.effects[1].perUnit = -math.huge end, "BAD_REQUEST" },
    { "duplicate effect layer", function(r) r.effects[2] = { layer = "nitrogen", perUnit = 1 } end, "BAD_REQUEST" },
    { "no workAreas", function(r) r.workAreas = {} end, "BAD_REQUEST" },
    { "empty section id", function(r) r.workAreas[1].id = "" end, "BAD_REQUEST" },
    { "caller actuation string is forbidden", function(r) r.workAreas[1].actuated = "yes" end, "BAD_REQUEST" },
    { "no sweep", function(r) r.workAreas[1].sweep = nil end, "BAD_REQUEST" },
    { "sweep is a string", function(r) r.workAreas[1].sweep = "x" end, "BAD_REQUEST" },
    { "no sweep height", function(r) r.workAreas[1].sweep.height = nil end, "BAD_REQUEST" },
    { "string sweep x", function(r) r.workAreas[1].sweep.start.x = "1" end, "BAD_REQUEST" },
    { "NaN sweep z", function(r) r.workAreas[1].sweep.width.z = 0 / 0 end, "BAD_REQUEST" },
    { "infinite sweep x", function(r) r.workAreas[1].sweep.height.x = math.huge end, "BAD_REQUEST" },
    { "a zero-area sweep", function(r) local s = r.workAreas[1].sweep; s.width = { x = s.start.x, z = s.start.z } end, "BAD_REQUEST" },
    { "caller actuation boolean is forbidden", function(r) r.workAreas[1].actuated = false end, "BAD_REQUEST" },
    { "duplicate WorkArea identity", function(r) r.workAreas[2] = deepCopy(r.workAreas[1]) end, "BAD_REQUEST" },
    { "unknown policy kind", function(r) r.policy.kind = "median" end, "UNKNOWN_POLICY" },
    { "unknown effect layer", function(r) r.effects[1].layer = "salinity" end, "UNKNOWN_LAYER" },
    { "unknown policy layer", function(r) r.policy.layer = "salinity" end, "UNKNOWN_LAYER" },
  }
  for _, c in ipairs(cases) do
    local req = freshReq(W)
    local replaced = c[2](req)
    if c[1] == "request is nil" or c[1] == "request is a string" then req = replaced end
    local h, code = need(api, "open")(W.reg, req, W.ctx)
    refused(api, h, code, c[3], c[1])
  end
  return true
end)

-- A sweep that is a 1 m wide, 70 cell long diagonal: it intersects about 140 cells but its bounding
-- box holds 4900, which is the cost an enumerating loop pays and the limit refuses UP FRONT.
local function diagonal(W, n, thick)
  local x0, z0 = W.centre(10, 10)
  local s = 2 * n
  return W.poly("S1", { x0, z0 }, { x0 + s, z0 + s }, { x0 + thick, z0 - thick })
end

row("R2-LIMITS", function(api)
  local W = newWorld()
  local function manySections(n)
    local secs = {}
    for i = 1, n do secs[i] = W.sec("S" .. i, { { gx = i, gz = 700 } }) end
    return W.req({ workAreas = secs })
  end
  local h16, c16 = need(api, "open")(W.reg, manySections(16), W.ctx)
  expect(h16 ~= nil, "16 workAreas is the limit and must open (" .. tostring(c16) .. ")")
  local h17, c17 = need(api, "open")(W.reg, manySections(17), W.ctx)
  refused(api, h17, c17, "BAD_REQUEST", "17 workAreas")
  local function row1(gz, n) return W.rect("S1", 0, gz, n - 1, gz) end
  local h256, c256 = need(api, "open")(W.reg, W.req({ workAreas = { row1(710, 256) } }), W.ctx)
  expect(h256 ~= nil, "256 cells under one work area is the limit and must open (" .. tostring(c256) .. ")")
  local h257, c257 = need(api, "open")(W.reg, W.req({ workAreas = { row1(720, 257) } }), W.ctx)
  refused(api, h257, c257, "SWEEP_BOUNDS", "257 cells under one work area")
  local secs = {}
  for i = 1, 5 do secs[i] = W.rect("T" .. i, 0, 730 + i, 204, 730 + i) end
  local ht, ct = need(api, "open")(W.reg, W.req({ workAreas = secs }), W.ctx)
  refused(api, ht, ct, "SWEEP_BOUNDS", "1025 cells in total")
  local hd, cd = need(api, "open")(W.reg, W.req({ workAreas = { diagonal(W, 70, 0.5) } }), W.ctx)
  refused(api, hd, cd, "SWEEP_BOUNDS", "a thin diagonal whose bounding box holds 4900 cells: refused before any cell is enumerated")
  return true
end)

row("R2-MEASURED-CLIENT-KEYS", function(api)
  local W = newWorld()
  local req = freshReq(W)
  local h, d = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil, "measure validation follows a real permit")
  local snap = bundleKey(W.reg)
  for _, key in ipairs({ "mask", "rate", "apply", "applied", "credit", "soilCredit", "writes",
    "allocationShare", "creditMask", "valve", "closed" }) do
    local m = W.measured(req, 10)
    m[key] = 5
    local r, code = need(api, "settle")(W.reg, h, m, W.ctx)
    if api == SoilApplicationReceipt then
      refused(api, r, code, "NOT_SERVER", "caller measurement has no production entry")
      local other = newWorld()
      local badRequest = freshReq(other)
      badRequest[key] = 5
      local opened, why = api.open(other.reg, badRequest, other.ctx)
      refused(api, opened, why, "CLIENT_AUTHORITY", "request key " .. key)
    else
      refused(api, r, code, "CLIENT_AUTHORITY", "measured key " .. key)
    end
  end
  local m = W.measured(req, 10)
  m.fieldId = 5
  local r, code = need(api, "settle")(W.reg, h, m, W.ctx)
  if api == SoilApplicationReceipt then
    refused(api, r, code, "NOT_SERVER", "caller field has no production entry")
    local other = newWorld()
    local badRequest = freshReq(other)
    badRequest.fieldId = 5
    local opened, why = api.open(other.reg, badRequest, other.ctx)
    refused(api, opened, why, "CLIENT_FIELD", "request fieldId")
  else
    refused(api, r, code, "CLIENT_FIELD", "measured fieldId")
  end
  expectEq(bundleKey(W.reg), snap, "a refused settle changes nothing")
  expectEq(need(api, "view")(W.reg, h).state, "decided", "a refused settle leaves the cycle decided")
  return true
end)

-- =============================================================================================
-- GROUP R3: the closed refusal table
-- =============================================================================================
row("R3-TABLE", function(api)
  local codes = need(api, "refusalCodes")()
  local expected = deepCopy(SPEC)
  if api == SoilApplicationReceipt then
    -- Production's current-farm access and prework/settlement command codes
    -- extend the historical policy model. They must be player-diagnostic rows.
    expected.FARM_ACCESS = "withhold"
    expected.COMMAND_MISSING = "reject"
    expected.COMMAND_MISMATCH = "hold"
    expected.UNKNOWN_WEED = "withhold"
    expected.HERBICIDE_BUDGET_UNAVAILABLE = "reject"
    expected.HERBICIDE_SETTLEMENT_UNAVAILABLE = "reject"
  end
  expectEq(table.concat(codes, ","), table.concat(sortedKeys(expected), ","), "the refusal code set")
  for _, code in ipairs(codes) do
    local r = need(api, "refusal")(code)
    expect(type(r) == "table", "no refusal for " .. code)
    expectEq(r.code, code, "code of " .. code)
    expectEq(r.level, expected[code], "level of " .. code)
    expectEq(r.behaviour, BEHAVIOUR[expected[code]], "behaviour of " .. code)
    if api == SoilApplicationReceipt and code == "COMMAND_MISMATCH" then
      expectEq(r.preworkLevel, "reject", "a mismatched command refuses before physical work")
    end
  end
  expectEq(need(api, "refusal")("NOPE"), nil, "an unknown code has no row")
  return true
end)

row("R3-DISTINCT-WITHHOLDS", function(api)
  local W = newWorld()
  for gx = 100, 104 do W.put("nitrogen", gx, 400, 5, 20) end
  W.forget("geometry")
  W.res.answer(101, 400, { kind = "ambiguous" })
  W.res.answer(102, 400, { kind = "none" })
  W.res.answer(103, 400, { kind = "nogeometry" })
  W.res.answer(104, 400, { kind = "resyncing" })
  local req = W.req({ workAreas = { W.rect("S1", 100, 400, 104, 400) } })
  local h, d = begin2(api, W, req)
  local r = reasons(d)
  expectEq(r["100:400"], "UNKNOWN_MEMBERSHIP", "an unanswered cell")
  expectEq(r["101:400"], "AMBIGUOUS_MEMBERSHIP", "an ambiguous cell")
  expectEq(r["102:400"], "OFF_FIELD", "an off-field cell")
  expectEq(r["103:400"], "UNKNOWN_GEOMETRY", "a field with no geometry")
  expectEq(r["104:400"], "RESYNCING", "a resyncing cell")
  local seen, n = {}, 0
  for _, c in ipairs(d.cells) do
    expectEq(c.state, "withhold", "cell " .. c.gx)
    expect(c.membership == nil, "a withheld cell carries no membership")
    if not seen[c.reason] then seen[c.reason] = true; n = n + 1 end
  end
  expectEq(n, 5, "five refusals, five distinct codes")
  expectEq(#d.cells, 5, "every withheld cell is still NAMED in the receipt")
  local snap = bundleKey(W.reg)
  expectEq(d.workAreas[1].actuated, false, "unknown ground closes the physical section")
  local res = settleOf(api, W, h, req, 0)
  expectEq(res.state, "settled", "state")
  expectEq(res.writes, 0, "writes")
  expectNear(res.soilCredit, 0, "credit")
  expectNear(res.uncredited, 0, "a closed section has no uncredited landing")
  conserve(res)
  expectEq(bundleKey(W.reg), snap, "a pass over unknown ground writes nothing")
  return true
end)

row("R3-REJECT-LEAVES-NO-STATE", function(api)
  local W = newWorld()
  local req = freshReq(W)
  local bad = deepCopy(req)
  bad.zzz = 1
  local h0, c0 = need(api, "open")(W.reg, bad, W.ctx)
  refused(api, h0, c0, "BAD_REQUEST", "a refused open")
  local h = need(api, "open")(W.reg, req, W.ctx)
  expect(h ~= nil, "a refused open must not burn its cycle key")
  local rr, cc
  if api == SoilApplicationReceipt then
    rr, cc = attemptSettle(api, W, h, req, 5)
  else
    rr, cc = need(api, "settle")(W.reg, h, W.measured(req, 5), W.ctx)
  end
  refused(api, rr, cc, "NOT_DECIDED", "settle before decide")
  local d = need(api, "decide")(W.reg, h, W.ctx)
  expect(d ~= nil, "decide after a refused settle")
  expect(preparePhysical(api, W, h, req, 5) ~= nil, "invalid measure follows a real permit")
  local bm = W.measured(req, 5)
  bm.litres = -1
  local r1, c1 = need(api, "settle")(W.reg, h, bm, W.ctx)
  refused(api, r1, c1,
    api == SoilApplicationReceipt and "NOT_SERVER" or "BAD_MEASURE",
    "caller negative litre count cannot enter production settlement")
  expectEq(need(api, "view")(W.reg, h).state, "decided", "a refused settle leaves the cycle decided")
  local r2 = settleOf(api, W, h, req, 5)
  expectEq(r2.state, "settled", "the retry settles")
  return true
end)

-- =============================================================================================
-- GROUP R4: no silent old-scalar fallback, and no inherited or derived baseline
-- =============================================================================================
row("R4-NO-ZONE-OR-SCALAR-LAYER", function(api)
  local W = newWorld()
  expectEq(table.concat(W.reg.layers, ","), table.concat(CARRIERS, ","), "the registry carries exactly the carriers")
  for _, name in ipairs({ "zoneData", "cd15", "fieldScalars", "nativeWeedMap", "nitrogenX" }) do
    local req = freshReq(W)
    req.effects[1].layer = name
    local h, code = need(api, "open")(W.reg, req, W.ctx)
    refused(api, h, code, "UNKNOWN_LAYER", "effect layer " .. name)
    local req2 = freshReq(W)
    req2.policy.layer = name
    local h2, code2 = need(api, "open")(W.reg, req2, W.ctx)
    refused(api, h2, code2, "UNKNOWN_LAYER", "policy layer " .. name)
  end
  return true
end)

row("R4-UNKNOWN-VALUE-NOT-INHERITED", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 40)
  W.res.field(102, 200, 5)
  local C = { gx = 102, gz = 200 }
  local req = W.req({ workAreas = { sec1(W, { A, B, C }) } })
  local h, d = begin2(api, W, req)
  local c = mustCell(d, "S1", 102, 200)
  expectEq(c.state, "withhold", "the unmeasured cell")
  expectEq(c.reason, "UNKNOWN_VALUE", "its reason")
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "A")
  expectEq(mustCell(d, "S1", 101, 200).state, "treat", "B")
  expectEq(d.workAreas[1].actuated, false, "unknown baseline closes the indivisible section")
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.writes, 0, "closed section writes nothing")
  expectNear(mustCell(r, "S1", 102, 200).litres, 0, "the unmeasured cell receives no product")
  expectNear(r.uncredited, 0, "zero physical spend")
  conserve(r)
  expectEq(W.get("nitrogen", 102, 200), nil, "the unmeasured cell stays UNKNOWN, with no neighbour mean written into it")
  expectEq(W.owner(102, 200), nil, "a withheld cell is not given a membership either")
  return true
end)

row("R4-DERIVED-BASELINE-IS-UNKNOWN", function(api)
  local W = newWorld()
  W.coarse("nitrogen", 100, 200, 5, 30)
  expect(W.get("nitrogen", 100, 200) ~= nil, "control: a naive read answers with a number for a coarse legacy baseline")
  expectEq(FG.isMeasured(W.reg.stores.nitrogen, 100, 200), false, "control: that number is not measured")
  W.put("nitrogen", 101, 200, 5, 20)
  W.put("nitrogen", 102, 200, 5, 20)
  W.coarse("phosphorus", 102, 200, 5, 10)
  local req = W.req({ effects = { { layer = "nitrogen", perUnit = 2 }, { layer = "phosphorus", perUnit = 1 } },
    workAreas = { W.rect("S1", 100, 200, 102, 200) } })
  W.put("phosphorus", 101, 200, 5, 10)
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).reason, "UNKNOWN_VALUE", "a coarse baseline on the policy layer is not a baseline")
  expectEq(mustCell(d, "S1", 102, 200).reason, "UNKNOWN_VALUE", "a coarse baseline on an effect layer is not a baseline")
  expectEq(mustCell(d, "S1", 101, 200).state, "treat", "the control: a measured cell is treated")
  local snap = bundleKey(W.reg)
  expectEq(d.workAreas[1].actuated, false, "mixed derived and measured ground closes the section")
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.writes, 0, "closed section writes nothing")
  expectEq(W.get("nitrogen", 100, 200), 30, "the derived cell keeps its coarse baseline untouched")
  expectEq(bundleKey(W.reg), snap, "the measured cell was not sprayed")
  expectNear(r.uncredited, 0, "no uncredited physical landing")
  conserve(r)
  return true
end)

row("R4-ZERO-IS-MEASURED", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 0)
  W.res.field(101, 200, 5)
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local h, d = begin2(api, W, req)
  local a = mustCell(d, "S1", 100, 200)
  expectEq(a.state, "treat", "a measured zero is a value")
  expectNear(a.policyValue, 0, "its policy value")
  expectEq(mustCell(d, "S1", 101, 200).reason, "UNKNOWN_VALUE", "an unmeasured cell is not a zero")
  expectEq(d.workAreas[1].actuated, false, "unknown neighbour closes the section despite measured zero")
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.writes, 0, "no physical landing means no Soil write")
  expectNear(W.get("nitrogen", 100, 200), 0, "the measured zero remains unchanged")
  return true
end)

row("R4-EVERY-EFFECT-LAYER-MUST-BE-KNOWN", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 20)
  local req = W.req({
    effects = { { layer = "nitrogen", perUnit = 2 }, { layer = "phosphorus", perUnit = 1 } },
    workAreas = { sec1(W, { { gx = 100, gz = 200 } }) },
  })
  local h, d = begin2(api, W, req)
  local c = mustCell(d, "S1", 100, 200)
  expectEq(c.state, "withhold", "a cell known on one effect layer and not the other")
  expectEq(c.reason, "UNKNOWN_VALUE", "its reason")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 5)
  expectEq(r.writes, 0, "writes")
  expectEq(bundleKey(W.reg), snap, "nothing is half applied")
  expectEq(W.get("nitrogen", 100, 200), 20, "the known layer is not written alone")
  return true
end)

row("R4-NO-FALLBACK-KEYS", function(api)
  local W = newWorld()
  for _, key in ipairs({ "fallback", "scalar", "default", "fieldValue", "inherit", "zone" }) do
    for _, loc in ipairs({ "request", "policy", "section", "sweep" }) do
      local req = freshReq(W)
      inject(req, loc, key, 1)
      local h, code = need(api, "open")(W.reg, req, W.ctx)
      refused(api, h, code, "BAD_REQUEST", "fallback key " .. key .. " at " .. loc)
    end
  end
  return true
end)

-- =============================================================================================
-- GROUP R5: the swept cells, real membership provenance, and what holds a cycle
-- =============================================================================================
local function cornerOf(W, gx, gz)
  local cx, cz = W.centre(gx, gz)
  return cx - 1, cz - 1
end

row("R5-SWEEP-ENUMERATES-CELLS", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 20)
  W.put("nitrogen", 101, 200, 5, 80)
  W.put("nitrogen", 102, 200, 5, 20)
  local req = W.req({ workAreas = { W.rect("S1", 100, 200, 102, 200) } })
  local h, d = begin2(api, W, req)
  expectEq(#d.cells, 3, "three distinct cells are intersected by the one work area")
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "the first swept cell")
  expectEq(mustCell(d, "S1", 101, 200).state, "skip", "the cell under the section's own centre")
  expectEq(mustCell(d, "S1", 102, 200).state, "treat", "the last swept cell")
  expectEq(#d.workAreas[1].cells, 3, "the section names every cell it swept")
  expectEq(d.workAreas[1].creditMask[1] and d.workAreas[1].creditMask[2] and d.workAreas[1].creditMask[3], true,
    "all three supported squares receive product from the open section")
  local r = settleOf(api, W, h, req, 12)
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 20 + 2 * 4), "first cell")
  expectNear(W.get("nitrogen", 101, 200), Q("nitrogen", 80 + 2 * 4), "at-target middle cell receives product")
  expectNear(W.get("nitrogen", 102, 200), Q("nitrogen", 20 + 2 * 4), "last cell")
  conserve(r)
  return true
end)

row("R5-SWEEP-OBLIQUE-AREAS-ARE-EXACT", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 10)
  W.put("nitrogen", 101, 200, 5, 90)
  local x0, z0 = cornerOf(W, 100, 200)
  -- a sheared work area: (0,0) (2,0) (3,2) (1,2) in cell units of 2 m. Cell (100,200) holds 3/4 of
  -- it and the next cell 1/4, by hand: integral of (2 - z/2) is 3 and of (z/2) is 1, of 4 in all.
  local sec = W.poly("S1", { x0, z0 }, { x0 + 2, z0 }, { x0 + 1, z0 + 2 })
  local req = W.req({ effects = { { layer = "nitrogen", perUnit = 1 } }, workAreas = { sec } })
  local h, d = begin2(api, W, req)
  expectNear(d.workAreas[1].areaM2, 4, "the work area")
  expectEq(#d.cells, 2, "an oblique work area intersects two cells")
  expectNear(mustCell(d, "S1", 100, 200).area, 3, "area on the first cell")
  expectNear(mustCell(d, "S1", 101, 200).area, 1, "area on the second cell")
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "the cell below the target is credited")
  expectEq(mustCell(d, "S1", 101, 200).state, "skip", "the cell above the target is not, whatever the work area's centre cell holds")
  local r = settleOf(api, W, h, req, 12)
  expectNear(mustCell(r, "S1", 100, 200).litres, 9, "litres follow the overlap area")
  expectNear(mustCell(r, "S1", 101, 200).litres, 3, "litres follow the overlap area")
  expectNear(r.uncredited, 0, "an at-target physical landing is credited")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 10 + 9), "the credited cell")
  expectNear(W.get("nitrogen", 101, 200), Q("nitrogen", 90 + 3), "at-target landing changes its value")
  conserve(r)
  return true
end)

row("R5-SWEEP-STRADDLE-AND-GRAZE", function(api)
  local W = newWorld()
  for gx = 99, 102 do W.put("nitrogen", gx, 200, 5, 10) end
  W.put("nitrogen", 101, 200, 5, 90)
  local x0, z0 = cornerOf(W, 100, 200)
  -- from the middle of cell 100 to the middle of cell 102: half, one whole, half
  local sec = W.poly("S1", { x0 + 1, z0 }, { x0 + 5, z0 }, { x0 + 1, z0 + 2 })
  local req = W.req({ effects = { { layer = "nitrogen", perUnit = 1 } }, workAreas = { sec } })
  local h, d = begin2(api, W, req)
  expectEq(#d.cells, 3, "a work area that straddles three cells names exactly three, and not the cells it only touches")
  expectNear(mustCell(d, "S1", 100, 200).area, 2, "half of the first")
  expectNear(mustCell(d, "S1", 101, 200).area, 4, "all of the middle")
  expectNear(mustCell(d, "S1", 102, 200).area, 2, "half of the last")
  expectEq(cellIn(d, "S1", 99, 200), nil, "the cell the sweep never reaches")
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "the first swept cell is below the target")
  expectEq(mustCell(d, "S1", 101, 200).state, "skip", "the middle cell (the work area's centre) is above it")
  expectEq(mustCell(d, "S1", 102, 200).state, "treat", "the last swept cell is below it")
  local r = settleOf(api, W, h, req, 8)
  expectNear(mustCell(r, "S1", 101, 200).litres, 4, "the whole cell's litres")
  expectNear(r.soilCredit, 8, "credit includes the at-target middle cell")
  expectNear(r.uncredited, 0, "no physical landing is discarded")
  conserve(r)
  return true
end)

row("R5-WORKAREAS-OVERLAP-ONE-CELL-ONE-ENTRY", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 20)
  local req = W.req({ workAreas = { W.sec("S1", { { gx = 100, gz = 200 } }), W.sec("S2", { { gx = 100, gz = 200 } }) } })
  local h, d = begin2(api, W, req)
  expectEq(#d.cells, 1, "two work areas over one cell give one receipt entry for it")
  expectEq(#d.workAreas[1].cells, 1, "S1 still names its cell")
  expectEq(#d.workAreas[2].cells, 1, "S2 still names its cell")
  local r = settleOf(api, W, h, req, 8)
  expectEq(r.writes, 1, "the cell is written once")
  expectNear(mustCell(r, "S1", 100, 200).litres, 8, "all the litres, once")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 20 + 2 * 8), "no double credit")
  conserve(r)
  return true
end)

row("R5-MULTIPOLYGON-GAP", function(api)
  local W = newWorld()
  for gx = 100, 104 do W.put("nitrogen", gx, 300, 5, 20) end
  W.forget("geometry")
  for _, gx in ipairs({ 100, 101, 103, 104 }) do W.res.field(gx, 300, 5) end
  W.res.answer(102, 300, { kind = "none" })
  local req = W.req({ workAreas = { W.rect("S1", 100, 300, 104, 300) } })
  local h, d = begin2(api, W, req)
  local gap = mustCell(d, "S1", 102, 300)
  expectEq(gap.state, "withhold", "the cell in the gap between two polygons")
  expectEq(gap.reason, "OFF_FIELD", "its reason")
  expectEq(mustCell(d, "S1", 101, 300).state, "treat", "the cell before the gap")
  expectEq(mustCell(d, "S1", 103, 300).state, "treat", "the cell after the gap")
  expectEq(mustCell(d, "S1", 101, 300).membership.source, "resolver", "its membership is the resolver's, not stored")
  expectEq(d.workAreas[1].actuated, false, "a polygon gap closes the indivisible section")
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.writes, 0, "closed section writes nothing")
  expectNear(mustCell(r, "S1", 102, 300).litres, 0, "the gap receives no product")
  expectNear(r.soilCredit, 0, "no Soil credit")
  expectNear(r.uncredited, 0, "no uncredited spend")
  conserve(r)
  expectEq(W.get("nitrogen", 102, 300), 20, "the gap keeps its old value")
  expectEq(W.owner(102, 300), nil, "the gap gets no membership")
  expectEq(W.owner(101, 300), nil, "a closed section writes no membership")
  expectNear(W.get("nitrogen", 100, 300), 20, "a needy cell is unchanged when the section closes")
  return true
end)

row("R5-PARCEL-ONLY-IS-NOT-FIELD", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 20)
  W.put("nitrogen", 101, 200, 5, 20)
  W.forget("geometry")
  W.res.answer(100, 200, { kind = "parcel", farmlandId = 5 })
  W.res.field(101, 200, 5)
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local h, d = begin2(api, W, req)
  local p = mustCell(d, "S1", 100, 200)
  expectEq(p.state, "withhold", "a parcel-only answer")
  expectEq(p.reason, "UNKNOWN_MEMBERSHIP", "ownership of the parcel never proves crop membership")
  expectEq(mustCell(d, "S1", 101, 200).state, "treat", "the control cell with a real field answer")
  expectEq(d.workAreas[1].actuated, false, "parcel-only neighbour closes the section")
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.writes, 0, "closed section writes nothing")
  expectEq(W.get("nitrogen", 100, 200), 20, "the parcel-only cell is not written")
  expectEq(W.owner(100, 200), nil, "the parcel-only cell gets no membership")
  expectNear(r.uncredited, 0, "no product lands on the parcel-only square")
  conserve(r)
  return true
end)

row("R5-OFF-MAP", function(api)
  local W = newWorld()
  local D = W.geom.dim
  W.put("nitrogen", 0, 200, 5, 20)
  W.put("nitrogen", 1, 200, 5, 20)
  W.put("nitrogen", D - 2, 200, 5, 20)
  W.put("nitrogen", D - 1, 200, 5, 20)
  local req = W.req({ policy = { kind = "uniform" }, workAreas = { W.rect("S1", -2, 200, 1, 200), W.rect("S2", D - 2, 200, D + 1, 200) } })
  local h, d = begin2(api, W, req)
  expectEq(#d.cells, 8, "eight swept cells: four off the map")
  for _, gx in ipairs({ -2, -1, D, D + 1 }) do
    local c = mustCell(d, "S1", gx, 200)
    expectEq(c.state, "withhold", "the cell at " .. gx .. " is off the map")
    expectEq(c.reason, "OFF_FIELD", "its reason")
    expectEq(c.onMap, false, "and it is marked as off the map")
  end
  expectEq(W.res.calls, 0, "an off-map cell never reaches the resolver")
  expectEq(d.workAreas[1].actuated, false, "left edge section closes")
  expectEq(d.workAreas[2].actuated, false, "right edge section closes")
  local r = settleOf(api, W, h, req, 0)
  expectNear(r.offMapLitres, 0, "closed sections do not spray off map")
  expectNear(r.soilCredit, 0, "closed sections give no Soil effect")
  expectNear(r.uncredited, 0, "nothing is uncredited on the map")
  expectEq(r.writes, 0, "writes")
  conserve(r)
  local W2 = newWorld()
  local req2 = W2.req({ policy = { kind = "uniform" }, workAreas = { W2.rect("S1", -3, 5, -1, 5) } })
  local h2 = begin2(api, W2, req2)
  local snap = bundleKey(W2.reg)
  local r2 = settleOf(api, W2, h2, req2, 0)
  expectNear(r2.offMapLitres, 0, "a pass wholly off the map has no applied litres")
  expectEq(bundleKey(W2.reg), snap, "and writes nothing")
  return true
end)

row("R5-STORED-MEMBERSHIP-TRUSTED", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 20)
  W.res.field(100, 200, 9)
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 } }) } })
  local h, d = begin2(api, W, req)
  local c = mustCell(d, "S1", 100, 200)
  expectEq(c.membership.fieldId, 5, "the stored field")
  expectEq(c.membership.source, "stored", "its source")
  expectEq(W.res.calls, 0, "a stored membership does not ask the resolver")
  local r = settleOf(api, W, h, req, 5)
  expectEq(W.owner(100, 200), 5, "the owner is unchanged")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 20 + 2 * 5), "the cell is written under its stored field")
  return true
end)

row("R5-SALE-HOLDS", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "pre-sale command and permit exist before ownership changes")
  local snap = bundleKey(W.reg)
  expectEq(FG.notePermissionChange(W.reg, 5), true, "fixture: a sale")
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "PERMISSION_CHANGED", 10)
  expectEq(bundleKey(W.reg), snap, "a held cycle writes nothing")
  expectEq(W.get("nitrogen", 100, 200), 20, "the cell is untouched")
  local req2 = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h2 = begin2(api, W, req2)
  local r2 = settleOf(api, W, h2, req2, 10)
  expectEq(r2.state, "settled", "the next cycle binds the new permission revision")
  expectEq(r2.writes, 2, "and writes both physically landed squares")
  return true
end)

row("R5-PLOUGH-HOLDS", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "pre-plough command and permit exist before membership changes")
  W.forget("plough")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "STALE_TOKEN", 10)
  expectEq(bundleKey(W.reg), snap, "a held cycle writes nothing, not even a membership")
  expectEq(W.get("nitrogen", 100, 200), 20, "the value is untouched")
  expectEq(W.owner(100, 200), nil, "the plough dropped it and the held cycle does not put it back")
  W.res.field(100, 200, 5)
  W.res.field(101, 200, 5)
  local req2 = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h2, d2 = begin2(api, W, req2)
  expectEq(mustCell(d2, "S1", 100, 200).membership.source, "resolver", "after a plough the resolver is asked")
  local r2 = settleOf(api, W, h2, req2, 10)
  expectEq(r2.state, "settled", "the cycle decided after the plough settles")
  expectEq(W.owner(100, 200), 5, "and re-establishes the membership it used for the credited cell")
  expectEq(W.owner(101, 200), 5, "the at-target cell also receives product and membership")
  return true
end)

row("R5-RESOLVER-EPOCH-HOLDS", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h, d = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "pre-change command and permit exist before resolver epoch moves")
  W.res.ep = 2
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "STALE_TOKEN", 10)
  expectEq(bundleKey(W.reg), snap, "nothing is written")
  return true
end)

row("R5-PER-CELL-CROP", function(api)
  local W = newWorld()
  for gx = 100, 104 do W.put("nitrogen", gx, 200, 5, 20) end
  W.res.crop(100, 200, 3)
  W.res.crop(101, 200, 5)
  W.res.cropAnswer(103, 200, { kind = "ambiguous" })
  W.res.crop(104, 200, 3)
  local req = W.req({
    policy = { kind = "belowTarget", layer = "nitrogen", target = 50, crop = 3 },
    workAreas = { W.rect("S1", 100, 200, 104, 200) },
  })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "the wanted crop")
  local b = mustCell(d, "S1", 101, 200)
  expectEq(b.state, "skip", "another crop")
  expectEq(b.reason, "crop-mismatch", "its reason")
  local c = mustCell(d, "S1", 102, 200)
  expectEq(c.state, "withhold", "no crop answer, between a wanted and an unwanted neighbour")
  expectEq(c.reason, "UNKNOWN_CROP", "its reason is not inherited from either neighbour")
  expectEq(mustCell(d, "S1", 103, 200).reason, "AMBIGUOUS_CROP", "an ambiguous crop is named")
  expectEq(mustCell(d, "S1", 104, 200).state, "treat", "the wanted crop again")
  expect(W.res.cropCalls >= 5, "the crop is read for each swept cell")
  expectEq(d.workAreas[1].actuated, false, "crop mismatch and unknown crop close the section")
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.writes, 0, "no writes")
  expectNear(W.get("nitrogen", 100, 200), 20, "needy A is not sprayed")
  expectNear(W.get("nitrogen", 104, 200), 20, "needy E is not sprayed")
  for gx = 101, 103 do expectEq(W.get("nitrogen", gx, 200), 20, "untouched cell " .. gx) end
  conserve(r)
  local W2 = newWorld()
  local A, B = pair(W2, 100, 200, 20, 101, 200, 80)
  local req2 = W2.req({ workAreas = { sec1(W2, { A, B }) } })
  begin2(api, W2, req2)
  expectEq(W2.res.cropCalls, 0, "with no crop in the policy the native fruit read is never made")
  return true
end)

row("R5-PRECEDENCE", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil, "permit precedes permission change")
  FG.notePermissionChange(W.reg, 5)
  W.forget("plough")
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "STALE_TOKEN", 10)
  local W2 = newWorld()
  local A2, B2 = pair(W2, 100, 200, 20, 101, 200, 80)
  local req2 = W2.req({ workAreas = { sec1(W2, { A2, B2 }) } })
  local h2 = begin2(api, W2, req2)
  expect(preparePhysical(api, W2, h2, req2, 10) ~= nil, "permit precedes migration hold")
  W2.forget("plough")
  W2.reg.migration.reopened = true
  local r2 = settleOf(api, W2, h2, req2, 10)
  expectHeld(r2, "MIGRATION_HOLD", 10)
  return true
end)

-- =============================================================================================
-- GROUP R6: the actual map farmland domain (server data, never a client's, never dense)
-- =============================================================================================
row("R6-UNVALIDATED-REFUSED", function(api)
  local W = newWorld()
  local req = freshReq(W)
  local noDomain = { isServer = true, vehicle = W.vehicle, capture = W.ctx.capture,
    resolver = { resolve = W.res.resolve, cropAt = W.res.cropAt, epoch = W.res.epoch } }
  local h, code = need(api, "open")(W.reg, req, noDomain)
  refused(api, h, code, "FARMLAND_DOMAIN_UNAVAILABLE", "a resolver that cannot name the map's farmlands")
  local h0, c0 = need(api, "open")(W.reg, req,
    { isServer = true, vehicle = W.vehicle, capture = W.ctx.capture })
  refused(api, h0, c0, "FARMLAND_DOMAIN_UNAVAILABLE", "no resolver at all")
  W.res.domainAnswer = false
  local h1, c1 = need(api, "open")(W.reg, req, W.ctx)
  W.res.domainAnswer = nil
  expect(h1 == nil and (c1 == "FARMLAND_DOMAIN_UNAVAILABLE" or c1 == "FARMLAND_DOMAIN_INVALID"), "a false answer is no domain (" .. tostring(c1) .. ")")
  note(c1)
  local h2 = need(api, "open")(W.reg, req, W.ctx)
  expect(h2 ~= nil, "open with the server's real domain")
  return true
end)

row("R6-PROBES", function(api)
  local W = newWorld()
  local function open(answer)
    W.res.domainAnswer = answer
    local h, code = need(api, "open")(W.reg, freshReq(W), W.ctx)
    W.res.domainAnswer = nil
    return h, code
  end
  local bad = {
    { "an empty answer", {} }, { "no ids", { ids = {} } }, { "a string", "40" },
    { "id zero", { ids = { [0] = true } } }, { "a negative id", { ids = { [-1] = true } } },
    { "a fractional id", { ids = { [3.5] = true } } }, { "a string id", { ids = { ["40"] = true } } },
    { "a non-true value", { ids = { [5] = "x" } } }, { "an id of 2^60", { ids = { [2 ^ 60] = true } } },
    { "an unknown key", { ids = { [5] = true }, zzz = 1 } },
  }
  for _, b in ipairs(bad) do
    local h, code = open(b[2])
    refused(api, h, code, "FARMLAND_DOMAIN_INVALID", b[1])
  end
  local h1, c1 = open({ ids = { [5] = true, [256] = true } })
  refused(api, h1, c1, "FARMLAND_ID_EXCEEDS_CARRIER", "256 on the default 8-bit width")
  local h2 = open({ ids = { [5] = true, [255] = true } })
  expect(h2 ~= nil, "255 fits the default width")
  local N = newWorld({ channels = 3 })
  N.res.domainAnswer = { ids = { [5] = true, [8] = true } }
  local h3, c3 = need(api, "open")(N.reg, freshReq(N), N.ctx)
  refused(api, h3, c3, "FARMLAND_ID_EXCEEDS_CARRIER", "8 on a 3-bit width")
  N.res.domainAnswer = { ids = { [5] = true, [7] = true } }
  expect(need(api, "open")(N.reg, freshReq(N), N.ctx) ~= nil, "7 fits a 3-bit width")
  local h4, c4 = need(api, "open")("registry", freshReq(W), W.ctx)
  refused(api, h4, c4, "BAD_REGISTRY", "a non-registry")
  return true
end)

row("R6-DOMAIN-IS-NOT-DENSE", function(api)
  local W = newWorld()
  local ids = { 40, 1, 20, 41, 200, 0, 1.5, -3 }
  for i = 1, #ids do W.put("nitrogen", 99 + i, 500, 5, 20) end
  W.forget("plough")
  for i = 1, #ids do W.res.field(99 + i, 500, ids[i]) end
  local req = W.req({ workAreas = { W.rect("S1", 100, 500, 99 + #ids, 500) } })
  local h, d = begin2(api, W, req)
  for i = 1, #ids do
    local c = mustCell(d, "S1", 99 + i, 500)
    if i <= 2 then
      expectEq(c.state, "treat", "id " .. tostring(ids[i]) .. " is a real farmland of the map")
    else
      expectEq(c.state, "withhold", "id " .. tostring(ids[i]) .. " is not one")
      expectEq(c.reason, "FARMLAND_ID_RANGE", "its reason (20 lies between the ids 1 and 40, in a hole of the map)")
    end
  end
  expectEq(d.workAreas[1].actuated, false, "out-of-domain neighbour closes the section")
  local r = settleOf(api, W, h, req, 0)
  expectEq(r.writes, 0, "closed section writes nothing")
  expectEq(W.owner(100, 500), nil, "id 40 is not written")
  expectEq(W.owner(101, 500), nil, "id 1 is not written")
  for i = 3, #ids do expectEq(W.owner(99 + i, 500), nil, "no membership for id " .. tostring(ids[i])) end
  conserve(r)
  return true
end)

row("R6-STORED-OUT-OF-RANGE", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 50, 20)
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 } }) } })
  local h, d = begin2(api, W, req)
  local c = mustCell(d, "S1", 100, 200)
  expectEq(c.state, "withhold", "a stored id above the map's highest farmland")
  expectEq(c.reason, "FARMLAND_ID_RANGE", "its reason")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 5)
  expectEq(bundleKey(W.reg), snap, "nothing is written")
  return true
end)

row("R6-DOMAIN-IS-SERVER-ONLY", function(api)
  local W = newWorld()
  local req = freshReq(W)
  local before = W.res.domainCalls
  local r1, c1 = need(api, "open")(W.reg, req, { isServer = false, resolver = W.res })
  refused(api, r1, c1, "NOT_SERVER", "a client open")
  expectEq(W.res.domainCalls, before, "a client call never reads the map's farmlands")
  local withDomain = deepCopy(req)
  withDomain.farmlandIds = { 1, 2, 3 }
  local r2, c2 = need(api, "open")(W.reg, withDomain, W.ctx)
  expect(r2 == nil, "a request that carries its own farmland ids is refused")
  note(c2)
  withDomain.farmlandIds = nil
  withDomain.maxFarmlandId = 255
  local r3, c3 = need(api, "open")(W.reg, withDomain, W.ctx)
  expect(r3 == nil, "a request that carries its own range is refused")
  note(c3)
  return true
end)

row("R6-REVALIDATE-NARROWS", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 20, 20)
  W.res.domainIds[20] = true
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 } }) } })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).state, "treat", "id 20 is a farmland while the map says so")
  W.res.domainIds = { [1] = true, [2] = true, [3] = true }
  local req2 = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 } }) } })
  local h2, d2 = begin2(api, W, req2)
  expectEq(mustCell(d2, "S1", 100, 200).reason, "FARMLAND_ID_RANGE", "id 20 is no longer in the map's domain, and the next cycle sees that")
  return true
end)

-- =============================================================================================
-- GROUP R7: what a receipt is, what it writes, and what it keeps
-- =============================================================================================
local function viewOf(api, W, h) return need(api, "view")(W.reg, h) end

row("R7-RECEIPT-TIES-ALL", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h = begin2(api, W, req)
  local r = settleOf(api, W, h, req, 10)
  expectEq(r.cycleKey.vehicleKey, "veh-1", "vehicle key")
  expectEq(r.cycleKey.cycleSeq, req.cycleKey.cycleSeq, "cycle sequence")
  expectEq(r.product.fillTypeIndex, FILL, "fill type")
  expectEq(r.product.sourceKind, "tank", "source kind")
  expectEq(r.product.sourceId, SOURCE_ID, "source id")
  expectEq(r.policy.kind, "belowTarget", "policy kind")
  expectEq(r.policy.layer, "nitrogen", "policy layer")
  expectEq(r.policy.target, 50, "policy target")
  expectEq(r.effects[1].layer, "nitrogen", "effect layer")
  expectEq(r.effects[1].perUnit, 2, "effect strength")
  expectEq(r.geometry.cellSize, 2, "cell size")
  expectEq(r.geometry.fingerprint, W.geom.fingerprint, "geometry fingerprint")
  expectEq(r.geometry.dim, 1024, "grid dimension")
  local tk = r.token
  expect(type(tk) == "table", "a sample token")
  expectEq(tk.mv, FG.membershipVersion(W.reg.sc), "token membership version")
  expectEq(tk.perm, FG.permissionRevision(W.reg), "token permission revision")
  expectEq(tk.fingerprint, W.geom.fingerprint, "token fingerprint")
  expectEq(tk.epoch, 1, "token resolver epoch")
  expect(type(tk.mg) == "number", "token membership generation")
  expectEq(tk.generations.nitrogen, W.reg.stores.nitrogen.generation, "token store generation of the touched layer")
  local s = r.workAreas[1]
  expectEq(s.id, req.cycleKey.vehicleKey .. ":" .. s.nativeIndex, "server-derived WorkArea id")
  expectEq(s.actuated, true, "the section applied")
  expectNear(s.areaM2, 8, "swept area of the work area")
  expectNear(s.allocationShare, 1, "the section's share of the physical pass")
  expectEq(#s.cells, 2, "the section lists the cells its parallelogram intersects")
  expectEq(s.cells[1].gx, 100, "first swept cell")
  expectEq(s.cells[2].gx, 101, "second swept cell")
  expectEq(#s.creditMask, 2, "credit eligibility is per swept cell")
  expectEq(s.creditMask[1], true, "the treated cell is eligible for credit")
  expectEq(s.creditMask[2], true, "the at-target cell physically receives product")
  local a = mustCell(r, "S1", 100, 200)
  local b = mustCell(r, "S1", 101, 200)
  local cx, cz = W.centre(100, 200)
  expectNear(a.cx, cx, "cell centre x")
  expectNear(a.cz, cz, "cell centre z")
  expectNear(a.area, 4, "swept area on the cell")
  expectNear(a.share, 0.5, "the cell's share of the physical pass")
  expectEq(a.membership.fieldId, 5, "membership field")
  expectEq(a.membership.source, "stored", "membership source")
  expectEq(a.policyValue, 20, "the value the decision used")
  expectEq(a.before.nitrogen, 20, "value before")
  expectNear(a.after.nitrogen, Q("nitrogen", 30), "value after")
  expectNear(a.litres, 5, "litres that landed")
  expectEq(a.credited, true, "credited")
  expectEq(b.state, "skip", "the other cell")
  expectEq(b.reason, "at-target", "and its reason")
  expectNear(b.litres, 5, "litres that landed on the skipped cell")
  expectEq(b.credited, true, "and its physical landing is credited")
  expectNear(b.after.nitrogen, Q("nitrogen", 80 + 2 * 5), "at-target cell has a real after value")
  expectEq(r.debit.litres, 10, "debit litres")
  expectEq(r.debit.by, "native", "debited by")
  expectEq(r.evidence.kind, "tankDelta", "the debit evidence")
  expectEq(r.evidence.litres, 10, "the debit evidence litres")
  expectEq(r.soilDrain, 0, "soil drain")
  expectNear(r.nativeCredit, 10, "native credit")
  expectNear(r.soilCredit, 10, "soil credit includes both landings")
  expectNear(r.uncredited, 0, "no supported landing is uncredited")
  expectNear(r.offMapLitres, 0, "off-map litres")
  expectEq(r.writes, 2, "both landed squares are written")
  expectEq(r.state, "settled", "state")
  conserve(r)
  return true
end)

row("R7-ONLY-EFFECT-LAYERS", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  W.put("phosphorus", 100, 200, 5, 7)
  W.put("pH", 101, 200, 5, 6.5)
  W.put("pestPressure", 100, 200, 5, 0.25)
  local before = FG.serialiseBundle(W.reg).layers
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h = begin2(api, W, req)
  settleOf(api, W, h, req, 10)
  local after = FG.serialiseBundle(W.reg).layers
  for _, l in ipairs(CARRIERS) do
    if l == "nitrogen" then
      expect(after[l] ~= before[l], "the effect layer must have changed")
    else
      expect(after[l] == before[l], "layer " .. l .. " is not an effect and must be byte for byte unchanged")
    end
  end
  return true
end)

row("R7-DECIDE-IS-READ-ONLY", function(api)
  local W = forgottenWorld({ { 100, 200, 20 }, { 101, 200, 80 } }, 5)
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local snap = bundleKey(W.reg)
  local mv, mg = FG.membershipVersion(W.reg.sc), FG.membershipGeneration(W.reg.sc)
  local h, d = begin2(api, W, req)
  expectEq(viewOf(api, W, h).state, "decided", "state")
  expectEq(mustCell(d, "S1", 100, 200).membership.source, "resolver", "membership came from the resolver")
  expectEq(bundleKey(W.reg), snap, "open and decide wrote nothing")
  expectEq(W.owner(100, 200), nil, "decide did not establish a membership")
  expectEq(FG.membershipVersion(W.reg.sc), mv, "decide did not bump the membership version")
  expectEq(FG.membershipGeneration(W.reg.sc), mg, "decide did not bump the membership generation")
  return true
end)

row("R7-ALL-OR-NONE-OWNER-BUDGET", function(api)
  local function world()
    local W = forgottenWorld({ { 100, 200, 20 }, { 101, 200, 30 } }, 5)
    local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
    return W, req
  end
  local W, req = world()
  local h = begin2(api, W, req)
  expectEq(FG.setOwnerBudget(W.reg, 1), true, "fixture: owner budget of one")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "WRITE_REFUSED", 10)
  expectEq(bundleKey(W.reg), snap, "the refused write left no byte changed")
  expectEq(W.owner(100, 200), nil, "the first cell was not half applied")
  expectEq(FG.isOverBudget(W.reg.stores.nitrogen), false, "a staged refusal does not trip the sticky store fault")
  expectEq(FG.budgetFault(W.reg.stores.nitrogen), nil, "and records no fault")
  local W2, req2 = world()
  local h2 = begin2(api, W2, req2)
  expectEq(FG.setOwnerBudget(W2.reg, 2), true, "fixture: owner budget of exactly two")
  local r2 = settleOf(api, W2, h2, req2, 10)
  expectEq(r2.state, "settled", "the same cycle fits a budget of two")
  expectEq(r2.writes, 4, "writes: two memberships and two values in one transaction")
  return true
end)

row("R7-ONLY-LANDED-WRITTEN", function(api)
  local W = forgottenWorld({ { 100, 200, 20 }, { 101, 200, 80 } }, 5)
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local h = begin2(api, W, req)
  settleOf(api, W, h, req, 10)
  expectEq(W.owner(100, 200), 5, "the treated cell gets its membership")
  expectEq(W.owner(101, 200), 5, "an at-target landing gets its membership")
  expectNear(W.get("nitrogen", 101, 200), Q("nitrogen", 80 + 2 * 5), "and receives the real effect")
  return true
end)

row("R7-VIEW-IS-COPY", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local h, d = begin2(api, W, W.req({ workAreas = { sec1(W, { A, B }) } }))
  local keep = deepCopy(viewOf(api, W, h))
  d.workAreas[1].cells[1].gx = 999
  d.workAreas[1].creditMask[1] = false
  d.workAreas[1].allocationShare = 0
  d.cells[1].state = "skip"
  d.token.mv = -5
  d.policy.target = 0
  expect(deepEq(viewOf(api, W, h), keep), "editing a returned view must not change the receipt")
  expect(deepEq(viewOf(api, W, h), viewOf(api, W, h)), "two views are equal")
  local v1, v2 = viewOf(api, W, h), viewOf(api, W, h)
  expect(v1 ~= v2 and v1.workAreas ~= v2.workAreas and v1.cells ~= v2.cells, "every view is a fresh table")
  local req2 = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h2 = need(api, "open")(W.reg, req2, W.ctx)
  expect(h2 ~= nil, "open")
  local canonical = deepCopy(req2)
  -- Mutate only the caller carrier. The fixture originally aliased this point
  -- to the live WorkArea node, which would be a different geometry-change test.
  req2.workAreas[1].sweep = deepCopy(req2.workAreas[1].sweep)
  req2.workAreas[1].sweep.start.x = 999999
  req2.policy.target = 0
  req2.effects[1].perUnit = 99
  local d2 = need(api, "decide")(W.reg, h2, W.ctx)
  expect(d2 ~= nil, "decide")
  local r
  if api == SoilApplicationReceipt then
    r = settleOf(api, W, h2, canonical, 10)
  else
    local m = W.measured(W.req({ seq = req2.cycleKey.cycleSeq, workAreas = req2.workAreas }), 10)
    r = need(api, "settle")(W.reg, h2, m, W.ctx)
  end
  expect(r ~= nil, "settle")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 20 + 2 * 5), "a caller editing the request after open changes nothing")
  return true
end)

row("R7-HANDLE-OPAQUE", function(api)
  local W = newWorld()
  local req = freshReq(W)
  local h = need(api, "open")(W.reg, req, W.ctx)
  expect(h ~= nil, "open")
  expectEq(next(h), nil, "the handle carries no field")
  local okSet = pcall(setmetatable, h, {})
  expectEq(okSet, false, "the handle's metatable is locked")
  local d = need(api, "decide")(W.reg, h, W.ctx)
  local other = newWorld()
  local oh = need(api, "open")(other.reg, freshReq(other), other.ctx)
  local forged = {
    { "empty table", {} }, { "table with state", { state = "decided" } }, { "a string", "h1" },
    { "a number", 1 }, { "nil", nil }, { "the returned view", d }, { "a copy of the view", deepCopy(d) },
    { "another registry's handle", oh },
  }
  for _, f in ipairs(forged) do
    local r1, c1 = need(api, "decide")(W.reg, f[2], W.ctx)
    refused(api, r1, c1, "UNKNOWN_RECEIPT", "decide with " .. f[1])
    local r2, c2 = attemptSettle(api, W, f[2], req, 5)
    refused(api, r2, c2, "UNKNOWN_RECEIPT", "settle with " .. f[1])
    local r3, c3 = need(api, "view")(W.reg, f[2])
    refused(api, r3, c3, "UNKNOWN_RECEIPT", "view with " .. f[1])
  end
  return true
end)

row("R7-ORDER-INDEPENDENT", function(api)
  local function build(reverse)
    local W = newWorld()
    W.put("nitrogen", 100, 200, 5, 20)
    W.put("nitrogen", 101, 200, 5, 35)
    W.put("nitrogen", 40, 40, 6, 10)
    local secs = {
      W.sec("S1", { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }),
      W.sec("S2", { { gx = 40, gz = 40 } }),
    }
    if reverse then secs = { secs[2], secs[1] } end
    local req = W.req({ seq = 7, workAreas = secs })
    local h = begin2(api, W, req)
    local r = settleOf(api, W, h, req, 9)
    return W, r
  end
  local Wa, ra = build(false)
  local Wb, rb = build(true)
  if api == SoilApplicationReceipt then
    expect(ra.evidence.ref ~= rb.evidence.ref,
      "separate physical cycles receive distinct opaque source receipts")
    ra.evidence.ref, rb.evidence.ref = nil, nil
  end
  expect(deepEq(ra, rb), "the settled receipt is the same whatever order the workAreas arrive in")
  expectEq(bundleKey(Wa.reg), bundleKey(Wb.reg), "and so are the saved bytes")
  expectEq(ra.workAreas[1].id, "veh-1:1", "workAreas are in stable native-index order")
  expectEq(ra.cells[1].gx, 40, "cells are in (gx, gz) order")
  return true
end)

row("R7-SETTLE-TWICE", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h = begin2(api, W, req)
  settleOf(api, W, h, req, 10)
  local snap = bundleKey(W.reg)
  local again, code = attemptSettle(api, W, h, req, 10)
  refused(api, again, code, "ALREADY_SETTLED", "a second settle")
  expectEq(bundleKey(W.reg), snap, "nothing is written twice")
  expectEq(viewOf(api, W, h).writes, 2, "both landed squares were each written once")
  expectEq(viewOf(api, W, h).state, "settled", "state")
  local d2, c2 = need(api, "decide")(W.reg, h, W.ctx)
  refused(api, d2, c2, "ALREADY_SETTLED", "decide after settle")
  local W2 = newWorld()
  local A2, B2 = pair(W2, 100, 200, 20, 101, 200, 80)
  local req2 = W2.req({ workAreas = { sec1(W2, { A2, B2 }) } })
  local h2 = begin2(api, W2, req2)
  expect(preparePhysical(api, W2, h2, req2, 10) ~= nil,
    "second-cycle command and permit precede ownership change")
  FG.notePermissionChange(W2.reg, 5)
  local held = settleOf(api, W2, h2, req2, 10)
  expectEq(held.state, "held", "fixture: a held cycle")
  local again2, code2 = attemptSettle(api, W2, h2, req2, 10)
  refused(api, again2, code2, "ALREADY_SETTLED", "a held cycle is not retried, so the debit is recorded once")
  return true
end)

row("R7-NOT-DECIDED-AND-IDEMPOTENT", function(api)
  local W = forgottenWorld({ { 100, 200, 20 }, { 101, 200, 80 } }, 5)
  local req = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local h = need(api, "open")(W.reg, req, W.ctx)
  local r, code = attemptSettle(api, W, h, req, 5)
  refused(api, r, code, "NOT_DECIDED", "settle before decide")
  expectEq(viewOf(api, W, h).state, "open", "state after a refused settle")
  local d1 = need(api, "decide")(W.reg, h, W.ctx)
  local calls = W.res.calls
  local d2 = need(api, "decide")(W.reg, h, W.ctx)
  expect(deepEq(d1, d2), "a second decide returns the same decision")
  expectEq(W.res.calls, calls, "and does not ask the resolver again")
  return true
end)

row("R7-DUPLICATE-CYCLE", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local function mk2(vehicle, seq)
    return W.req({ vehicle = vehicle, seq = seq, workAreas = { sec1(W, { A, B }) } })
  end
  local req1 = mk2("veh-1", 50)
  local h1 = need(api, "open")(W.reg, req1, W.ctx)
  expect(h1 ~= nil, "first open")
  local h2, c2 = need(api, "open")(W.reg,
    api == SoilApplicationReceipt and deepCopy(req1) or mk2("veh-1", 50), W.ctx)
  refused(api, h2, c2, "DUPLICATE_CYCLE", "the same key while open")
  need(api, "decide")(W.reg, h1, W.ctx)
  if api == SoilApplicationReceipt then
    expect(settleOf(api, W, h1, req1, 4) ~= nil, "settle")
  else
    local m = W.measured(mk2("veh-1", 50), 4)
    expect(need(api, "settle")(W.reg, h1, m, W.ctx) ~= nil, "settle")
  end
  local h3, c3 = need(api, "open")(W.reg,
    api == SoilApplicationReceipt and deepCopy(req1) or mk2("veh-1", 50), W.ctx)
  refused(api, h3, c3, "DUPLICATE_CYCLE", "the same key after settle")
  expect(need(api, "open")(W.reg, mk2("veh-2", 50), W.ctx) ~= nil, "another vehicle with the same sequence")
  expect(need(api, "open")(W.reg, mk2("veh-1", 51), W.ctx) ~= nil, "the same vehicle with the next sequence")
  return true
end)

row("R7-ZERO-LITRES", function(api)
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  local h = begin2(api, W, req)
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 0)
  if api == SoilApplicationReceipt then
    -- The server command for a needy area was positive. An empty source is a
    -- short-supply mismatch, not a zero-spend close invented after admission.
    expectHeld(r, "MEASUREMENT_MISMATCH", 0)
  else
    expectEq(r.state, "settled", "state")
  end
  expectEq(r.writes, 0, "writes")
  expectNear(r.debit.litres, 0, "debit")
  expectNear(r.soilCredit, 0, "credit")
  expectEq(bundleKey(W.reg), snap, "a pass with no product writes nothing")
  return true
end)

-- ---------------------------------------------------------------------------------------------
-- The LAYER DOMAIN: every written value is clamped to the layer's [min, max] and quantised by the
-- value map's own rule, and a value the store cannot hold is refused before anything is written.
-- ---------------------------------------------------------------------------------------------
local function oneCell(layer, before, perUnit, policy, litres)
  local W = newWorld()
  W.put(layer, 100, 200, 5, before)
  local req = W.req({ policy = policy or { kind = "uniform" }, effects = { { layer = layer, perUnit = perUnit } },
    workAreas = { W.sec("S1", { { gx = 100, gz = 200 } }) } })
  return W, req
end

row("R7-LAYER-QUANTISES", function(api)
  local W, req = oneCell("nitrogen", 20, 2, { kind = "belowTarget", layer = "nitrogen", target = 50 })
  local h = begin2(api, W, req)
  local r = settleOf(api, W, h, req, 5)
  local v = W.get("nitrogen", 100, 200)
  expectNear(v, Q("nitrogen", 30), "an in-range write is quantised by the value map's rule")
  expect(math.abs(v - 30) > 1e-6, "the quantised value is not the raw sum (" .. tostring(v) .. ")")
  expectNear(mustCell(r, "S1", 100, 200).after.nitrogen, v, "the receipt reports the stored value")
  local W2, req2 = oneCell("pH", 6.0, 0.01)
  local h2 = begin2(api, W2, req2)
  settleOf(api, W2, h2, req2, 10)
  local v2 = W2.get("pH", 100, 200)
  expectNear(v2, Q("pH", 6.1), "pH is quantised on its own 5.0 to 7.5 range")
  expect(math.abs(v2 - 6.1) > 1e-6, "pH is not the raw sum (" .. tostring(v2) .. ")")
  return true
end)

row("R7-LAYER-CLAMPS-AT-BOUNDS", function(api)
  local function run(layer, before, perUnit, policy, want, what)
    local W, req = oneCell(layer, before, perUnit, policy)
    local h = begin2(api, W, req)
    local r = settleOf(api, W, h, req, 10)
    expectEq(r.state, "settled", what .. ": state")
    expectNear(W.get(layer, 100, 200), want, what)
    expectNear(mustCell(r, "S1", 100, 200).after[layer], want, what .. " (receipt)")
    expectNear(r.soilCredit, 10, what .. ": the litres still landed and are credited")
  end
  run("nitrogen", 99, 2, { kind = "belowTarget", layer = "nitrogen", target = 100 }, 100, "above the ceiling clamps to 100")
  run("nitrogen", 60, -50, { kind = "aboveTarget", layer = "nitrogen", target = 50 }, 0, "a negative effect clamps at 0")
  run("pH", 7.4, 0.05, nil, 7.5, "pH above 7.5 clamps to 7.5")
  run("pH", 5.2, -0.05, nil, 5.0, "pH below 5.0 clamps to 5.0")
  run("nitrogen", 100, 1, nil, 100, "exactly at the ceiling stays at the ceiling")
  run("pH", 5.0, -1, nil, 5.0, "exactly at the floor stays at the floor")
  return true
end)

row("R7-LAYER-DOMAIN-PER-CARRIER", function(api)
  for _, l in ipairs(CARRIERS) do
    local d = DOMAIN[l]
    local mid = d.min + (d.max - d.min) * 0.4
    local step = (d.max - d.min) * 0.013
    local W, req = oneCell(l, mid, step, nil)
    local h = begin2(api, W, req)
    settleOf(api, W, h, req, 10)
    expectNear(W.get(l, 100, 200), Q(l, mid + step * 10), l .. ": the written value follows the layer's own domain")
    local W2, req2 = oneCell(l, d.max, step * 1000, nil)
    local h2 = begin2(api, W2, req2)
    settleOf(api, W2, h2, req2, 10)
    expectNear(W2.get(l, 100, 200), d.max, l .. ": the layer's own ceiling")
    local W3, req3 = oneCell(l, d.min, -step * 1000, nil)
    local h3 = begin2(api, W3, req3)
    settleOf(api, W3, h3, req3, 10)
    expectNear(W3.get(l, 100, 200), d.min, l .. ": the layer's own floor")
  end
  return true
end)

row("R7-LAYER-OVERFLOW-AND-NONFINITE", function(api)
  local W, req = oneCell("nitrogen", 20, 1e308, { kind = "belowTarget", layer = "nitrogen", target = 50 })
  local h = begin2(api, W, req)
  local r = settleOf(api, W, h, req, 10)
  expectEq(r.state, "settled", "an overflowing sum is clamped, not refused")
  expectNear(W.get("nitrogen", 100, 200), 100, "an overflowing sum lands on the ceiling")
  local W2, req2 = oneCell("nitrogen", 20, -1e308, { kind = "belowTarget", layer = "nitrogen", target = 50 })
  local h2 = begin2(api, W2, req2)
  settleOf(api, W2, h2, req2, 10)
  expectNear(W2.get("nitrogen", 100, 200), 0, "a negative overflow lands on the floor")

  local nan, inf = 0 / 0, 1 / 0
  local W3 = newWorld()
  for _, c in ipairs({ { "NaN", nan }, { "+inf", inf }, { "-inf", -inf } }) do
    local rq = freshReq(W3)
    rq.effects[1].perUnit = c[2]
    local x, code = need(api, "open")(W3.reg, rq, W3.ctx)
    refused(api, x, code, "BAD_REQUEST", c[1] .. " as an effect strength")
  end
  local rq = freshReq(W3)
  rq.policy.target = nan
  local x, code = need(api, "open")(W3.reg, rq, W3.ctx)
  refused(api, x, code, "BAD_REQUEST", "NaN as the policy target")

  local W4, req4 = oneCell("nitrogen", 20, 2, { kind = "belowTarget", layer = "nitrogen", target = 50 })
  local h4 = begin2(api, W4, req4)
  expect(preparePhysical(api, W4, h4, req4, 5) ~= nil, "nonfinite measure follows a permit")
  local snap = bundleKey(W4.reg)
  for _, c in ipairs({ { "NaN", nan }, { "+inf", inf }, { "negative", -1 } }) do
    local m = W4.measured(req4, 5)
    m.litres = c[2]
    local y, c2 = need(api, "settle")(W4.reg, h4, m, W4.ctx)
    if api == SoilApplicationReceipt then
      refused(api, y, c2, "NOT_SERVER", c[1] .. " caller litres cannot enter paired settle")
      local priorHook = HookManager
      local receipt = {}
      HookManager = { consumeSprayerSpotNativeEndEvidence = function(sealed, capture, vehicle)
        if sealed ~= receipt or capture ~= W4.ctx.capture
            or vehicle ~= W4.vehicle then return nil end
        return { source = W4.vehicle, index = 1,
          fillType = req4.product.fillTypeIndex,
          before = 1000000000, after = 1000000000 - c[2],
          delta = c[2], commanded = 5, clampResidual = 0,
          nativeActive = true }
      end }
      local finalizer = SoilSpotCycleCapture.makeEndFinalizer(W4.ctx.capture)
      expectEq(finalizer({}, W4.vehicle, receipt), false,
        c[1] .. " private nonfinite/negative meter cannot mint an end token")
      HookManager = priorHook
    else
      refused(api, y, c2, "BAD_MEASURE", c[1] .. " litres")
    end
  end
  local m5 = W4.measured(req4, 5)
  m5.evidence.litres = nan
  local y5, c5 = need(api, "settle")(W4.reg, h4, m5, W4.ctx)
  refused(api, y5, c5,
    api == SoilApplicationReceipt and "NOT_SERVER" or "BAD_MEASURE",
    "NaN caller evidence cannot enter paired settle")
  if api == SoilApplicationReceipt then
    local absent, why = api.settle(W4.reg, h4, W4.ctx)
    refused(api, absent, why, "PHYSICAL_RECEIPT_REQUIRED",
      "all invalid private meters left no physical end token")
  end
  expectEq(bundleKey(W4.reg), snap, "no refused measure wrote anything")
  expectEq(viewOf(api, W4, h4).state, "decided", "and the cycle is still decided")
  return true
end)

-- =============================================================================================
-- GROUP R8: the separately identified controls (#1154 debit, #1174 one cycle key, #1175 native map)
-- and the debit EVIDENCE rule (wap.isActive is necessary and is not enough)
-- =============================================================================================
local function pairWorld()
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local req = W.req({ workAreas = { sec1(W, { A, B }) } })
  return W, req
end

row("R8-1154-NATIVE-DEBIT-ONCE", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  local snap = bundleKey(W.reg)
  local r
  if api == SoilApplicationReceipt then
    expect(preparePhysical(api, W, h, req, 10) ~= nil,
      "native-versus-Soil debit is tested after a permit")
    local contradictory = W.measured(req, 10,
      { debitedBy = "soil", nativeActive = true, nativeLitres = 10 })
    contradictory.sourceKind = req.product.sourceKind
    local denied, code = api.settle(W.reg, h, contradictory, W.ctx)
    refused(api, denied, code, "NOT_SERVER",
      "caller cannot select a second Soil debit against a native command")
    expectEq(bundleKey(W.reg), snap, "contradictory caller claim writes nothing")
    r = settleOf(api, W, h, req, 10)
  else
    local r1, c1 = need(api, "settle")(W.reg, h, W.measured(req, 10, { debitedBy = "soil", nativeActive = true, nativeLitres = 10 }), W.ctx)
    refused(api, r1, c1, "DOUBLE_DEBIT", "a soil debit while the native applicator is active")
    local r2, c2 = need(api, "settle")(W.reg, h, W.measured(req, 10, { debitedBy = "soil", nativeActive = false, nativeLitres = 3 }), W.ctx)
    refused(api, r2, c2, "DOUBLE_DEBIT", "a soil debit after the native applicator already took 3 litres")
    expectEq(bundleKey(W.reg), snap, "a refused debit claim writes nothing")
    expectEq(viewOf(api, W, h).state, "decided", "and leaves the cycle decided")
    r = settleOf(api, W, h, req, 10)
  end
  expectEq(r.debit.by, "native", "the native applicator is the debit")
  expectEq(r.debit.litres, 10, "debit litres")
  expectEq(r.soilDrain, 0, "the soil side drains nothing a second time")
  expectNear(r.nativeCredit, 10, "native credit")
  return true
end)

row("R8-1154-SOIL-DEBIT-ONCE", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  local r = settleOf(api, W, h, req, 10, { debitedBy = "soil" })
  expectEq(r.state, "settled", "state")
  if api == SoilApplicationReceipt then
    -- This harness pairs a native predecessor and tank meter. A caller's
    -- debitedBy text must not turn that physical native loss into a Soil
    -- drain. The actual positive signed Soil drain, terminal journal and
    -- replay refusal run in the composed R8 fallbackController fixture.
    expectEq(r.debit.by, "native", "private native meter owns this debit")
    expectEq(r.soilDrain, 0, "caller cannot request a second Soil drain")
    expectNear(r.nativeCredit, 10, "private native credit")
    local again, code = api.settle(W.reg, h, W.ctx)
    refused(api, again, code, "ALREADY_SETTLED", "a second debit")
    return true
  end
  expectEq(r.debit.by, "soil", "the soil side is the debit")
  expectEq(r.evidence.kind, "soilFallback", "evidence: the successful soil fallback debit")
  expectNear(r.soilDrain, 10, "the soil side drains the tank once")
  expectNear(r.nativeCredit, 0, "no native credit when the native applicator did not run")
  local again, code = need(api, "settle")(W.reg, h, W.measured(req, 10, { debitedBy = "soil" }), W.ctx)
  refused(api, again, code, "ALREADY_SETTLED", "a second soil debit")
  local W2, req2 = pairWorld()
  local h2 = begin2(api, W2, req2)
  local r2, c2 = need(api, "settle")(W2.reg, h2, W2.measured(req2, 10, { nativeActive = false }), W2.ctx)
  refused(api, r2, c2, "NATIVE_INACTIVE", "a native debit claim with the native applicator inactive")
  return true
end)

local function timeKeysIn(v, path, out)
  if type(v) ~= "table" then return out end
  for k, x in pairs(v) do
    if type(k) == "string" and string.find(string.lower(k), "time", 1, true) then out[#out + 1] = path .. "." .. k end
    timeKeysIn(x, path .. "." .. tostring(k), out)
  end
  return out
end

row("R8-1174-ONE-CYCLE-KEY", function(api)
  local W = newWorld()
  local function req(mut)
    local r = freshReq(W)
    if mut then mut(r) end
    return r
  end
  local h0, c0 = need(api, "open")(W.reg, req(function(r) r.cycleKey.gTime = 5 end), W.ctx)
  refused(api, h0, c0, "BAD_REQUEST", "a game time inside the cycle key")
  local h1, c1 = need(api, "open")(W.reg, req(function(r) r.cycleKey.time = 5 end), W.ctx)
  refused(api, h1, c1, "BAD_REQUEST", "any time field inside the cycle key")
  local h2, c2 = need(api, "open")(W.reg, req(function(r) r.cycleKey.cycleSeq = nil end), W.ctx)
  refused(api, h2, c2, "BAD_REQUEST", "no counter")
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local r0 = W.req({ seq = 77, workAreas = { sec1(W, { A, B }) } })
  local h, hcode = need(api, "open")(W.reg, r0, W.ctx)
  expect(h ~= nil, "open with a counter only (" .. tostring(hcode) .. ")")
  need(api, "decide")(W.reg, h, W.ctx)
  expect(preparePhysical(api, W, h, r0, 5) ~= nil, "explicit counter is permitted")
  local function measured(mut)
    local m = W.measured(r0, 5)
    if api == SoilApplicationReceipt then m.sourceKind = r0.product.sourceKind end
    if mut then mut(m) end
    return m
  end
  local snap = bundleKey(W.reg)
  local cases = {
    { "gTime in the measured key", function(m) m.cycleKey.gTime = 5 end, "BAD_MEASURE" },
    { "no measured key", function(m) m.cycleKey = nil end, "BAD_MEASURE" },
    { "a measured key keyed by time alone", function(m) m.cycleKey = { gTime = 5 } end, "BAD_MEASURE" },
    { "the wrong counter", function(m) m.cycleKey.cycleSeq = 78 end, "CYCLE_MISMATCH" },
    { "the wrong vehicle", function(m) m.cycleKey.vehicleKey = "veh-9" end, "CYCLE_MISMATCH" },
    { "the wrong product", function(m) m.fillTypeIndex = FILL + 1 end, "PRODUCT_MISMATCH" },
    { "the wrong source", function(m) m.sourceId = "tank-B" end, "PRODUCT_MISMATCH" },
  }
  for _, c in ipairs(cases) do
    local r, code = need(api, "settle")(W.reg, h, measured(c[2]), W.ctx)
    refused(api, r, code,
      api == SoilApplicationReceipt and "NOT_SERVER" or c[3], c[1])
  end
  expectEq(bundleKey(W.reg), snap, "no refused measure wrote anything")
  local res = settleOf(api, W, h, r0, 5)
  expect(res ~= nil, "the matching measure settles")
  local leaks = timeKeysIn(res, "view", {})
  expectEq(#leaks, 0, "no time key anywhere in the receipt (" .. table.concat(leaks, ",") .. ")")
  local h3, c3 = need(api, "open")(W.reg, r0, W.ctx)
  refused(api, h3, c3, "DUPLICATE_CYCLE", "the same counter after settle")
  return true
end)

-- The #1174 hook-order hazard in this module's terms: a receipt held from a PRIOR cycle of the
-- same vehicle must never take a LATER cycle's measure, and a later cycle's measure must never
-- be written into it. Two cycles that start in the same game tick are told apart by the counter
-- alone, because the request has no time field to carry.
row("R8-1174-WRONG-CYCLE-RECEIPT", function(api)
  if api == SoilApplicationReceipt then
    local W = newWorld()
    W.ctx.gTime = 5000
    local A, B = pair(W, 100, 200, 20, 101, 200, 80)
    local function request(seq)
      return W.req({ vehicle = "veh-1", seq = seq,
        workAreas = { sec1(W, { A, B }) } })
    end
    local r50 = request(50)
    local h50 = begin2(api, W, r50)
    local token50 = settleOf(api, W, h50, r50, 6,
      { deferSettle = true })
    expect(token50 ~= nil, "cycle 50 has its own paired physical token")
    local ctx50 = { isServer = true, vehicle = W.vehicle,
      resolver = W.res, admissions = W.ctx.admissions,
      commands = W.ctx.commands, capture = W.ctx.capture,
      endedToken = token50 }
    local r51 = request(51)
    local h51 = begin2(api, W, r51)
    local token51 = settleOf(api, W, h51, r51, 10,
      { deferSettle = true })
    expect(token51 ~= nil, "cycle 51 has a distinct paired physical token")
    local ctx51 = { isServer = true, vehicle = W.vehicle,
      resolver = W.res, admissions = W.ctx.admissions,
      commands = W.ctx.commands, capture = W.ctx.capture,
      endedToken = token51 }
    local snap = bundleKey(W.reg)
    local wrong50, code50 = api.settle(W.reg, h50, ctx51)
    refused(api, wrong50, code50, "PHYSICAL_RECEIPT_REQUIRED",
      "cycle 51's private capture cannot settle cycle 50")
    local wrong51, code51 = api.settle(W.reg, h51, ctx50)
    refused(api, wrong51, code51, "PHYSICAL_RECEIPT_REQUIRED",
      "cycle 50's private capture cannot settle cycle 51")
    expectEq(bundleKey(W.reg), snap,
      "cross-cycle tokens write no Soil values")
    W.ctx.gTime = 5003
    local settled51, why51 = api.settle(W.reg, h51, ctx51)
    expect(settled51 ~= nil and settled51.state == "settled",
      "cycle 51 settles from its own token after game time moves: "
        .. tostring(why51))
    local late50 = api.settle(W.reg, h50, ctx50)
    expectHeld(late50, "PRODUCT_MISMATCH", 6)
    local replay, replayCode = api.settle(W.reg, h50, ctx50)
    refused(api, replay, replayCode, "ALREADY_SETTLED",
      "the prior cycle's observed debit cannot replay")
    return true
  end
  local W = newWorld()
  W.ctx.gTime = 5000
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  local function mk2(seq) return W.req({ vehicle = "veh-1", seq = seq, workAreas = { sec1(W, { A, B }) } }) end
  local r50 = mk2(50)
  local h50 = begin2(api, W, r50)
  local ctx50
  local measured50 = W.measured(r50, 6)
  if api == SoilApplicationReceipt then
    expect(preparePhysical(api, W, h50, r50, 6) ~= nil, "cycle 50 permit")
    local capture50 = W.ctx.capture
    W.vehicle.level = 1000000000
    local meter50 = api.beginTankMeter(W.reg, h50, W.ctx)
    expect(meter50 ~= nil, "cycle 50 private meter")
    W.vehicle.level = W.vehicle.level - 6
    measured50.evidence = api.finishTankMeter(W.reg, h50, meter50, W.ctx)
    measured50.sourceKind = r50.product.sourceKind
    local wrapped50 = SoilSpotCycleCapture.wrapProcessor(capture50,
      function(vehicle_)
        vehicle_.spec_sprayer.workAreaParameters.isActive = true
        return 1, 1
      end, function() return true end)
    wrapped50(W.vehicle, W.vehicle.spec_workArea.workAreas[r50.workAreas[1].nativeIndex], 16)
    ctx50 = { isServer = true, vehicle = W.vehicle, resolver = W.res,
      admissions = W.ctx.admissions, commands = W.ctx.commands,
      capture = capture50, endedToken = capture50:finishForReceipt(W.vehicle) }
    expect(ctx50.endedToken ~= nil, "cycle 50 has its own ended token")
  end
  local r51 = mk2(51)
  local h51 = begin2(api, W, r51)
  local snap = bundleKey(W.reg)
  local wrong51 = W.measured(r51, 10)
  local wrong50 = W.measured(r50, 10)
  if api == SoilApplicationReceipt then
    wrong51.sourceKind, wrong50.sourceKind = r51.product.sourceKind, r50.product.sourceKind
  end
  local x1, c1 = need(api, "settle")(W.reg, h50, wrong51, ctx50 or W.ctx)
  if api == SoilApplicationReceipt then
    expectHeld(x1, "MEASUREMENT_MISMATCH", 6)
  else
    refused(api, x1, c1, "CYCLE_MISMATCH", "cycle 51's measure into the held cycle-50 receipt")
  end
  if api == SoilApplicationReceipt then
    expect(preparePhysical(api, W, h51, r51, 10) ~= nil, "cycle 51 permit")
  end
  local x2, c2 = need(api, "settle")(W.reg, h51, wrong50, W.ctx)
  refused(api, x2, c2, "CYCLE_MISMATCH", "cycle 50's measure into the cycle-51 receipt")
  expectEq(bundleKey(W.reg), snap, "a wrong-cycle measure writes nothing")
  expectEq(viewOf(api, W, h50).state,
    api == SoilApplicationReceipt and "held" or "decided",
    "an already measured prior cycle retains its physical residual")
  expectEq(viewOf(api, W, h51).state, "decided", "nor was the later one")
  W.ctx.gTime = 5003
  local s51 = settleOf(api, W, h51, r51, 10)
  expectEq(s51.state, "settled", "the later cycle settles on its own measure, although g_time moved inside the cycle")
  local after = deepCopy(viewOf(api, W, h51))
  local x3, c3 = need(api, "settle")(W.reg, h50, wrong51, ctx50 or W.ctx)
  refused(api, x3, c3,
    api == SoilApplicationReceipt and "ALREADY_SETTLED" or "CYCLE_MISMATCH",
    "cycle 51's measure again, into the cycle-50 receipt")
  expect(deepEq(viewOf(api, W, h51), after), "the settled cycle-51 receipt is unchanged by any of it")
  if api == SoilApplicationReceipt then
    local late, code = need(api, "settle")(W.reg, h50, measured50, ctx50)
    refused(api, late, code, "ALREADY_SETTLED",
      "a measured cycle held for the wrong report cannot replay its physical debit")
    expectEq(viewOf(api, W, h50).cycleKey.cycleSeq, 50,
      "the held receipt still belongs to cycle 50")
  else
    local late = settleOf(api, W, h50, r50, 6)
    expectHeld(late, "CELL_CHANGED", 6)
    expectEq(late.cycleKey.cycleSeq, 50, "the late receipt is still cycle 50's")
  end
  local r52 = mk2(52)
  expect(need(api, "open")(W.reg, r52, W.ctx) ~= nil, "a cycle in the same game tick")
  local r53 = mk2(53)
  expect(need(api, "open")(W.reg, r53, W.ctx) ~= nil, "and another: the counter alone tells them apart")
  return true
end)

row("R8-1175-NATIVE-CREDIT-PASSTHROUGH", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  local r = settleOf(api, W, h, req, 7, { nativeLitres = 10 })
  expectNear(r.nativeCredit, api == SoilApplicationReceipt and 7 or 10,
    "production native credit comes from the private meter, never a caller's claimed 10 L")
  expectNear(r.soilCredit, 7, "the soil credit includes both physically landed squares")
  local W2 = newWorld()
  local A, B = pair(W2, 100, 200, 60, 101, 200, 80)
  local req2 = W2.req({ workAreas = { sec1(W2, { A, B }) } })
  local h2 = begin2(api, W2, req2)
  local r2 = settleOf(api, W2, h2, req2, 0)
  expectEq(r2.writes, 0, "an all-skip pass")
  expectNear(r2.nativeCredit, 0, "closed all-no-need section has no native credit")
  expectNear(r2.soilCredit, 0, "soil credit")
  local W3, req3 = pairWorld()
  local h3 = begin2(api, W3, req3)
  local snap = bundleKey(W3.reg)
  if api == SoilApplicationReceipt then
    expect(preparePhysical(api, W3, h3, req3, 10) ~= nil, "over-credit attempt follows permit")
    local over = W3.measured(req3, 12, { nativeLitres = 10 })
    over.sourceKind = req3.product.sourceKind
    local denied, why = need(api, "settle")(W3.reg, h3, over, W3.ctx)
    refused(api, denied, why, "NOT_SERVER",
      "caller cannot claim extra Soil credit against a private physical debit")
    local r3 = settleOf(api, W3, h3, req3, 12)
    expectHeld(r3, "MEASUREMENT_MISMATCH", 12)
  else
    local r3, c3 = need(api, "settle")(W3.reg, h3, W3.measured(req3, 12, { nativeLitres = 10 }), W3.ctx)
    refused(api, r3, c3, "OVER_CREDIT", "a soil credit above the native debit")
  end
  expectEq(bundleKey(W3.reg), snap, "an over-credit claim writes nothing")
  return true
end)

row("R8-1175-NATIVE-MAP-IS-NOT-A-LAYER", function(api)
  local W = newWorld()
  expectEq(W.reg.stores.nativeWeedMap, nil, "a native map has no fine store")
  expectEq(W.reg.stores.cd15, nil, "a per-cell record is not a layer store")
  local req = freshReq(W)
  req.effects[1].layer = "nativeWeedMap"
  local h, code = need(api, "open")(W.reg, req, W.ctx)
  refused(api, h, code, "UNKNOWN_LAYER", "the native weed map as an effect layer")
  local req2 = freshReq(W)
  req2.policy.layer = "nativeWeedMap"
  local h2, code2 = need(api, "open")(W.reg, req2, W.ctx)
  refused(api, h2, code2, "UNKNOWN_LAYER", "the native weed map as the policy layer")
  return true
end)

-- wap.isActive (nativeActive) is necessary and is NOT enough: a debit needs a measured tank
-- delta, a verified external receipt, or a successful Soil fallback debit.
row("R8-Q13-ACTIVE-IS-NOT-DEBIT-EVIDENCE", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "no-evidence cases follow a server command and permit")
  local function report(litres, opts)
    local m = W.measured(req, litres, opts)
    if api == SoilApplicationReceipt then m.sourceKind = req.product.sourceKind end
    return m
  end
  local snap = bundleKey(W.reg)
  local x1, c1 = need(api, "settle")(W.reg, h, report(10, { noEvidence = true }), W.ctx)
  refused(api, x1, c1,
    api == SoilApplicationReceipt and "NOT_SERVER" or "NO_DEBIT_EVIDENCE",
    "nativeActive alone, with litres and no evidence")
  local m2 = report(10)
  m2.evidence.litres = 4
  local x2, c2 = need(api, "settle")(W.reg, h, m2, W.ctx)
  refused(api, x2, c2,
    api == SoilApplicationReceipt and "NOT_SERVER" or "NO_DEBIT_EVIDENCE",
    "a tank delta of 4 litres cannot back a debit of 10")
  local m3 = report(10)
  m3.evidence = { kind = "externalReceipt", litres = 10 }
  local x3, c3 = need(api, "settle")(W.reg, h, m3, W.ctx)
  refused(api, x3, c3,
    api == SoilApplicationReceipt and "NOT_SERVER" or "NO_DEBIT_EVIDENCE",
    "an external receipt with no verifiable reference")
  local m4 = report(10)
  m4.evidence = { kind = "soilFallback", litres = 10 }
  local x4, c4 = need(api, "settle")(W.reg, h, m4, W.ctx)
  refused(api, x4, c4,
    api == SoilApplicationReceipt and "NOT_SERVER" or "NO_DEBIT_EVIDENCE",
    "a soil-fallback record on a native debit")
  local m5 = report(10, { debitedBy = "soil" })
  m5.evidence = { kind = "tankDelta", litres = 10 }
  local x5, c5 = need(api, "settle")(W.reg, h, m5, W.ctx)
  refused(api, x5, c5,
    api == SoilApplicationReceipt and "NOT_SERVER" or "NO_DEBIT_EVIDENCE",
    "a tank delta on a soil debit: only the successful soil fallback backs it")
  local m6 = report(10, { debitedBy = "soil" })
  m6.evidence = nil
  local x6, c6 = need(api, "settle")(W.reg, h, m6, W.ctx)
  refused(api, x6, c6,
    api == SoilApplicationReceipt and "NOT_SERVER" or "NO_DEBIT_EVIDENCE",
    "a soil debit with no record of the fallback")
  local m7 = report(10)
  m7.evidence = { kind = "wishful", litres = 10 }
  local x7, c7 = need(api, "settle")(W.reg, h, m7, W.ctx)
  refused(api, x7, c7,
    api == SoilApplicationReceipt and "NOT_SERVER" or "BAD_MEASURE",
    "an unknown evidence kind")
  local m8 = report(10)
  m8.evidence.extra = true
  local x8, c8 = need(api, "settle")(W.reg, h, m8, W.ctx)
  refused(api, x8, c8,
    api == SoilApplicationReceipt and "NOT_SERVER" or "BAD_MEASURE",
    "an unknown key in the evidence")
  expectEq(bundleKey(W.reg), snap, "no refused debit claim wrote anything")
  expectEq(viewOf(api, W, h).state, "decided", "and the cycle is still decided")
  local m9 = report(10)
  m9.evidence = { kind = "externalReceipt", litres = 10, ref = "ext-1" }
  if api == SoilApplicationReceipt then
    local Wdry, reqDry = pairWorld()
    local hDry = begin2(api, Wdry, reqDry)
    local inactiveDebit = settleOf(api, Wdry, hDry, reqDry, 0)
    expectHeld(inactiveDebit, "MEASUREMENT_MISMATCH", 0)
    expectEq(inactiveDebit.writes, 0,
      "a positive command without measured physical debit cannot credit Soil")
    local bogus, why = api.settle(W.reg, h, m9, W.ctx)
    refused(api, bogus, why, "NOT_SERVER",
      "caller-named external reference cannot replace the private tank meter")
    local valid = settleOf(api, W, h, req, 10)
    expectEq(valid.state, "settled", "the real private tank path remains usable")
  else
    local ok9 = need(api, "settle")(W.reg, h, m9, W.ctx)
    expect(ok9 ~= nil and ok9.state == "settled", "a verified external receipt backs the debit")
    expectEq(ok9.evidence.ref, "ext-1", "and its reference is kept")
  end
  local W2, req2 = pairWorld()
  if api == SoilApplicationReceipt then
    W2.put("nitrogen", 100, 200, 5, 60)
  end
  local h2 = begin2(api, W2, req2)
  local z = settleOf(api, W2, h2, req2, 0, { noEvidence = true })
  expectEq(z.state, "settled", "no litres need no evidence")
  expectEq(z.writes, 0, "and write nothing")
  return true
end)

-- =============================================================================================
-- GROUP R9: the migration hold, the replaced store, the barrier, and D and E strictness
-- =============================================================================================
row("R9-MIGRATION-HOLD", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "physical command and permit precede migration hold")
  W.reg.migration.reopened = true
  expectEq(FG.holdState(W.reg).migration, true, "fixture: a migration hold")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "MIGRATION_HOLD", 10)
  expectEq(r.holds.migration, true, "the receipt shows the migration hold")
  expectEq(FG.holdState(W.reg).held, true, "the hold stays visible: the receipt never clears it")
  expectEq(FG.holdState(W.reg).migration, true, "and it is still the migration hold")
  expectEq(W.reg.migration.reopened, true, "and the bar's own flag was not cleared")
  expectEq(viewOf(api, W, h).held, "MIGRATION_HOLD", "the receipt names it")
  expectEq(bundleKey(W.reg), snap, "nothing was written")
  expectEq(W.get("nitrogen", 100, 200), 20, "the value is untouched")
  local W2, req2 = pairWorld()
  local h2 = begin2(api, W2, req2)
  expect(preparePhysical(api, W2, h2, req2, 10) ~= nil,
    "second physical command precedes migration bit")
  W2.reg.sc.hold = (W2.reg.sc.hold or 0) + 1
  expectEq(FG.holdState(W2.reg).migration, true, "fixture: the migration bit alone")
  local r2 = settleOf(api, W2, h2, req2, 10)
  expectHeld(r2, "MIGRATION_HOLD", 10)
  expectEq(FG.holdState(W2.reg).migration, true, "the migration bit is still set")
  expectEq(FG.acknowledgeHold(W.reg, "migration"), true, "fixture: an operator acknowledges")
  local req3 = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local h3 = begin2(api, W, req3)
  local r3 = settleOf(api, W, h3, req3, 10)
  expectEq(r3.state, "settled", "a cycle after the acknowledgement settles")
  expectEq(r3.writes, 2, "and writes both physically landed squares")
  return true
end)

row("R9-LOADBUNDLE-REPLACES-STORES", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "physical command and permit precede store replacement")
  local old = W.reg.stores.nitrogen
  local ok, why = FG.loadBundle(W.reg, FG.serialiseBundle(W.reg))
  expectEq(ok, true, "fixture: a strict loadBundle (" .. tostring(why) .. ")")
  expect(W.reg.stores.nitrogen ~= old, "fixture: loadBundle replaces the store objects")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "STALE_GENERATION", 10)
  expectEq(bundleKey(W.reg), snap, "the receipt wrote into nothing, live or stale")
  expectEq(W.get("nitrogen", 100, 200), 20, "the live value is untouched")
  expectEq(FG.get(old, 100, 200), 20, "and so is the replaced store")
  return true
end)

row("R9-NEVER-CALLS-D-E-API", function(api)
  local W, req = pairWorld()
  local names = { "loadRecord", "loadBundle", "recoverBundle", "acknowledgeHold", "beginBundle", "commitBundle" }
  local counts = withSpies(names, function()
    local h = begin2(api, W, req)
    settleOf(api, W, h, req, 10)
    local req2 = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
    local h2 = begin2(api, W, req2)
    expect(preparePhysical(api, W, h2, req2, 10) ~= nil,
      "second command precedes migration hold")
    W.reg.migration.reopened = true
    settleOf(api, W, h2, req2, 10)
  end)
  for _, n in ipairs(names) do expectEq(counts[n], 0, "the receipt called " .. n) end
  expectEq(FG.holdState(W.reg).held, true, "the hold was not acknowledged for the caller")
  return true
end)

row("R9-BARRIER", function(api)
  local b = need(api, "barrier")()
  expectEq(b.id, "2M-P2CDE-ACTIVATION", "the gate id")
  expectEq(b.gameplayAuthority, false, "the receipt carries no gameplay authority before D and E reconcile")
  local n = 0
  for _ in pairs(b) do n = n + 1 end
  expectEq(n, 2, "the barrier names nothing else")
  return true
end)

-- =============================================================================================
-- GROUP R10: the atomic STORE TRANSACTION. `S` is the store the transaction lives on: the REAL
-- SoilFineGrid on the real pass (it has no applyBatch yet, so each row fails ABSENT:applyBatch),
-- and the reference model's store on the model and fault passes.
-- =============================================================================================
local function mop(gx, gz, fid) return { kind = "membership", gx = gx, gz = gz, fieldId = fid } end
local function vop(layer, gx, gz, v, fid) return { kind = "value", layer = layer, gx = gx, gz = gz, value = v, fieldId = fid } end

local function batchState(W)
  local reg = W.reg
  local gens = {}
  for _, l in ipairs(reg.layers) do gens[l] = reg.stores[l].generation end
  return {
    key = bundleKey(reg), ids = storeIds(reg), gens = gens, sgen = reg.sc.generation,
    mv = FG.membershipVersion(reg.sc), mg = FG.membershipGeneration(reg.sc),
    perm = FG.permissionRevision(reg), hold = FG.holdState(reg),
  }
end
local function expectBatchUnchanged(W, was, what)
  local now = batchState(W)
  expectEq(now.key, was.key, what .. ": the bundle bytes")
  expect(sameStores(W.reg, was.ids), what .. ": the store objects were replaced")
  expectEq(now.sgen, was.sgen, what .. ": the sidecar generation")
  for l, g in pairs(was.gens) do expectEq(now.gens[l], g, what .. ": the generation of " .. l) end
  expectEq(now.mv, was.mv, what .. ": the membership version")
  expectEq(now.mg, was.mg, what .. ": the membership generation")
  expectEq(now.perm, was.perm, what .. ": the permission revision")
  expect(deepEq(now.hold, was.hold), what .. ": the hold state")
end

local function fullOps()
  return {
    mop(100, 200, 5), mop(101, 200, 5),
    vop("nitrogen", 100, 200, 41, 5), vop("nitrogen", 101, 200, 42, 5),
    vop("phosphorus", 100, 200, 21, 5), vop("phosphorus", 101, 200, 22, 5),
    vop("potassium", 100, 200, 31, 5), vop("potassium", 101, 200, 32, 5),
    vop("pH", 100, 200, 6.5, 5), vop("pH", 101, 200, 6.25, 5),
  }
end

row("R10-BATCH-COMMITS-MEMBERSHIP-AND-ALL-LAYERS", function(api, S)
  local apply = need(S, "applyBatch")
  local function run(ops)
    local W = newWorld()
    local ok, info = apply(W.reg, ops)
    expectEq(ok, true, "a feasible batch commits (" .. tostring(info) .. ")")
    return W, info
  end
  local ops = fullOps()
  local W1, info = run(ops)
  expectEq(W1.owner(100, 200), 5, "membership of the first cell")
  expectEq(W1.owner(101, 200), 5, "membership of the second cell")
  expectEq(W1.get("nitrogen", 100, 200), 41, "nitrogen")
  expectEq(W1.get("phosphorus", 101, 200), 22, "phosphorus")
  expectEq(W1.get("potassium", 100, 200), 31, "potassium")
  expectEq(W1.get("pH", 101, 200), 6.25, "pH")
  expectEq(info.ops, #ops, "the transaction reports its operation count")
  expectEq(info.bytes, FG.bundleBytes(W1.reg), "and the exact aggregate bytes after the commit")
  local rev = {}
  for i = #ops, 1, -1 do rev[#rev + 1] = ops[i] end
  local W2 = run(rev)
  local shuf = { ops[3], ops[9], ops[1], ops[6], ops[10], ops[2], ops[4], ops[8], ops[5], ops[7] }
  local W3 = run(shuf)
  expectEq(bundleKey(W2.reg), bundleKey(W1.reg), "the same ops in reverse order give the same bytes")
  expectEq(bundleKey(W3.reg), bundleKey(W1.reg), "and in a shuffled order")
  if S == FG then
    local function afterLengthMutation(label, mutate, prepare)
      local W = newWorld()
      if prepare ~= nil then prepare(W) end
      local primeOk = apply(W.reg, { mop(100, 200, 5), vop("nitrogen", 100, 200, 20, 5) })
      expectEq(primeOk, true, label .. ": fixture primes the first byte base")
      mutate(W)
      local originalSide, originalLayer, measurePacked = FG.serialiseMembership, FG.serialise, FG.measurePackedRecords
      local measurements, serialisations = 0, 0
      FG.measurePackedRecords = function(...)
        measurements = measurements + 1
        return measurePacked(...)
      end
      FG.serialiseMembership = function(...)
        serialisations = serialisations + 1
        return originalSide(...)
      end
      FG.serialise = function(...)
        serialisations = serialisations + 1
        return originalLayer(...)
      end
      local ran, ok, receipt = pcall(apply, W.reg,
        { mop(120, 200, 5), vop("nitrogen", 120, 200, 21, 5) })
      FG.serialiseMembership, FG.serialise, FG.measurePackedRecords = originalSide, originalLayer, measurePacked
      expectEq(ran, true, label .. ": next batch does not unwind")
      expectEq(ok, true, label .. ": next batch commits")
      expectEq(measurements, 1, label .. ": changed serialized length requires a fresh byte base")
      expectEq(serialisations, 0, label .. ": a cold byte base does not pack or checksum records")
      expectEq(receipt.bytes, FG.bundleBytes(W.reg), label .. ": fresh byte base is exact")
    end
    afterLengthMutation("entry-budget header", function(W)
      expectEq(FG.setEntryBudget(W.reg.stores.nitrogen, 1000), true,
        "fixture: entry budget header changes")
    end)
    afterLengthMutation("membership invalidation", function(W)
      expectEq(FG.invalidateMembership(W.reg.stores.nitrogen, "plough"), true,
        "fixture: membership mask invalidates")
    end)
    afterLengthMutation("coarse import", function(W)
      W.coarse("nitrogen", 104, 200, 5, 17)
    end, function(W)
      expectEq(FG.setMembership(W.reg.stores.nitrogen, 104, 200, 5), true,
        "fixture: coarse cell is already owned before byte-base priming")
    end)
    afterLengthMutation("generation opening", function(W)
      expectEq(FG.commitBundle(W.reg), true, "fixture: initial generation commits")
      expectEq(FG.beginBundle(W.reg), true, "fixture: next generation opens")
    end)
    afterLengthMutation("layer record replacement", function(W)
      local blob = FG.serialise(W.reg.stores.nitrogen)
      expect(FG.loadRecord(W.reg, "nitrogen", blob) ~= nil,
        "fixture: valid same-generation layer record replaces a store")
    end)
    afterLengthMutation("bundle load", function(W)
      local bundle = FG.serialiseBundle(W.reg)
      expectEq(FG.loadBundle(W.reg, bundle), true,
        "fixture: a coherent bundle loads")
    end)
    afterLengthMutation("bundle recovery", function(W)
      expectEq(FG.commitBundle(W.reg), true, "fixture: recovery input commits")
      local bundle = FG.serialiseBundle(W.reg)
      expectEq(FG.recoverBundle(W.reg, bundle), true,
        "fixture: a coherent current generation recovers")
    end)
    local digitsWorld = newWorld()
    for step = 1, 16 do
      local x = 100 + step
      local ok, receipt = apply(digitsWorld.reg,
        { mop(x, 200, 5), vop("nitrogen", x, 200, step, 5) })
      expectEq(ok, true, "consecutive batch " .. step .. " commits")
      expectEq(receipt.bytes, FG.bundleBytes(digitsWorld.reg),
        "consecutive batch " .. step .. " accounts for header/body digit boundaries")
    end
    expectEq(FG.setOwnerBudget(digitsWorld.reg.stores.nitrogen, 1000), true,
      "fixture: changing a serialized header invalidates the byte base")
    local changedOk, changedReceipt = apply(digitsWorld.reg,
      { mop(117, 200, 5), vop("nitrogen", 117, 200, 17, 5) })
    expectEq(changedOk, true, "batch after changed owner budget commits")
    expectEq(changedReceipt.bytes, FG.bundleBytes(digitsWorld.reg),
      "batch after changed owner budget reports exact bytes")
    local reassignedOk, reassignedReceipt = apply(digitsWorld.reg,
      { mop(117, 200, 6), vop("nitrogen", 117, 200, 18, 6) })
    expectEq(reassignedOk, true, "an existing 2 m cell changes field authority")
    expectEq(reassignedReceipt.bytes, FG.bundleBytes(digitsWorld.reg),
      "the membership-version header delta is exact")
    for _, count in ipairs({ 1, 10, 100 }) do
      local populated = newWorld()
      for t = 0, count - 1 do
        populated.put("nitrogen", (t % 32) * 32, math.floor(t / 32) * 32, 5, t + 1)
      end
      local firstOk = apply(populated.reg, { mop(100, 200, 5), vop("nitrogen", 100, 200, 40, 5) })
      expectEq(firstOk, true, "fixture: populated " .. count .. " tile registry primes one byte base")
      local originalSide, originalLayer = FG.serialiseMembership, FG.serialise
      FG.serialiseMembership = function() error("per-cycle full sidecar serialisation at " .. count .. " tiles", 0) end
      FG.serialise = function() error("per-cycle full layer serialisation at " .. count .. " tiles", 0) end
      local ran, ok, info2 = pcall(apply, populated.reg, { mop(101, 200, 5), vop("nitrogen", 101, 200, 41, 5) })
      FG.serialiseMembership, FG.serialise = originalSide, originalLayer
      expectEq(ran, true, "warmed " .. count .. " tile registry returns normally")
      expectEq(ok, true, "warmed " .. count .. " tile registry skips all-record serialisation")
      expectEq(info2.bytes, FG.bundleBytes(populated.reg), "warmed " .. count .. " tile registry reports exact bytes")
    end
    local originalSide, originalLayer = FG.serialiseMembership, FG.serialise
    FG.serialiseMembership = function() error("per-cycle full sidecar serialisation", 0) end
    FG.serialise = function() error("per-cycle full layer serialisation", 0) end
    local ran, ok, info2 = pcall(apply, W1.reg, { mop(102, 200, 5), vop("nitrogen", 102, 200, 43, 5) })
    FG.serialiseMembership, FG.serialise = originalSide, originalLayer
    expectEq(ran, true, "a warmed batch does not unwind from full serialisation")
    expectEq(ok, true, "a warmed batch does not serialise the whole authority registry")
    expectEq(info2.bytes, FG.bundleBytes(W1.reg), "a warmed batch still reports exact bytes")
  end
  return true
end)

row("R10-LATER-LAYER-FAILURE-LEAVES-NOTHING", function(api, S)
  local apply = need(S, "applyBatch")
  local W = newWorld()
  W.put("potassium", 101, 200, 5, 30)
  expectEq(FG.setEntryBudget(W.reg.stores.potassium, 1), true, "fixture: the potassium layer is full")
  local was = batchState(W)
  local ok, code = apply(W.reg, { mop(100, 200, 5), vop("nitrogen", 100, 200, 40, 5), vop("potassium", 100, 200, 50, 5) })
  expect(ok == nil, "a batch whose later layer cannot take its write is refused")
  expectEq(code, "BATCH_REFUSED", "the refusal code")
  expectBatchUnchanged(W, was, "after the later-layer refusal")
  expectEq(W.owner(100, 200), nil, "no membership was left behind")
  expectEq(W.get("nitrogen", 100, 200), nil, "the earlier feasible nitrogen write was not left behind")
  expectEq(FG.isOverBudget(W.reg.stores.potassium), false, "the live store carries no sticky fault from a staged refusal")
  expectEq(FG.budgetFault(W.reg.stores.potassium), nil, "and records no fault")
  return true
end)

row("R10-MEMBERSHIP-AND-VALUE-FAILURE-LEAVES-NOTHING", function(api, S)
  local apply = need(S, "applyBatch")
  local W = newWorld()
  W.put("nitrogen", 101, 200, 5, 30)
  expectEq(FG.setEntryBudget(W.reg.stores.nitrogen, 1), true, "fixture: the nitrogen layer is full")
  local was = batchState(W)
  local ok, code = apply(W.reg, { mop(100, 200, 5), vop("nitrogen", 100, 200, 40, 5) })
  expect(ok == nil, "a fresh owner whose value cannot be written is refused whole")
  expectEq(code, "BATCH_REFUSED", "the refusal code")
  expectBatchUnchanged(W, was, "after the membership and value refusal")
  expectEq(W.owner(100, 200), nil, "the owner was not left without its value")
  return true
end)

row("R10-EXACT-AGGREGATE-BYTE-BOUNDARY", function(api, S)
  local apply = need(S, "applyBatch")
  local function world()
    local W = newWorld()
    W.put("nitrogen", 100, 200, 5, 20)
    W.put("potassium", 100, 200, 5, 30)
    return W
  end
  local ops = { mop(101, 200, 5), vop("nitrogen", 101, 200, 40, 5), vop("potassium", 101, 200, 50, 5) }
  local W1 = world()
  local before = FG.bundleBytes(W1.reg)
  local ok1, info = apply(W1.reg, ops)
  expectEq(ok1, true, "fixture: the batch fits the default budget")
  local exact = FG.bundleBytes(W1.reg)
  expect(exact > before, "fixture: the batch grows the bundle (" .. before .. " to " .. exact .. ")")
  expectEq(info.bytes, exact, "the transaction reports the exact bytes")
  local W2 = world()
  expectEq(FG.setAggregateBudget(W2.reg, exact), true, "fixture: budget exactly the final bytes")
  local ok2 = apply(W2.reg, ops)
  expectEq(ok2, true, "a budget equal to the exact final bytes admits the batch")
  expectEq(FG.isOverAggregateBudget(W2.reg), false, "and the bundle is not over budget")
  expectEq(FG.bundleBytes(W2.reg), exact, "at exactly the budget")
  local W3 = world()
  expectEq(FG.setAggregateBudget(W3.reg, exact - 1), true, "fixture: budget one byte short")
  local was = batchState(W3)
  local ok3, code3 = apply(W3.reg, ops)
  expect(ok3 == nil, "one byte over the aggregate budget is refused")
  expect(code3 == "BATCH_OVER_BUDGET" or code3 == "BATCH_REFUSED", "refusal code " .. tostring(code3))
  expectBatchUnchanged(W3, was, "after the one-byte-over refusal")
  expectEq(FG.isOverAggregateBudget(W3.reg), false, "the live bundle is not left over budget")
  return true
end)

row("R10-OPS-ARE-VALIDATED", function(api, S)
  local apply = need(S, "applyBatch")
  local W = newWorld()
  local function bad(ops, want, what)
    local was = batchState(W)
    local ok, code = apply(W.reg, ops)
    expect(ok == nil, what .. ": a result came back")
    note(code)
    expectEq(code, want, what)
    expectBatchUnchanged(W, was, what)
  end
  bad({ mop(100, 200, 5), mop(100, 200, 5) }, "BATCH_DUPLICATE", "a duplicated membership op")
  bad({ vop("nitrogen", 100, 200, 20, 5), vop("nitrogen", 100, 200, 20, 5) }, "BATCH_DUPLICATE", "a duplicated value op")
  bad({ mop(100, 200, 5), vop("nitrogen", 100, 200, 20, 5), vop("nitrogen", 100, 200, 30, 5) }, "BATCH_CONFLICT", "two different values for one cell and layer")
  bad({ mop(100, 200, 5), mop(100, 200, 6) }, "BATCH_CONFLICT", "two owners for one cell")
  bad({ mop(100, 200, 5), vop("nitrogen", 100, 200, 20, 6) }, "BATCH_CONFLICT", "a value for a field the membership op does not name")
  bad({ mop(100, 200, 5), vop("nitrogen", 100, 200, 0 / 0, 5) }, "BATCH_BAD_OP", "a NaN value")
  bad({ mop(100, 200, 5), vop("nitrogen", 100, 200, 1 / 0, 5) }, "BATCH_BAD_OP", "an infinite value")
  bad({ mop(100, 200, 5), vop("noSuchLayer", 100, 200, 20, 5) }, "BATCH_BAD_OP", "an unknown layer")
  bad({ mop(100.5, 200, 5) }, "BATCH_BAD_OP", "a fractional cell")
  bad({ mop(100, 200, 0) }, "BATCH_BAD_OP", "field id zero")
  bad({ { kind = "teleport", gx = 1, gz = 1, fieldId = 5 } }, "BATCH_BAD_OP", "an unknown op kind")
  bad({}, "BATCH_BAD_OP", "an empty batch")
  bad("ops", "BATCH_BAD_OP", "a batch that is not a list")
  if S == FG then
    local hole = { [1] = mop(100, 200, 5), [3] = mop(101, 200, 5) }
    bad(hole, "BATCH_BAD_OP", "a sparse carrier")
    local named = { mop(100, 200, 5), extra = mop(101, 200, 5) }
    bad(named, "BATCH_BAD_OP", "a named carrier key")
    local extra = mop(100, 200, 5)
    extra.injected = true
    bad({ extra }, "BATCH_BAD_OP", "an extra operation key")
  end
  local ok, code = apply({ stores = {} }, { mop(100, 200, 5) })
  expect(ok == nil, "a malformed registry is refused")
  expectEq(code, "BAD_REGISTRY", "and named")
  return true
end)

row("R10-NEVER-USES-SAVE-MACHINERY", function(api, S)
  local apply = need(S, "applyBatch")
  local W = newWorld()
  W.put("nitrogen", 101, 200, 5, 30)
  local was = batchState(W)
  local ok
  local counts = withSpies({ "loadRecord", "loadBundle", "recoverBundle", "acknowledgeHold", "beginBundle", "commitBundle" }, function()
    ok = apply(W.reg, { mop(100, 200, 5), vop("nitrogen", 100, 200, 40, 5), vop("potassium", 100, 200, 50, 5) })
  end)
  expectEq(ok, true, "fixture: the batch commits")
  for n, c in pairs(counts) do expectEq(c, 0, "the transaction called " .. n) end
  expect(sameStores(W.reg, was.ids), "the store objects were replaced by a commit")
  expectEq(W.reg.sc.generation, was.sgen, "a commit does not bump the bundle generation")
  for l, g in pairs(was.gens) do expectEq(W.reg.stores[l].generation, g, "the generation of " .. l) end
  expect(deepEq(FG.holdState(W.reg), was.hold), "no hold moved")
  expectEq(W.get("nitrogen", 100, 200), 40, "the write is live")
  return true
end)

-- =============================================================================================
-- GROUP R11: compare-and-swap on EVERY decision input of EVERY listed cell, not on a counter.
-- Three cells in one section: A=20 (treated), B=80 (skipped, above target), C=30 (treated).
-- =============================================================================================
local function casWorld(opts)
  opts = opts or {}
  local W = opts.forgotten and forgottenWorld({ { 100, 200, 20 }, { 101, 200, 80 }, { 102, 200, 30 } }, 5) or newWorld()
  if not opts.forgotten then
    W.put("nitrogen", 100, 200, 5, 20)
    W.put("nitrogen", 101, 200, 5, 80)
    W.put("nitrogen", 102, 200, 5, 30)
  end
  if opts.phos then
    for _, gx in ipairs({ 100, 101, 102 }) do W.put("phosphorus", gx, 200, 5, 10) end
  end
  local req = W.req({
    policy = opts.policy, effects = opts.effects,
    workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 }, { gx = 102, gz = 200 } }) },
  })
  return W, req
end
local function nset(W, gx, v) expectEq(FG.set(W.reg.stores.nitrogen, gx, 200, v, 5), true, "fixture: write " .. gx) end

row("R11-SKIPPED-CELL-MOVES-INTO-TARGET", function(api)
  local W, req = casWorld()
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 101, 200).state, "skip", "fixture: the skipped cell")
  expect(preparePhysical(api, W, h, req, 9) ~= nil,
    "command and permit precede the skipped-cell mutation")
  nset(W, 101, 10)
  local r = settleOf(api, W, h, req, 9)
  expectHeld(r, "CELL_CHANGED", 9)
  expectEq(W.get("nitrogen", 100, 200), 20, "nothing was written for the treated cell")
  return true
end)

row("R11-TREATED-CELL-CHANGES-VALUE", function(api)
  local W, req = casWorld()
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 9) ~= nil,
    "first command and permit precede changed value")
  nset(W, 100, 90)
  local r = settleOf(api, W, h, req, 9)
  expectHeld(r, "CELL_CHANGED", 9)
  local W2, req2 = casWorld()
  local h2 = begin2(api, W2, req2)
  expect(preparePhysical(api, W2, h2, req2, 9) ~= nil,
    "second command and permit precede changed value")
  nset(W2, 102, 31)
  local r2 = settleOf(api, W2, h2, req2, 9)
  expectHeld(r2, "CELL_CHANGED", 9)
  expectEq(W2.get("nitrogen", 102, 200), 31, "the cell keeps the value the other writer gave it")
  return true
end)

row("R11-CROP-OR-GROWTH-CHANGE", function(api)
  local function world()
    local W, req = casWorld({ policy = { kind = "belowTarget", layer = "nitrogen", target = 50, crop = 3 } })
    W.res.crop(100, 200, 3, 3)
    W.res.crop(101, 200, api == SoilApplicationReceipt and 3 or 5, 3)
    W.res.crop(102, 200, 3, 3)
    return W, req
  end
  local W, req = world()
  local h, d = begin2(api, W, req)
  if api == SoilApplicationReceipt then
    expectEq(d.workAreas[1].actuated, true,
      "production CAS fixture starts with a legitimately open unit")
  else
    expectEq(mustCell(d, "S1", 101, 200).reason, "crop-mismatch",
      "model fixture: the skipped cell is another crop")
  end
  expect(preparePhysical(api, W, h, req, 9) ~= nil,
    "command and permit precede crop change")
  W.res.crop(101, 200, api == SoilApplicationReceipt and 5 or 3, 3)
  expectHeld(settleOf(api, W, h, req, 9), "CELL_CHANGED", 9)
  local W2, req2 = world()
  local h2 = begin2(api, W2, req2)
  expect(preparePhysical(api, W2, h2, req2, 9) ~= nil,
    "command and permit precede growth change")
  W2.res.crop(100, 200, 3, 4)
  expectHeld(settleOf(api, W2, h2, req2, 9), "CELL_CHANGED", 9)
  local W3, req3 = world()
  local h3 = begin2(api, W3, req3)
  expect(preparePhysical(api, W3, h3, req3, 9) ~= nil,
    "command and permit precede neighbour crop change")
  W3.res.crop(102, 200, 5, 3)
  expectHeld(settleOf(api, W3, h3, req3, 9), "CELL_CHANGED", 9)
  return true
end)

row("R11-OWNER-APPEARS-ON-A-SKIPPED-CELL", function(api)
  local W, req = casWorld({ forgotten = true })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 101, 200).state, "skip", "fixture: the skipped cell")
  expect(preparePhysical(api, W, h, req, 9) ~= nil,
    "command and permit precede owner change")
  local mv = FG.membershipVersion(W.reg.sc)
  expectEq(FG.setMembership(W.reg.stores.nitrogen, 101, 200, 5), true, "fixture: another writer gives the skipped cell an owner")
  expectEq(FG.membershipVersion(W.reg.sc), mv, "fixture: a fresh owner does not bump the membership version")
  expectHeld(settleOf(api, W, h, req, 9), "CELL_CHANGED", 9)
  return true
end)

row("R11-RESOLVER-ANSWER-CHANGE", function(api)
  local W, req = casWorld({ forgotten = true })
  local h, d = begin2(api, W, req)
  expectEq(mustCell(d, "S1", 100, 200).membership.source, "resolver", "fixture: the answer came from the resolver")
  expect(preparePhysical(api, W, h, req, 9) ~= nil,
    "command and permit precede resolver answer change")
  W.res.field(100, 200, 6)
  expectEq(W.res.epoch(), 1, "fixture: the resolver epoch did not move")
  expectHeld(settleOf(api, W, h, req, 9), "CELL_CHANGED", 9)
  expectEq(W.owner(100, 200), nil, "no membership was written from the old answer")
  return true
end)

row("R11-EFFECT-LAYER-CHANGE", function(api)
  local W, req = casWorld({ phos = true, effects = { { layer = "nitrogen", perUnit = 2 }, { layer = "phosphorus", perUnit = 1 } } })
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 9) ~= nil,
    "command and permit precede effect-layer mutation")
  expectEq(FG.set(W.reg.stores.phosphorus, 100, 200, 70, 5), true, "fixture: another writer moves phosphorus")
  expectHeld(settleOf(api, W, h, req, 9), "CELL_CHANGED", 9)
  return true
end)

-- The positive control for the CAS: a change that is NOT an input of any listed decision must not
-- hold. A counter that moves on any membership write, or any change to a layer the cycle does not
-- read, would hold here and every busy server would never settle.
row("R11-UNRELATED-CHANGES-DO-NOT-HOLD", function(api)
  local W, req = casWorld()
  local h = begin2(api, W, req)
  local mg = FG.membershipGeneration(W.reg.sc)
  expectEq(FG.setMembership(W.reg.stores.nitrogen, 300, 300, 6), true, "fixture: an owner appears far from the pass")
  expect(FG.membershipGeneration(W.reg.sc) ~= mg, "fixture: that moved the membership generation")
  W.put("pH", 100, 200, 5, 6.5)
  W.put("phosphorus", 101, 200, 5, 12)
  W.put("nitrogen", 400, 400, 6, 55)
  expectEq(W.get("nitrogen", 400, 400), 55, "fixture: a value elsewhere on the layer")
  local r = settleOf(api, W, h, req, 9)
  expectEq(r.state, "settled", "an unrelated change must not hold the cycle")
  expectEq(r.writes, 3, "writes: all three physically landed cells")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 20 + 2 * 3), "treated A")
  expectNear(W.get("nitrogen", 102, 200), Q("nitrogen", 30 + 2 * 3), "treated C")
  expectNear(W.get("nitrogen", 101, 200), Q("nitrogen", 80 + 2 * 3), "the at-target cell receives the real effect")
  expectEq(W.get("pH", 100, 200), 6.5, "the unrelated layer keeps its value")
  return true
end)

-- =============================================================================================
-- GROUP R12: the rollback hold, an autosave that is not a hold, and a replaced store
-- =============================================================================================
row("R12-ROLLBACK-HOLD", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "physical command and permit precede rollback hold")
  W.reg.sc.hold = (W.reg.sc.hold or 0) + 2
  local hs = FG.holdState(W.reg)
  expectEq(hs.rollback, true, "fixture: a rollback hold")
  expectEq(hs.migration, false, "fixture: and no migration hold")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "ROLLBACK_HOLD", 10)
  expectEq(r.holds.rollback, true, "the receipt shows the rollback hold")
  expectEq(r.holds.migration, false, "and not a migration hold")
  expectEq(viewOf(api, W, h).held, "ROLLBACK_HOLD", "the receipt names it")
  expectEq(FG.holdState(W.reg).rollback, true, "the hold stays visible: the receipt never clears it")
  expectEq(FG.holdState(W.reg).migration, false, "and no other hold appeared")
  expectEq(bundleKey(W.reg), snap, "nothing was written")
  expectEq(W.get("nitrogen", 100, 200), 20, "the value is untouched")
  local W2, req2 = pairWorld()
  local h2 = begin2(api, W2, req2)
  expect(preparePhysical(api, W2, h2, req2, 10) ~= nil,
    "second physical command precedes combined hold")
  W2.reg.sc.hold = (W2.reg.sc.hold or 0) + 2
  W2.reg.migration.reopened = true
  local r2 = settleOf(api, W2, h2, req2, 10)
  expectHeld(r2, "MIGRATION_HOLD", 10)
  expectEq(r2.holds.migration, true, "both holds are shown: migration")
  expectEq(r2.holds.rollback, true, "both holds are shown: rollback")
  expectEq(FG.holdState(W2.reg).migration, true, "the migration hold is still set")
  expectEq(FG.holdState(W2.reg).rollback, true, "the rollback hold is still set")
  expectEq(FG.acknowledgeHold(W.reg, "rollback"), true, "fixture: an operator acknowledges")
  local req3 = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local h3 = begin2(api, W, req3)
  local r3 = settleOf(api, W, h3, req3, 10)
  expectEq(r3.state, "settled", "a cycle after the acknowledgement settles")
  expectEq(r3.writes, 2, "and writes both physically landed squares")
  return true
end)

row("R12-AUTOSAVE-DOES-NOT-HOLD", function(api)
  local W, req = pairWorld()
  if W.reg.sc.committed ~= true then
    expectEq(FG.commitBundle(W.reg), true, "fixture: seal the fresh registry")
  end
  local h = begin2(api, W, req)
  local ids = storeIds(W.reg)
  local g0 = W.reg.sc.generation
  expectEq(FG.beginBundle(W.reg), true, "fixture: an autosave opens a generation")
  expectEq(FG.commitBundle(W.reg), true, "fixture: and seals it")
  expectEq(W.reg.sc.generation, g0 + 1, "fixture: the bundle generation moved")
  expectEq(W.reg.stores.nitrogen.generation, g0 + 1, "fixture: so did the store generation")
  expect(sameStores(W.reg, ids), "fixture: an autosave keeps the store objects")
  expectEq(FG.holdState(W.reg).held, false, "fixture: and raises no hold")
  local r = settleOf(api, W, h, req, 10)
  expectEq(r.state, "settled", "an autosave alone must not hold or retry the cycle")
  expectEq(r.writes, 2, "and each physically landed square is written once")
  expectNear(W.get("nitrogen", 100, 200), Q("nitrogen", 20 + 2 * 5), "the value is written")
  return true
end)

row("R12-STORE-REPLACEMENT-DEBIT-NEVER-REPLAYED", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  expect(preparePhysical(api, W, h, req, 10) ~= nil,
    "physical command and permit precede reload")
  local old = W.reg.stores.nitrogen
  expectEq(FG.loadBundle(W.reg, FG.serialiseBundle(W.reg)), true, "fixture: a reload replaces the stores")
  expect(W.reg.stores.nitrogen ~= old, "fixture: the store object is new")
  local snap = bundleKey(W.reg)
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "STALE_GENERATION", 10)
  expectEq(r.debit.litres, 10, "the physical debit is recorded once")
  expectEq(bundleKey(W.reg), snap, "nothing is written into the new stores")
  local again, code = attemptSettle(api, W, h, req, 10)
  refused(api, again, code, "ALREADY_SETTLED", "a second settle after the reload")
  local v = viewOf(api, W, h)
  expectEq(v.state, "held", "the receipt stays held")
  expectEq(v.debit.litres, 10, "and the debit is still the one that was recorded")
  expectEq(bundleKey(W.reg), snap, "and nothing changed")
  local reopen, rc = need(api, "open")(W.reg, req, W.ctx)
  refused(api, reopen, rc, "DUPLICATE_CYCLE", "reopening the same cycle key")
  local req2 = W.req({ workAreas = { sec1(W, { { gx = 100, gz = 200 }, { gx = 101, gz = 200 } }) } })
  local h2 = begin2(api, W, req2)
  local r2 = settleOf(api, W, h2, req2, 10)
  expectEq(r2.state, "settled", "a NEW cycle against the new stores settles")
  return true
end)

-- =============================================================================================
-- GROUP C: controls that PASS now (no module needed). They prove the fixtures and the store facts
-- the receipt rests on, so a red below is the module's absence and not a broken fixture.
-- =============================================================================================
local CONTROLS = {}
local function control(id, fn) CONTROLS[#CONTROLS + 1] = { id = id, fn = fn } end

control("C-STUB-PREDICATE-SELECTS-ITS-SIX-FIXTURE-LAYERS", function()
  local got = {}
  for _, r in ipairs(STUB_ROWS) do
    if AuthorityDisposition.getsFineGridStore(r) then got[#got + 1] = r.name end
  end
  table.sort(got)
  expectEq(table.concat(got, ","), table.concat(CARRIERS, ","), "stub carriers")
  for _, r in ipairs(STUB_ROWS) do
    if r.name == "cd15" then
      expectEq(r.disposition, "fine-authority", "cd15 is fine-authority")
      expectEq(AuthorityDisposition.getsFineGridStore(r), false, "and still not a carrier")
    end
  end
  return true
end)

control("C-REGISTRY-BUILDS-FROM-THE-STUB", function()
  local W = newWorld()
  expectEq(table.concat(W.reg.layers, ","), table.concat(CARRIERS, ","), "registry layers")
  expectEq(W.reg.stores.zoneData, nil, "no zone store")
  expectEq(W.reg.stores.cd15, nil, "no cd15 store")
  expectEq(W.reg.sc.maxId, 255, "default sidecar width")
  expectEq(newWorld({ channels = 3 }).reg.sc.maxId, 7, "a 3-bit sidecar")
  return true
end)

control("C-FIXTURE-OPPOSING-CELLS-ARE-DISTINCT-2M-CELLS", function()
  local W = newWorld()
  local A, B = pair(W, 100, 200, 20, 101, 200, 80)
  expectEq(W.get("nitrogen", A.gx, A.gz), 20, "A")
  expectEq(W.get("nitrogen", B.gx, B.gz), 80, "B")
  local ax = W.centre(100, 200)
  local bx = W.centre(101, 200)
  expectNear(bx - ax, 2, "adjacent centres are 2 m apart")
  local gx, gz = FG.cellOfWorld(W.geom, ax, select(2, W.centre(100, 200)))
  expectEq(gx, 100, "a centre maps back to its cell")
  expectEq(gz, 200, "gz")
  return true
end)

control("C-SET-IS-REFUSED-OUTSIDE-ITS-FIELD", function()
  local W = newWorld()
  local s = W.reg.stores.nitrogen
  expectEq(FG.set(s, 5, 5, 10, 5), false, "a write with no membership")
  expectEq(FG.setMembership(s, 5, 5, 5), true, "fixture: membership")
  expectEq(FG.set(s, 5, 5, 10, 6), false, "a write under another field")
  expectEq(FG.get(s, 5, 5), nil, "the refused writes left it unknown")
  expectEq(FG.set(s, 5, 5, 10, 5), true, "a write under its own field")
  expectEq(FG.get(s, 5, 5), 10, "the value")
  return true
end)

control("C-WRITE-CHANGES-THE-BUNDLE-AND-A-READ-DOES-NOT", function()
  local W = newWorld()
  W.put("nitrogen", 5, 5, 5, 10)
  local k0 = bundleKey(W.reg)
  FG.get(W.reg.stores.nitrogen, 5, 5)
  FG.isKnown(W.reg.stores.nitrogen, 5, 5)
  FG.membershipOf(W.reg.stores.nitrogen, 5, 5)
  expectEq(bundleKey(W.reg), k0, "reads change no byte")
  FG.set(W.reg.stores.nitrogen, 5, 5, 11, 5)
  expect(bundleKey(W.reg) ~= k0, "a write changes the bytes")
  return true
end)

control("C-A-VALUE-WRITE-BUMPS-NO-VERSION", function()
  local W = newWorld()
  W.put("nitrogen", 5, 5, 5, 10)
  local s = W.reg.stores.nitrogen
  local mv, mg, gen = FG.membershipVersion(W.reg.sc), FG.membershipGeneration(W.reg.sc), s.generation
  FG.set(s, 5, 5, 12, 5)
  expectEq(FG.membershipVersion(W.reg.sc), mv, "mv")
  expectEq(FG.membershipGeneration(W.reg.sc), mg, "mg")
  expectEq(s.generation, gen, "generation")
  return true
end)

control("C-THE-STORE-HAS-NO-REMOVE-API", function()
  for _, n in ipairs({ "remove", "clear", "unset", "delete", "clearCell", "removeCell", "removeMembership",
    "unsetMembership", "clearMembership", "erase", "forgetCell" }) do
    expectEq(FG[n], nil, "FG." .. n)
  end
  return true
end)

control("C-INVALIDATE-DROPS-MEMBERSHIP-AND-KEEPS-VALUES", function()
  local W = newWorld()
  W.put("nitrogen", 5, 5, 5, 10)
  local mv, mg = FG.membershipVersion(W.reg.sc), FG.membershipGeneration(W.reg.sc)
  W.forget("plough")
  expectEq(W.get("nitrogen", 5, 5), 10, "the value survives")
  expectEq(W.owner(5, 5), nil, "the membership does not")
  expect(FG.membershipVersion(W.reg.sc) > mv, "mv bumped")
  expect(FG.membershipGeneration(W.reg.sc) > mg, "mg bumped")
  return true
end)

control("C-AN-OWNER-BUDGET-REFUSAL-IS-A-STICKY-FAULT", function()
  local W = newWorld()
  local s = W.reg.stores.nitrogen
  expectEq(FG.setOwnerBudget(W.reg, 1), true, "fixture: a budget of one")
  expectEq(FG.setMembership(s, 1, 1, 5), true, "the first owner")
  expectEq(FG.setMembership(s, 2, 2, 5), false, "the second is refused")
  expectEq(FG.isOverBudget(s), true, "the refusal is a sticky store fault")
  expect(FG.budgetFault(s) ~= nil, "with a recorded fault")
  expectEq(FG.membershipOf(s, 2, 2), nil, "and nothing was stored")
  return true
end)

control("C-LOADBUNDLE-REPLACES-THE-STORE-OBJECTS", function()
  local W = newWorld()
  W.put("nitrogen", 5, 5, 5, 10)
  local before = W.reg.stores.nitrogen
  local ok, why = FG.loadBundle(W.reg, FG.serialiseBundle(W.reg))
  expectEq(ok, true, "a strict loadBundle of the registry's own bytes (" .. tostring(why) .. ")")
  expect(W.reg.stores.nitrogen ~= before, "the store object was replaced")
  expectEq(FG.get(W.reg.stores.nitrogen, 5, 5), 10, "with the same value")
  return true
end)

control("C-REFUSAL-TABLE-SPEC-SHAPE", function()
  local n, by = 0, { reject = 0, withhold = 0, hold = 0 }
  for _, lvl in pairs(SPEC) do
    n = n + 1
    expect(by[lvl] ~= nil, "unknown level " .. tostring(lvl))
    by[lvl] = by[lvl] + 1
  end
  expectEq(n, 39, "refusal codes")
  expectEq(by.reject, 22, "reject codes")
  expectEq(by.withhold, 9, "withhold codes")
  expectEq(by.hold, 8, "hold codes")
  return true
end)

control("C-LIVE-FARMLAND-IDS-ARE-NOT-DERIVED-FROM-THE-SIDECAR-WIDTH", function()
  local W = newWorld()
  expectEq(W.reg.sc.maxId, 255, "the sidecar can name 255 farmlands")
  expectEq(FG.setMembership(W.reg.stores.nitrogen, 5, 5, 255), true, "the store accepts the top id")
  expectEq(FG.setMembership(W.reg.stores.nitrogen, 6, 6, 256), false, "and refuses the next")
  local n = 0
  for _, id in ipairs(MAP_IDS) do n = n + 1 end
  expect(MAP_IDS[#MAP_IDS] - #MAP_IDS > 20, "the fixture map ids are NON-DENSE (the largest id is far above the count)")
  return true
end)

-- The sweep oracle is checked against hand-computed areas, so a rule that merely agrees with
-- itself cannot pass: a 3 m by 2 m pass on cell borders, a rectangle with a 1 m offset, a 45 degree
-- square of side 2, and a pass that only touches a cell edge.
control("C-SWEEP-ORACLE-MATCHES-HAND-COMPUTED-AREAS", function()
  local W = newWorld()
  local cs = W.geom.cellSize
  local ox = FG.cellCentre(W.geom, 0, 0) - cs / 2
  local oz = select(2, FG.cellCentre(W.geom, 0, 0)) - cs / 2
  local function sweep(sx, sz, wx, wz, hx, hz)
    local s = sweepCells(FG, W.geom, { start = { x = sx, z = sz }, width = { x = wx, z = wz }, height = { x = hx, z = hz } })
    expect(s ~= nil, "the sweep is valid")
    return s
  end
  local a = sweep(ox + 200, oz + 400, ox + 204, oz + 400, ox + 200, oz + 404)
  expectEq(#a.cells, 4, "a 4 m by 4 m pass on cell borders covers four cells")
  for _, c in ipairs(a.cells) do expectNear(c.area, 4, "each is covered whole") end
  expectNear(a.area, 16, "total")
  local b = sweep(ox + 201, oz + 401, ox + 203, oz + 401, ox + 201, oz + 403)
  expectEq(#b.cells, 4, "a 2 m square offset by 1 m straddles four cells")
  for _, c in ipairs(b.cells) do expectNear(c.area, 1, "one square metre in each") end
  local d = sweep(ox + 202, oz + 400, ox + 204, oz + 402, ox + 200, oz + 402)
  expectNear(d.area, 8, "a 45 degree square of side 2 sqrt 2")
  local sum = 0
  for _, c in ipairs(d.cells) do sum = sum + c.area end
  expectNear(sum, 8, "its cell areas add up to its area")
  local e = sweep(ox + 200, oz + 400, ox + 202, oz + 400, ox + 200, oz + 402)
  expectEq(#e.cells, 1, "a pass that exactly fills one cell touches no neighbour")
  return true
end)

-- The layer domain is checked by RULE here, and against the real value map by the Node gate.
control("C-LAYER-DOMAIN-RULE-IS-CLAMP-THEN-QUANTISE", function()
  expectEq(RAW_SPAN, 254, "254 steps")
  for _, l in ipairs(CARRIERS) do
    local d = DOMAIN[l]
    expectNear(Q(l, d.min), d.min, l .. " floor is a step")
    expectNear(Q(l, d.max), d.max, l .. " ceiling is a step")
    expectNear(Q(l, d.max + 1e9), d.max, l .. " clamps above")
    expectNear(Q(l, d.min - 1e9), d.min, l .. " clamps below")
    expectNear(Q(l, 1 / 0), d.max, l .. " infinity is clamped")
    expectEq(Q(l, 0 / 0), nil, l .. " NaN has no answer")
    local mid = d.min + (d.max - d.min) * 0.371
    expectNear(Q(l, Q(l, mid)), Q(l, mid), l .. " is idempotent")
    local step = (d.max - d.min) / RAW_SPAN
    expect(math.abs(Q(l, mid) - mid) <= step / 2 + 1e-9, l .. " moves a value by at most half a step")
  end
  return true
end)

control("C-ENTRY-BUDGET-REFUSES-A-FRESH-CELL-AND-NEVER-AN-OVERWRITE", function()
  local W = newWorld()
  local s = W.reg.stores.nitrogen
  W.put("nitrogen", 5, 5, 5, 10)
  expectEq(FG.setEntryBudget(s, 1), true, "fixture: a budget of one entry")
  expectEq(FG.setMembership(s, 6, 6, 5), true, "membership for a second cell")
  expectEq(FG.set(s, 6, 6, 10, 5), false, "a fresh cell past the budget is refused")
  expectEq(FG.get(s, 6, 6), nil, "and stores nothing")
  expectEq(FG.set(s, 5, 5, 99, 5), true, "an overwrite never refuses")
  expectEq(FG.get(s, 5, 5), 99, "and lands")
  return true
end)

control("C-AGGREGATE-BYTES-ARE-EXACT-AND-THE-BUDGET-IS-A-BOUNDARY", function()
  local W = newWorld()
  W.put("nitrogen", 5, 5, 5, 10)
  local bytes = FG.bundleBytes(W.reg)
  expectEq(FG.setAggregateBudget(W.reg, bytes), true, "fixture: budget equal to the exact bytes")
  expectEq(FG.isOverAggregateBudget(W.reg), false, "at the budget is not over")
  expectEq(FG.setAggregateBudget(W.reg, bytes - 1), true, "fixture: one byte short")
  expectEq(FG.isOverAggregateBudget(W.reg), true, "one byte over is over")
  return true
end)

control("C-A-SCRATCH-CLONE-IS-BYTE-IDENTICAL-AND-INDEPENDENT", function()
  local W = newWorld()
  W.put("nitrogen", 5, 5, 5, 10)
  W.put("potassium", 5, 5, 5, 20)
  local clone = deepCopy(W.reg)
  expectEq(bundleKey(clone), bundleKey(W.reg), "the clone has the same bytes")
  expectEq(FG.bundleBytes(clone), FG.bundleBytes(W.reg), "and the same exact byte count")
  expect(clone.stores.nitrogen ~= W.reg.stores.nitrogen, "the clone has its own stores")
  local k0 = bundleKey(W.reg)
  expectEq(FG.setMembership(clone.stores.nitrogen, 9, 9, 5), true, "write the clone")
  expectEq(FG.set(clone.stores.nitrogen, 9, 9, 33, 5), true, "write the clone value")
  expectEq(bundleKey(W.reg), k0, "the original is untouched by writes to its clone")
  expect(bundleKey(clone) ~= k0, "and the clone changed")
  return true
end)

control("C-HOLD-FIXTURES-ARE-THE-REAL-HOLD-BITS", function()
  local W = newWorld()
  expectEq(FG.holdState(W.reg).held, false, "no hold on a fresh registry")
  W.reg.migration.reopened = true
  expectEq(FG.holdState(W.reg).migration, true, "the migration flag is the migration hold")
  expectEq(FG.holdState(W.reg).rollback, false, "and not the rollback hold")
  W.reg.sc.hold = (W.reg.sc.hold or 0) + 2
  expectEq(FG.holdState(W.reg).rollback, true, "the sidecar bit is the rollback hold")
  expectEq(FG.acknowledgeHold(W.reg, "migration"), true, "an operator acknowledges migration")
  expectEq(FG.holdState(W.reg).migration, false, "cleared")
  expectEq(FG.holdState(W.reg).rollback, true, "rollback untouched")
  expectEq(FG.acknowledgeHold(W.reg, "rollback"), true, "an operator acknowledges rollback")
  expectEq(FG.holdState(W.reg).held, false, "cleared")
  return true
end)

control("C-AN-AUTOSAVE-BUMPS-THE-GENERATION-AND-KEEPS-THE-STORES", function()
  local W = newWorld()
  W.put("nitrogen", 5, 5, 5, 10)
  if W.reg.sc.committed ~= true then expectEq(FG.commitBundle(W.reg), true, "fixture: seal") end
  local ids = storeIds(W.reg)
  local g0 = W.reg.sc.generation
  expectEq(FG.beginBundle(W.reg), true, "begin")
  expectEq(FG.commitBundle(W.reg), true, "commit")
  expectEq(W.reg.sc.generation, g0 + 1, "the generation moved")
  expect(sameStores(W.reg, ids), "the store objects are the same")
  expectEq(FG.holdState(W.reg).held, false, "no hold")
  return true
end)

control("C-MEMBERSHIP-VERSIONS-MOVE-AS-THE-CAS-DESIGN-ASSUMES", function()
  local W = newWorld()
  local s = W.reg.stores.nitrogen
  local mv, mg, perm = FG.membershipVersion(W.reg.sc), FG.membershipGeneration(W.reg.sc), FG.permissionRevision(W.reg)
  expectEq(FG.setMembership(s, 7, 7, 5), true, "a fresh owner")
  expectEq(FG.membershipVersion(W.reg.sc), mv, "a fresh owner does not bump the membership version")
  expect(FG.membershipGeneration(W.reg.sc) > mg, "it bumps the membership generation")
  local mg2 = FG.membershipGeneration(W.reg.sc)
  expectEq(FG.setMembership(s, 7, 7, 5), true, "the same owner again")
  expectEq(FG.membershipGeneration(W.reg.sc), mg2, "is a no-op")
  expectEq(FG.setMembership(s, 7, 7, 6), true, "a changed owner")
  expect(FG.membershipVersion(W.reg.sc) > mv, "bumps the membership version")
  FG.notePermissionChange(W.reg, 5)
  expect(FG.permissionRevision(W.reg) > perm, "a permission change bumps the permission revision")
  return true
end)

-- =============================================================================================
-- THE FAULT MAP: each fault is wrong in exactly one named way, and each must be refused by the
-- rows that name it. A designated row that PASSES against its fault is a bar that cannot see that
-- failure, which is the vacuous-pass shape.
-- =============================================================================================
-- One native WorkArea is one swept parallelogram. A section index is only an optional physical
-- grouping key; overlapping areas do not cause a second physical debit or a second cell write.
row("R5-WORKAREA-SECTION-IS-OPTIONAL-GROUPING", function(api)
  local function check(areas, expected, label)
    local W = newWorld()
    for gx = 100, 103 do W.put("nitrogen", gx, 200, 5, 20) end
    local req = W.req({ workAreas = areas(W) })
    local h, d = begin2(api, W, req)
    expectEq(#d.workAreas, expected.areas, label .. ": one record per WorkArea")
    expectEq(#d.cells, expected.cells, label .. ": canonical distinct cells")
    local r = settleOf(api, W, h, req, 12)
    expectEq(r.state, "settled", label .. ": settled")
    conserve(r, label)
    expectNear(r.soilCredit, 12, label .. ": one physical debit credited once")
    return r
  end
  local disjoint = function(W) return {
    W.rect("WA-A", 100, 200, 100, 200, { sectionIndex = 1 }),
    W.rect("WA-B", 102, 200, 102, 200, { sectionIndex = 1 }),
  } end
  local r = check(disjoint, { areas = 2, cells = 2 }, "disjoint same-section areas")
  expectEq(r.workAreas[1].sectionIndex, 1, "physical index is preserved")
  local overlap = function(W) return {
    W.rect("WA-A", 100, 200, 101, 200, { sectionIndex = 2 }),
    W.rect("WA-B", 101, 200, 102, 200, { sectionIndex = 2 }),
  } end
  check(overlap, { areas = 2, cells = 3 }, "overlapping same-section areas")
  check(function(W) return { W.rect("WA-U", 100, 200, 100, 200) } end,
    { areas = 1, cells = 1 }, "unindexed work area")
  check(function(W) return { W.rect("WA-A", 100, 200, 100, 200, { sectionIndex = 1 }),
    W.rect("WA-B", 102, 200, 102, 200, { sectionIndex = 2 }) } end,
    { areas = 2, cells = 2 }, "distinct physical sections")
  local W = newWorld()
  for gx = 100, 102 do W.put("nitrogen", gx, 200, 5, 20) end
  local req = W.req({ workAreas = {
    W.rect("WA-A", 100, 200, 100, 200, { sectionIndex = 3 }),
    W.rect("WA-B", 102, 200, 102, 200, { sectionIndex = 3, actuated = false }),
  } })
  local h, d = begin2(api, W, req)
  expectEq(d.workAreas[2].actuated, false, "inactive WorkArea stays inactive in an active section")
  local settled = settleOf(api, W, h, req, 12)
  expectNear(mustCell(settled, "WA-A", 100, 200).litres, 12, "active area receives all measured litres")
  expectEq(W.get("nitrogen", 102, 200), 20, "inactive area is untouched")
  conserve(settled, "inactive area")
  local W1 = newWorld()
  local W2 = newWorld()
  for _, v in ipairs({ W1, W2 }) do for gx = 100, 102 do v.put("nitrogen", gx, 200, 5, 20) end end
  local a = disjoint(W1)
  local b = disjoint(W2)
  local req1 = W1.req({ seq = 77, workAreas = a })
  local req2 = W2.req({ seq = 77, workAreas = { b[2], b[1] } })
  local h1 = begin2(api, W1, req1)
  local h2 = begin2(api, W2, req2)
  local s1 = settleOf(api, W1, h1, req1, 12)
  local s2 = settleOf(api, W2, h2, req2, 12)
  if api == SoilApplicationReceipt then
    expect(s1.evidence.ref ~= s2.evidence.ref,
      "independent cycles keep distinct private source receipts")
    s1.evidence.ref, s2.evidence.ref = nil, nil
  end
  expect(deepEq(s1, s2), "reordered WorkAreas produce the same receipt")
  return true
end)

row("R10-LIVE-PUBLISH-FAILURES-ROLL-BACK-EXACTLY", function(api, S)
  local apply = need(S, "applyBatch")
  local ops = fullOps()
  for at = 0, #ops + 1 do
    local W = newWorld()
    local was = batchState(W)
    local oldHold = W.reg.sc.hold
    local ok, code = apply(W.reg, ops, { faultAtLiveOp = at })
    expectEq(ok, nil, "live publish fault " .. at .. " must refuse")
    expectEq(code, "ROLLBACK_HOLD", "live publish fault " .. at .. " reason")
    expect(sameStores(W.reg, was.ids), "live fault " .. at .. ": store identities restored")
    expectEq(FG.holdState(W.reg).rollback, true, "live fault " .. at .. ": sticky rollback hold")
    local heldMask = W.reg.sc.hold
    W.reg.sc.hold = oldHold
    expectEq(bundleKey(W.reg), was.key, "live fault " .. at .. ": exact prior serialized data bytes")
    W.reg.sc.hold = heldMask
    expectEq(FG.permissionRevision(W.reg), was.perm, "live fault " .. at .. ": permission unchanged")
  end
  if S == FG then
    local identityWorld = newWorld()
    identityWorld.put("nitrogen", 100, 200, 5, 20)
    local tx, tz = FG.tileOf(100, 200)
    local idx = tz * 4096 + tx
    local oldOwnerTile = identityWorld.reg.sc.owners[idx]
    local oldOwnerValues = oldOwnerTile.values
    local oldValueTile = identityWorld.reg.stores.nitrogen.tiles[idx]
    local oldValueValues = oldValueTile.values
    local oldAgg = identityWorld.reg.agg
    local beforeIdentity = batchState(identityWorld)
    local identityOk, identityCode = apply(identityWorld.reg,
      { mop(100, 200, 6), vop("nitrogen", 100, 200, 21, 6) }, { faultAtLiveOp = 2 })
    expectEq(identityOk, nil, "a mutated existing owner/value tile rolls back")
    expectEq(identityCode, "ROLLBACK_HOLD", "the existing-tile rollback names the hold")
    expectEq(identityWorld.reg.agg, oldAgg, "rollback keeps aggregate object identity")
    expectEq(identityWorld.reg.sc.owners[idx], oldOwnerTile, "rollback keeps the owner tile object")
    expectEq(oldOwnerTile.values, oldOwnerValues, "rollback keeps the owner values table")
    expectEq(identityWorld.reg.stores.nitrogen.tiles[idx], oldValueTile, "rollback keeps the value tile object")
    expectEq(oldValueTile.values, oldValueValues, "rollback keeps the value table")
    local heldIdentity = identityWorld.reg.sc.hold
    identityWorld.reg.sc.hold = 0
    expectEq(bundleKey(identityWorld.reg), beforeIdentity.key, "existing-tile rollback restores exact bytes")
    identityWorld.reg.sc.hold = heldIdentity
    local swapWorld = newWorld()
    local priorAgg = swapWorld.reg.agg
    local priorStore = swapWorld.reg.stores.nitrogen
    local originalSet = FG.setMembership
    FG.setMembership = function(store, ...)
      if store.sc == swapWorld.reg.sc then
        swapWorld.reg.agg = { budget = priorAgg.budget }
        swapWorld.reg.stores.nitrogen = { layer = "nitrogen" }
        error("injected aggregate/store swap during publication", 0)
      end
      return originalSet(store, ...)
    end
    local swapRan, swapOk, swapCode = pcall(apply, swapWorld.reg, ops)
    FG.setMembership = originalSet
    expectEq(swapRan, true, "a swapped aggregate/store fault is contained")
    expectEq(swapOk, nil, "a swapped aggregate/store refuses")
    expectEq(swapCode, "ROLLBACK_HOLD", "a swapped aggregate/store holds")
    expectEq(swapWorld.reg.agg, priorAgg, "the aggregate identity is restored after a swap")
    expectEq(swapWorld.reg.stores.nitrogen, priorStore, "the store identity is restored after a swap")
    local stagedWorld = newWorld()
    local stagedWas = batchState(stagedWorld)
    local originalMeasure = FG.measurePackedRecords
    FG.measurePackedRecords = function(target, ...)
      if target == stagedWorld.reg then error("injected preflight byte-base exception", 0) end
      return originalMeasure(target, ...)
    end
    local stagedRan, stagedOk, stagedCode = pcall(apply, stagedWorld.reg, ops)
    FG.measurePackedRecords = originalMeasure
    expectEq(stagedRan, true, "preflight byte-base exception stays inside applyBatch")
    expectEq(stagedOk, nil, "preflight byte-base exception refuses")
    expectEq(stagedCode, "BATCH_REFUSED", "preflight byte-base exception is not a rollback")
    expectBatchUnchanged(stagedWorld, stagedWas, "preflight byte-base exception")
    local retryOk = apply(stagedWorld.reg, ops)
    expectEq(retryOk, true, "a preflight exception releases the per-registry token")
    local measureWorld = newWorld()
    local originalTileBytes = FG.tileBytes
    local measureNestedOk, measureNestedCode, measureNestedDetail, measured
    FG.tileBytes = function(...)
      if not measured then
        measured = true
        measureNestedOk, measureNestedCode, measureNestedDetail = apply(measureWorld.reg, ops)
      end
      return originalTileBytes(...)
    end
    local measureOuterRan, measureOuterOk = pcall(apply, measureWorld.reg, ops)
    FG.tileBytes = originalTileBytes
    expectEq(measureOuterRan, true, "outer batch survives a nested byte-delta probe")
    expectEq(measureOuterOk, true, "outer batch commits after staged byte-delta probe")
    expectEq(measureNestedOk, nil, "nested byte-delta batch cannot publish")
    expectEq(measureNestedCode, "BATCH_REFUSED", "nested byte-delta batch refuses")
    expectEq(measureNestedDetail, "REENTRANT", "nested byte-delta batch names reentry")
    local nestedWorld = newWorld()
    local nestedWas = batchState(nestedWorld)
    local originalSet = FG.setMembership
    local nestedOk, nestedCode, nestedDetail, attempted
    FG.setMembership = function(store, ...)
      if store.sc ~= nestedWorld.reg.sc and not attempted then
        attempted = true
        nestedOk, nestedCode, nestedDetail = apply(nestedWorld.reg, ops)
      end
      return originalSet(store, ...)
    end
    local outerRan, outerOk = pcall(apply, nestedWorld.reg, ops)
    FG.setMembership = originalSet
    expectEq(outerRan, true, "outer batch survives nested staging probe")
    expectEq(outerOk, true, "outer batch still commits")
    expectEq(nestedOk, nil, "nested batch cannot commit during staging")
    expectEq(nestedCode, "BATCH_REFUSED", "nested batch is refused")
    expectEq(nestedDetail, "REENTRANT", "nested batch names reentry")
    expectEq(nestedWas.hold.rollback, false, "fixture began without rollback hold")
    expectEq(FG.holdState(nestedWorld.reg).rollback, false, "nested refusal creates no hold")
    local W = newWorld()
    local was = batchState(W)
    local original = FG.setMembership
    FG.setMembership = function(store, ...)
      if store.sc == W.reg.sc then error("injected live replay exception", 0) end
      return original(store, ...)
    end
    local ran, ok, code = pcall(apply, W.reg, ops)
    FG.setMembership = original
    expectEq(ran, true, "a live replay exception is contained")
    expectEq(ok, nil, "a live replay exception refuses publication")
    expectEq(code, "ROLLBACK_HOLD", "a live replay exception raises the hold")
    expect(sameStores(W.reg, was.ids), "exception: all live object identities remain")
    local heldMask = W.reg.sc.hold
    W.reg.sc.hold = 0
    expectEq(bundleKey(W.reg), was.key, "exception: exact prior serialized data bytes")
    W.reg.sc.hold = heldMask
    expectEq(FG.holdState(W.reg).rollback, true, "exception: sticky rollback hold")
    expectEq(FG.acknowledgeHold(W.reg, "rollback"), true, "fixture: acknowledge failure hold")
    local afterFailureOk = apply(W.reg, ops)
    expectEq(afterFailureOk, true, "a live exception releases the per-registry token")
  end
  return true
end)

row("R10-DEBIT-PRECEDES-FAILED-PUBLICATION", function(api)
  local W, req = pairWorld()
  local h = begin2(api, W, req)
  local before = bundleKey(W.reg)
  W.ctx.injectCommitFaultAt = 1
  local r = settleOf(api, W, h, req, 10)
  expectHeld(r, "ROLLBACK_HOLD", 10)
  expectEq(FG.holdState(W.reg).rollback, true, "store hold is sticky")
  local heldMask = W.reg.sc.hold
  W.reg.sc.hold = 0
  expectEq(bundleKey(W.reg), before, "failed publication leaves no data write")
  W.reg.sc.hold = heldMask
  local twice, code = attemptSettle(api, W, h, req, 10)
  refused(api, twice, code, "ALREADY_SETTLED", "a second settle cannot replay debit")
  local reopened, reopenCode = need(api, "open")(W.reg, req, W.ctx)
  refused(api, reopened, reopenCode, "DUPLICATE_CYCLE", "a second open cannot replay debit")
  return true
end)

row("R5-WORKAREA-ADMISSION-IS-SAME-CYCLE-PER-AREA", function(api)
  local W = newWorld()
  for gx = 100, 103 do W.put("nitrogen", gx, 200, 5, 20) end
  -- onStart sees four configured WorkAreas. Only the first reaches the server's
  -- per-area processing callback; three adjacent areas fail distinct native gates.
  local areas = {
    W.rect("WA-1", 100, 200, 100, 200, { sectionIndex = 1 }),
    W.rect("WA-2", 101, 200, 101, 200, { sectionIndex = 2 }),
    W.rect("WA-3", 102, 200, 102, 200, { sectionIndex = 3 }),
    W.rect("WA-4", 103, 200, 103, 200),
  }
  local req = W.req({ vehicle = "vehicle-42", seq = 900, workAreas = areas })
  local admission = W.ctx.admissions["vehicle-42\0" .. 900]
  local ids = {}
  for i, area in ipairs(req.workAreas) do
    ids[i] = area.id
    expectEq(area.id, "vehicle-42:" .. area.nativeIndex, "id comes from vehicle and native WorkArea.index")
    expectEq(area.actuated, nil, "request carries no caller actuation boolean")
  end
  admission.phase = "started"
  local premature, prematureCode = need(api, "open")(W.reg, req, W.ctx)
  refused(api, premature, prematureCode, "BAD_REQUEST", "onStart snapshot is not an admission receipt")
  admission.phase = "prepared"
  admission.prepared = { [ids[1]] = {
    workArea = W.vehicle.spec_workArea.workAreas[req.workAreas[1].nativeIndex] } }
  admission.processed = { [ids[1]] = { sweep = deepCopy(req.workAreas[1].sweep) } }
  admission.excluded = { [ids[2]] = "SECTION_OFF", [ids[3]] = "OWNERSHIP_REFUSED",
    [ids[4]] = "SPRAY_TYPE_REFUSED" }
  for i = 2, 4 do
    local swapped = deepCopy(req)
    swapped.workAreas[1].sweep = deepCopy(req.workAreas[i].sweep)
    local badSweep, sweepCode = need(api, "open")(W.reg, swapped, W.ctx)
    refused(api, badSweep, sweepCode, "BAD_REQUEST",
      "processed WorkArea cannot borrow " .. admission.excluded[ids[i]] .. " neighbour geometry")
  end
  local forged = deepCopy(req)
  forged.workAreas[2].actuated = true
  local bad, badCode = need(api, "open")(W.reg, forged, W.ctx)
  refused(api, bad, badCode, "BAD_REQUEST", "caller boolean cannot admit a denied area")
  local h, d = begin2(api, W, req)
  for i = 1, 4 do
    expectEq(d.workAreas[i].actuated, i == 1, "per-area admission " .. i)
    expectEq(d.workAreas[i].id, ids[i], "stable native identity " .. i)
  end
  expectEq(#d.cells, 1, "only the processed WorkArea contributes geometry")
  local r = settleOf(api, W, h, req, 12)
  expectEq(r.state, "settled", "one end-cycle debit settles")
  expectNear(mustCell(r, ids[1], 100, 200).litres, 12, "all debit lands on the admitted area")
  for gx = 101, 103 do expectEq(W.get("nitrogen", gx, 200), 20, "filtered area stays untouched") end
  conserve(r, "same-cycle per-area admission")
  return true
end)

row("R5-WORKAREA-PROCESSING-SWEEP-OUTRANKS-ONSTART", function(api)
  local W = newWorld()
  W.put("nitrogen", 100, 200, 5, 20)
  W.put("nitrogen", 101, 200, 5, 20)
  local onStart = W.rect("WA-MOVE", 100, 200, 100, 200)
  local processed = W.rect("WA-MOVE", 101, 200, 101, 200)
  local req = W.req({ vehicle = "vehicle-moving", seq = 901, workAreas = { processed } })
  local admission = W.ctx.admissions["vehicle-moving\0" .. 901]
  local id = req.workAreas[1].id
  admission.earlySweeps[id] = deepCopy(onStart.sweep)
  expect(not same(admission.earlySweeps[id], admission.processed[id].sweep),
    "fixture: onStart and processing-time node positions differ")
  local h, d = begin2(api, W, req)
  expectEq(#d.cells, 1, "only one processed cell is swept")
  expectEq(d.cells[1].gx, 101, "the live processing callback sweep wins")
  local r = settleOf(api, W, h, req, 10)
  expectEq(r.state, "settled", "moved area settles")
  expectEq(W.get("nitrogen", 100, 200), 20, "onStart cell is untouched")
  expect(W.get("nitrogen", 101, 200) > 20, "processing-time cell receives Soil credit")
  conserve(r, "moved processing sweep")
  return true
end)

local FAULTS = {
  { "admissionGeometrySwap", { "R5-WORKAREA-ADMISSION-IS-SAME-CYCLE-PER-AREA" } },
  { "earlySweepGeometry", { "R5-WORKAREA-PROCESSING-SWEEP-OUTRANKS-ONSTART" } },
  { "earlySnapshot", { "R5-WORKAREA-ADMISSION-IS-SAME-CYCLE-PER-AREA" } },
  { "sectionDedup", { "R5-WORKAREA-SECTION-IS-OPTIONAL-GROUPING" } },
  { "sectionUnindexedRefused", { "R5-WORKAREA-SECTION-IS-OPTIONAL-GROUPING" } },
  { "sectionForcesActive", { "R5-WORKAREA-SECTION-IS-OPTIONAL-GROUPING" } },
  { "liveReplay", { "R10-LIVE-PUBLISH-FAILURES-ROLL-BACK-EXACTLY" } },
  { "batchAggSwap", { "R10-LIVE-PUBLISH-FAILURES-ROLL-BACK-EXACTLY" } },
  { "noRollbackHold", { "R10-LIVE-PUBLISH-FAILURES-ROLL-BACK-EXACTLY" } },
  { "debitAfterBatch", { "R10-DEBIT-PRECEDES-FAILED-PUBLICATION" } },
  { "firstCell", { "R1-OPPOSING-SAME-TILE", "R1-OPPOSING-ACROSS-TILE-EDGE", "R1-OPPOSING-MIRRORED",
    "R1-OPPOSING-MIRRORED-ACROSS-EDGE", "R1-OPPOSING-ABOVE-TARGET", "R1-TWO-WORKAREAS-ONE-CELL-EACH" } },
  { "equalShares", { "R1-SHARE-IS-BY-SWEPT-AREA" } },
  { "deficitWeights", { "R1-SHARE-IS-NOT-THE-DEFICIT" } },
  { "closeValve", { "R1-OPPOSING-SAME-TILE" } },
  { "valveFields", { "R1-CREDIT-IS-NOT-A-VALVE" } },
  { "ignoreActuated", { "R1-UNACTUATED-WORKAREA-GETS-NO-LITRES" } },
  { "inheritValue", { "R4-UNKNOWN-VALUE-NOT-INHERITED" } },
  { "dupCells", { "R5-WORKAREAS-OVERLAP-ONE-CELL-ONE-ENTRY" } },
  { "gapJoined", { "R5-MULTIPOLYGON-GAP" } },
  { "cropFirst", { "R5-PER-CELL-CROP" } },
  { "forceSpendClosed", { "R1-ALL-KNOWN-NO-NEED-CLOSES", "D2-ALL-KNOWN-NO-NEED-CLOSES-ZERO-DEBIT" } },
  { "ignoreUnknown", { "D2-MIXED-UNKNOWN-INDIVISIBLE-SECTION-CLOSES" } },
  { "ignorePartialClassification", { "D2-COMMANDED-SHORT-SUPPLY-IS-EXPLICIT" } },
  { "trustClientPartialReceipt", { "D2-COMMANDED-SHORT-SUPPLY-IS-EXPLICIT" } },
  { "ignoreCommandUnitSet", { "D2-EQUAL-TOTAL-UNIT-SWAP-AND-SET-IDENTITY-HOLD" } },
  { "clientField", { "R2-CLIENT-FIELD" } },
  { "measuredClient", { "R2-MEASURED-CLIENT-KEYS" } },
  { "tableDrift", { "R3-TABLE" } },
  { "rejectRegisters", { "R3-REJECT-LEAVES-NO-STATE" } },
  { "zeroUnknown", { "R4-ZERO-IS-MEASURED" } },
  { "derivedAsMeasured", { "R4-DERIVED-BASELINE-IS-UNKNOWN" } },
  { "effectUnknownZero", { "R4-EVERY-EFFECT-LAYER-MUST-BE-KNOWN" } },
  { "offMapResolved", { "R5-OFF-MAP" } },
  { "permFirst", { "R5-PRECEDENCE" } },
  { "centreSample", { "R5-SWEEP-ENUMERATES-CELLS", "R5-SWEEP-OBLIQUE-AREAS-ARE-EXACT", "R5-SWEEP-STRADDLE-AND-GRAZE" } },
  { "dropAtTarget", { "R7-ONLY-LANDED-WRITTEN", "D2-ACTUAL-LANDING-AFFECTS-AT-TARGET-SQUARE" } },
  { "ignoreCommandMismatch", { "D2-OPEN-PLUS-CLOSED-UNEXPECTED-DEBIT-HOLDS" } },
  { "decideRecompute", { "R7-NOT-DECIDED-AND-IDEMPOTENT" } },
  { "dupAllowed", { "R7-DUPLICATE-CYCLE", "R12-STORE-REPLACEMENT-DEBIT-NEVER-REPLAYED" } },
  { "zeroLitresWrites", { "R7-ZERO-LITRES" } },
  { "lossyReceipt", { "R7-RECEIPT-TIES-ALL" } },
  { "barrierOpen", { "R9-BARRIER" } },
  { "clientAccepted", { "R2-NOT-SERVER" } },
  { "clientRate", { "R2-CLIENT-DECISION-KEYS" } },
  { "openSchema", { "R2-CLOSED-SCHEMA", "R4-NO-FALLBACK-KEYS", "R6-DOMAIN-IS-SERVER-ONLY" } },
  { "limitsIgnored", { "R2-LIMITS" } },
  { "layerUnchecked", { "R4-NO-ZONE-OR-SCALAR-LAYER", "R8-1175-NATIVE-MAP-IS-NOT-A-LAYER" } },
  { "parcelAsField", { "R5-PARCEL-ONLY-IS-NOT-FIELD" } },
  { "resolverFirst", { "R5-STORED-MEMBERSHIP-TRUSTED" } },
  { "ignoreEpoch", { "R5-RESOLVER-EPOCH-HOLDS" } },
  { "ignorePerm", { "R5-SALE-HOLDS" } },
  { "ignoreMv", { "R5-PLOUGH-HOLDS" } },
  { "noRange", { "R6-UNVALIDATED-REFUSED", "R6-STORED-OUT-OF-RANGE" } },
  { "denseRange", { "R6-DOMAIN-IS-NOT-DENSE" } },
  { "lenientProbe", { "R6-PROBES" } },
  { "cacheDomain", { "R6-REVALIDATE-NARROWS" } },
  { "writeOnDecide", { "R7-DECIDE-IS-READ-ONLY" } },
  { "touchOtherLayers", { "R7-ONLY-EFFECT-LAYERS" } },
  { "sharedView", { "R7-VIEW-IS-COPY" } },
  { "aliasRequest", { "R7-VIEW-IS-COPY" } },
  { "forgeable", { "R7-HANDLE-OPAQUE" } },
  { "requestOrder", { "R7-ORDER-INDEPENDENT" } },
  { "settleTwice", { "R7-SETTLE-TWICE", "R12-STORE-REPLACEMENT-DEBIT-NEVER-REPLAYED" } },
  { "perCellWrites", { "R7-ALL-OR-NONE-OWNER-BUDGET" } },
  { "codeCollapse", { "R3-DISTINCT-WITHHOLDS" } },
  { "noClamp", { "R7-LAYER-CLAMPS-AT-BOUNDS", "R7-LAYER-DOMAIN-PER-CARRIER", "R7-LAYER-OVERFLOW-AND-NONFINITE" } },
  { "clampOnly", { "R7-LAYER-QUANTISES", "R7-LAYER-DOMAIN-PER-CARRIER" } },
  { "nonFinite", { "R7-LAYER-OVERFLOW-AND-NONFINITE" } },
  { "doubleDebit", { "R8-1154-NATIVE-DEBIT-ONCE" } },
  { "allowSoilWhileNative", { "R8-1154-NATIVE-DEBIT-ONCE" } },
  { "noSoilDebit", { "R8-1154-SOIL-DEBIT-ONCE" } },
  { "gTimeKey", { "R8-1174-ONE-CYCLE-KEY" } },
  { "gTimeIdentity", { "R8-1174-WRONG-CYCLE-RECEIPT" } },
  { "ignoreCycle", { "R8-1174-WRONG-CYCLE-RECEIPT" } },
  { "nativeCreditTouch", { "R8-1175-NATIVE-CREDIT-PASSTHROUGH" } },
  { "overCredit", { "R8-1175-NATIVE-CREDIT-PASSTHROUGH" } },
  { "nativeActiveEnough", { "R8-Q13-ACTIVE-IS-NOT-DEBIT-EVIDENCE" } },
  { "writeOnHold", { "R9-MIGRATION-HOLD", "R12-ROLLBACK-HOLD" } },
  { "ignoreMigration", { "R9-MIGRATION-HOLD", "R5-PRECEDENCE" } },
  { "ignoreRollback", { "R12-ROLLBACK-HOLD" } },
  { "ackHold", { "R9-MIGRATION-HOLD", "R12-ROLLBACK-HOLD", "R9-NEVER-CALLS-D-E-API" } },
  { "cacheStores", { "R9-LOADBUNDLE-REPLACES-STORES", "R12-STORE-REPLACEMENT-DEBIT-NEVER-REPLAYED" } },
  { "generationHolds", { "R12-AUTOSAVE-DOES-NOT-HOLD" } },
  { "callsLoad", { "R9-NEVER-CALLS-D-E-API" } },
  { "batchNoStage", { "R10-LATER-LAYER-FAILURE-LEAVES-NOTHING", "R10-MEMBERSHIP-AND-VALUE-FAILURE-LEAVES-NOTHING" } },
  { "batchNoBytes", { "R10-EXACT-AGGREGATE-BYTE-BOUNDARY" } },
  { "batchNoDuplicate", { "R10-OPS-ARE-VALIDATED" } },
  { "batchNoConflict", { "R10-OPS-ARE-VALIDATED" } },
  { "batchNoCanon", { "R10-BATCH-COMMITS-MEMBERSHIP-AND-ALL-LAYERS" } },
  { "batchUsesLoad", { "R10-NEVER-USES-SAVE-MACHINERY" } },
  { "casTreatedOnly", { "R11-SKIPPED-CELL-MOVES-INTO-TARGET", "R11-OWNER-APPEARS-ON-A-SKIPPED-CELL" } },
  { "casNoCrop", { "R11-CROP-OR-GROWTH-CHANGE" } },
  { "casOwnerOnly", { "R11-RESOLVER-ANSWER-CHANGE", "R11-EFFECT-LAYER-CHANGE" } },
  { "ignoreCas", { "R11-TREATED-CELL-CHANGES-VALUE", "R11-SKIPPED-CELL-MOVES-INTO-TARGET" } },
  { "globalCounter", { "R11-TREATED-CELL-CHANGES-VALUE", "R11-UNRELATED-CHANGES-DO-NOT-HOLD" } },
}

-- =============================================================================================
-- THE RUNNER
-- =============================================================================================
for _, c in ipairs(CONTROLS) do
  local ok, res, msg = pcall(c.fn)
  if not ok then T.ok("2M-P2C-" .. c.id, false, tostring(res))
  else T.ok("2M-P2C-" .. c.id, res == true, msg) end
end

-- Direct store rows exercise the REAL policy-independent batch primitive even while the receipt
-- remains absent. Every other row is RED by named receipt absence until that module exists.
local STORE_ROWS = {
  ["R10-BATCH-COMMITS-MEMBERSHIP-AND-ALL-LAYERS"] = true,
  ["R10-LATER-LAYER-FAILURE-LEAVES-NOTHING"] = true,
  ["R10-MEMBERSHIP-AND-VALUE-FAILURE-LEAVES-NOTHING"] = true,
  ["R10-EXACT-AGGREGATE-BYTE-BOUNDARY"] = true,
  ["R10-OPS-ARE-VALIDATED"] = true,
  ["R10-NEVER-USES-SAVE-MACHINERY"] = true,
  ["R10-LIVE-PUBLISH-FAILURES-ROLL-BACK-EXACTLY"] = true,
}
for _, r in ipairs(ROWS) do
  local ok, res, why = pcall(function()
    local api = nil
    if not STORE_ROWS[r.id] then api = realApi() end
    return runRow(r, api, FG)
  end)
  if not ok then T.ok("2M-P2C-" .. r.id, false, tostring(res))
  else T.ok("2M-P2C-" .. r.id, res == true, why) end
end

-- The reference model: every row must be GREEN, or the bar asks for something the accepted store
-- cannot give, or a row is wrong.
for _, k in ipairs(sortedKeys(OBSERVED)) do OBSERVED[k] = nil end
for _, r in ipairs(ROWS) do
  local M = newModel(FG, {})
  local ok, why = runRow(r, M, M.store)
  T.ok("2M-P2C-MODEL-" .. r.id, ok == true, why)
end
local missing = {}
for _, code in ipairs(sortedKeys(SPEC)) do
  if not OBSERVED[code] then missing[#missing + 1] = code end
end
T.ok("2M-P2C-MODEL-REACHES-EVERY-REFUSAL-CODE", #missing == 0, "never observed: " .. table.concat(missing, ","))

-- The fault models. Pass iff EVERY designated row refuses the fault, and refuses it by a failed
-- expectation and not by a crash inside the model.
for _, f in ipairs(FAULTS) do
  local name, designated = f[1], f[2]
  local problems = {}
  for _, id in ipairs(designated) do
    local r = ROW_BY_ID[id]
    if r == nil then
      problems[#problems + 1] = "no such row " .. id
    else
      local M = newModel(FG, { [name] = true })
      local ok, why = runRow(r, M, M.store)
      if ok then
        problems[#problems + 1] = id .. " PASSED against the fault"
      elseif string.find(why, "attempt to", 1, true) or string.find(why, "bad argument", 1, true) then
        problems[#problems + 1] = id .. " crashed the model: " .. why
      end
    end
  end
  T.ok("2M-P2C-FAULT-" .. name, #problems == 0, table.concat(problems, "; "))
end
