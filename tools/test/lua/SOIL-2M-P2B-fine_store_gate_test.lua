--!separate-load-scopes
-- 2 m Phase 2, slice B: the FINE-STORE RED GATE.
-- (GO-20261128-BRIAN-SOIL-2M-P2B-RED-GATE, against the ACCEPTED P2-A inventory at
-- 111abc0e07a7a03a67eba75c494842cb56ffa9eb, and RF-SOIL-2M-P2A-GEORGE-ADDENDUM-20261128-BRIAN
-- line 14 for the record-version rows. Corrected by HOLD-20261129-BRIAN-SOIL-2M-P2B-TRANSACTION-GATE,
-- RF-SOIL-2M-P2B-TRANSACTION-GATE-CORRECTION-20261129-BRIAN: groups A, T, E and N and the
-- fake controls F6 to F10 are that correction, and the byte wording of group B was tightened.)
--
-- WHAT THIS BAR IS. The contract for the new server store, written BEFORE the store exists. It
-- is RED on purpose and every red below is attributable to one cause: src/grid/SoilFineGrid.lua
-- does not exist yet, so the module is not on this bar's load line and is read presence-safely.
-- Greening creates the module AND wires it onto this load line in one reviewed commit, which is
-- the P2-A precedent (a --!load of a missing file does not abort this harness, it sets an error
-- and carries on, so a red here must be a NAMED FAIL and not a clean zero).
--
-- WHAT THIS BAR IS NOT. It does not implement the store, migrate a consumer, activate or retire
-- a path, or claim 2 m gameplay. It fixes the grid a later slice may move consumers onto.
--
-- THE FOUR THINGS IT HOLDS FIXED
--   1. The CARRIER. Exactly the rows the inventory's own predicate selects
--      (AuthorityDisposition.getsFineGridStore: kind "layer" AND disposition "fine-authority")
--      get one store each, and nothing else does. The per-cell record authority that also carries
--      fine-authority is NOT a carrier, because a rule keyed on disposition alone would sweep it in.
--   2. The ACTIVATION BARRIER, gate id 2M-P2CDE-ACTIVATION. The six at-cutover retirements stay
--      LIVE, none is flipped to done, and the new store has no consumer. B may add the store with
--      no live consumer; a consumer cutover waits for D and E in the same reconciled tree. The
--      source half of that (no src file other than the module names the store) is in
--      tools/test/p2b-store-gate.mjs, because an in-bar text search is unavailable under fengari.
--   3. The RECORD VERSION. The store's record version moves g3 to g4. A valid top-level g3 record
--      was never shipped to players, so it is REFUSED BY NAME before any store is touched, never
--      rewritten, and the discovery REOPENS migration instead of being read.
--   4. The MEMBERSHIP SIDECAR. Which field a 2 m cell belongs to is ONE registry-level packed
--      sidecar shared by all twenty layer stores: one version (mv), one generation (mg), persisted
--      once. Layer VALUES stay isolated per layer. A layer record binds to the sidecar's (mv, mg),
--      and a record with no binding or a different one is refused whole. invalidateMembershipAll is
--      ONE sidecar transition, not twenty. A cell's field-ID REASSIGNMENT (a geometry or membership
--      cause) is split from a farm BUYING or SELLING farmland, which changes a farmland's
--      permission and never a cell's field ID: that is a permission revision, and the owning farm
--      is never encoded per 2 m cell.
--
-- GROUPS
--   C  controls that PASS now (and must keep passing): the real registry is on the bench, the
--      carrier set recomputed independently, the barrier, the checksum oracle, and the auditors
--      shown to refuse crafted wrong inputs by name.
--   R  registry: the store set equals the carrier set exactly, data-driven, with each non-carrier
--      proven out after the registry is proven to exist.
--   S  one exact 2 m world-anchored store per carrier, independent of its siblings.
--   G  geometry at the standard, 8x and 16x map sizes from independent arithmetic.
--   M  the shared membership sidecar: one object, one version and generation, one atomic
--      invalidation, field-ID reassignment split from a farmland permission change, persisted once.
--   L  record version and legacy input: g3 refusal, nested g3, g4 round trip, public legacy
--      input distinguished from an unshipped g3, migration reopen, and the sidecar binding.
--   B  budget: a per-layer overrun and an aggregate overrun are each all-or-none and visible;
--      the accepted defaults are pinned; the byte figures are MEASURED REGRESSION TARGETS through
--      the store's own serialiser (not mathematical upper bounds), against the dense 8192 raster
--      as a CONTROL, not a capacity claim.
--   A  the aggregate serialised-budget invariant over EVERY byte-changing operation, exact edge,
--      one byte over, digit-boundary growth, previous-generation growth, candidate-bundle preflight,
--      and a historical refusal told apart from a currently over-budget state.
--   T  the bundle TRANSACTION: one sidecar and twenty layer records are begun, committed and
--      recovered as ONE unit, and a torn or mismatched previous refuses the whole operation.
--   E  the self-describing record ENCODING, the Lua 5.1 compatible packer (no string.pack),
--      every supported layer and membership width, and the analytic fixed-width tile cost.
--   N  normalised result shapes, the all-records g3 scan, and the persisted hold.
--   F  fake-API controls: each risky auditor is shown to refuse a bad implementation by name.
--
-- MEASUREMENT REGIME, STATED WITH THE FIGURES. This bar runs under fengari (Lua 5.3 in
-- JavaScript), not the engine's C Lua 5.1. Cell, tile and entry COUNTS and serialised BYTE
-- lengths are exact and regime independent. A HEAP figure is NOT obtainable here and no row
-- pretends to measure one; heap is deferred to native acceptance. Server ownership of a write
-- is a property of the call site, so it is not testable at this slice and is owed to slice E.
-- Per-cell byte figures are for the serialised sparse form only. The byte BOUND is the largest
-- serialised tile cost measured over the value and ID widths and coordinates the rows list, with
-- an analytic envelope fitted to the MAXIMUM and then checked on a held-out sample. That is a
-- MEASURED REGRESSION TARGET for those inputs under this serialiser: it is NOT a mathematical
-- upper bound, not an average and not a heap figure. The only analytic fixed-width figure this
-- bar claims is the store's exact FG.tileBytes, tested equal to the measured tile body (E8). Not
-- tested here, and owed to later gates: native heap, save time, join bytes, large-map runtime.
-- The Node gate (tools/test/p2b-store-gate.mjs) additionally scans the store SOURCE for any use of
-- string.pack, string.unpack, string.packsize or another Lua 5.3-only library member.
--
-- The load line is the P2-A one: the inventory and its registry are on the bench, the store is not.
--!load: tools/test/lua/SF-995-engine_model.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/maps/SoilValueMaps.lua, src/config/AuthorityDisposition.lua, src/grid/SoilFineGrid.lua

-- THE FS25 ENGINE RUNS LUA 5.1. It has no string.pack, string.unpack or string.packsize, and the
-- fengari harness (Lua 5.3) does. A store that quietly leans on them is green here and dead in the
-- game. For the whole of this bar they RAISE, every call is counted, and row 2M-P2B-E6 asserts the
-- count is zero at the end. The bar file runs in its own Lua state, so the stub cannot leak into
-- another bar. A module that captured string.pack in a local at LOAD time ran before this stub, so
-- the Node gate's source scan is what covers that form.
local PACK_ATTEMPTS = {}
local REAL_PACK_LIB = { pack = string.pack, unpack = string.unpack, packsize = string.packsize }
for _, libName in ipairs({ "pack", "unpack", "packsize" }) do
  string[libName] = function()
    PACK_ATTEMPTS[#PACK_ATTEMPTS + 1] = libName
    error("STRING_" .. libName:upper() .. "_UNAVAILABLE_ON_LUA_5_1", 2)
  end
end

local defs = SoilValueMaps and SoilValueMaps.LAYER_DEFS

-- T.ok takes a BOOLEAN. A row handed a function VALUE is truthy and passes without running its
-- body. chk runs the body and turns a raise into a FAIL carrying the error text, so a missing
-- module fails the row by name instead of aborting the bar.
local function chk(fn)
  local ok, res = pcall(fn)
  if not ok then return nil, "raised: " .. tostring(res) end
  return res == true, "returned " .. tostring(res)
end

-- Rows that audit a list of problems fail with the problems as the message.
local function noProblems(problems)
  if #problems > 0 then error(table.concat(problems, "; "), 0) end
  return true
end

-- The shared zone constant exactly as this file found it, read BEFORE any registry is built.
-- G4 compares against this and not against a reading taken at the row, because a store that
-- rewrites the constant while an earlier row builds its registry would otherwise hand G4 an
-- already-corrupted 'before' and the row would compare a corrupted value with itself.
local ZONE_CELL_AT_LOAD = (type(SoilConstants) == "table" and type(SoilConstants.ZONE) == "table")
  and SoilConstants.ZONE.CELL_SIZE or nil

-- Presence-safe access to the store. When the module is absent every row that needs it raises
-- ABSENT:<name>, so absence is a named FAIL and never a vacuous pass.
local function realApi()
  if type(SoilFineGrid) ~= "table" then
    error("ABSENT:SoilFineGrid (src/grid/SoilFineGrid.lua is not created yet)", 0)
  end
  return SoilFineGrid
end

local function need(api, name)
  local f = (type(api) == "table") and api[name] or nil
  if type(f) ~= "function" then error("ABSENT:" .. name, 0) end
  return f
end

local function sortedKeys(set)
  local out = {}
  for k in pairs(set) do out[#out + 1] = k end
  table.sort(out)
  return out
end

local function setOfList(list)
  local s = {}
  for _, v in ipairs(list) do s[v] = true end
  return s
end

local function setDiff(a, b)
  local out = {}
  for k in pairs(a) do if not b[k] then out[#out + 1] = k end end
  table.sort(out)
  return out
end

local function cloneRows(rows)
  local function deep(v)
    if type(v) ~= "table" then return v end
    local c = {}
    for k, x in pairs(v) do c[k] = deep(x) end
    return c
  end
  return deep(rows)
end

local function findRow(rows, name)
  for _, row in ipairs(rows) do if row.name == name then return row end end
  return nil
end

-- -- the carrier rule, recomputed INDEPENDENTLY of the inventory's own predicate -------------
local function carrierSetOf(rows)
  local s = {}
  for _, row in ipairs(rows) do
    if type(row) == "table" and row.kind == "layer" and row.disposition == "fine-authority" then
      s[row.name] = true
    end
  end
  return s
end

-- Two-way set audit, shared by the real rows and the crafted-wrong-set controls.
local function auditCarrierSet(actual, expected)
  local problems = {}
  local missing, extra = setDiff(expected, actual), setDiff(actual, expected)
  if #missing > 0 then problems[#problems + 1] = "missing carriers: " .. table.concat(missing, ",") end
  if #extra > 0 then problems[#problems + 1] = "not carriers but present: " .. table.concat(extra, ",") end
  return problems
end

local NON_CARRIERS = { "zoneData", "coverageClaims", "cd15", "fieldScalars",
  "nativeWeedMap", "nativeFruitMap", "nativeSprayMap", "nativeLimeMap" }

-- -- the six live at-cutover retirements the barrier protects --------------------------------
local BARRIER_GATE = "2M-P2CDE-ACTIVATION"
local SIX = {
  { id = "ZD-READPOINT-CELL",   owner = "zoneData" },
  { id = "ZD-NEIGHBOUR-CELL",   owner = "zoneData" },
  { id = "ZD-ESTABLISH-CELL",   owner = "zoneData" },
  { id = "CC-OVERLAP-DECISION", owner = "coverageClaims" },
  { id = "FSC-PEST-FALLBACK",   owner = "fieldScalars" },
  { id = "FSC-DISEASE-FALLBACK", owner = "fieldScalars" },
}
local DISPOSITION_PINS = { zoneData = "derived-view", coverageClaims = "derived-view",
  fieldScalars = "derived-view", cd15 = "fine-authority",
  nativeWeedMap = "native-authority", nativeFruitMap = "native-authority",
  nativeSprayMap = "native-authority", nativeLimeMap = "native-authority" }

-- Returns a list of named problems; empty means the barrier holds on these rows.
local function barrierProblems(rows, gateId)
  local problems = {}
  if gateId ~= BARRIER_GATE then
    problems[#problems + 1] = "cutover gate id is " .. tostring(gateId) .. ", not " .. BARRIER_GATE
  end
  local seen, total = {}, 0
  for _, row in ipairs(rows) do
    if type(row.retirements) == "table" then
      for _, ev in ipairs(row.retirements) do
        total = total + 1
        local id = type(ev) == "table" and ev.id or tostring(ev)
        seen[id] = seen[id] or {}
        seen[id][#seen[id] + 1] = { row = row.name, ev = ev }
      end
    end
  end
  for _, want in ipairs(SIX) do
    local hits = seen[want.id]
    if hits == nil then
      problems[#problems + 1] = want.id .. " is missing"
    elseif #hits ~= 1 then
      problems[#problems + 1] = want.id .. " appears " .. #hits .. " times"
    else
      local h = hits[1]
      if h.row ~= want.owner then
        problems[#problems + 1] = want.id .. " moved to row " .. tostring(h.row)
      end
      if type(h.ev) ~= "table" then
        problems[#problems + 1] = want.id .. " is not a structured retirement"
      else
        if h.ev.phase ~= "at-cutover" then
          problems[#problems + 1] = want.id .. " phase is " .. tostring(h.ev.phase) .. ", not at-cutover"
        end
        if h.ev.kind ~= "inline" then
          problems[#problems + 1] = want.id .. " kind is " .. tostring(h.ev.kind) .. ", not inline"
        end
        if h.ev.cutoverGate ~= BARRIER_GATE then
          problems[#problems + 1] = want.id .. " cutoverGate is " .. tostring(h.ev.cutoverGate)
        end
      end
    end
  end
  if total ~= #SIX then
    problems[#problems + 1] = "the inventory declares " .. total .. " retirements, not exactly " .. #SIX
  end
  for name, disp in pairs(DISPOSITION_PINS) do
    local row = findRow(rows, name)
    if row == nil then
      problems[#problems + 1] = "row " .. name .. " is missing"
    elseif row.disposition ~= disp then
      problems[#problems + 1] = name .. " disposition is " .. tostring(row.disposition) .. ", not " .. disp
    end
  end
  return problems
end

-- -- the gate's own checksum oracle, so a fixture can be sealed without the store -------------
-- Same arithmetic-only rolling hash the record format uses; pinned below against known answers.
local function oracleSum(s)
  local h = 2166136261
  for i = 1, #s do
    local hi = math.floor(h / 65536)
    local lo = h % 65536
    h = (((hi * 16777619) % 65536) * 65536 + lo * 16777619 + s:byte(i)) % 4294967296
  end
  return string.format("%04x%04x", math.floor(h / 65536), h % 65536)
end

-- -- green controls: these pass NOW and are what makes every red below mean something --------
T.ok("2M-P2B-C0 CONTROL the real registry and inventory are on the bench, so every carrier row "
  .. "below compares against real data and not against two empty tables", chk(function()
    if type(defs) ~= "table" or #defs < 20 then error("no SoilValueMaps.LAYER_DEFS registry", 0) end
    if type(AuthorityDisposition) ~= "table" or type(AuthorityDisposition.rows) ~= "table" then
      error("no AuthorityDisposition inventory", 0)
    end
    if #AuthorityDisposition.rows < 28 then
      error("the inventory has " .. #AuthorityDisposition.rows .. " rows, fewer than 28", 0)
    end
    for _, name in ipairs(NON_CARRIERS) do
      if findRow(AuthorityDisposition.rows, name) == nil then error("row " .. name .. " is absent", 0) end
    end
    return true
  end))

T.ok("2M-P2B-C1 CONTROL the carrier set recomputed independently of the inventory's predicate "
  .. "equals the registry's layer keys in BOTH directions, and the per-cell record authority is "
  .. "present as a fine-authority RECORD and excluded", chk(function()
    local rows = AuthorityDisposition.rows
    local cd15 = findRow(rows, "cd15")
    if cd15 == nil then error("cd15 row absent", 0) end
    if cd15.kind ~= "record" or cd15.disposition ~= "fine-authority" then
      error("cd15 is " .. tostring(cd15.kind) .. "/" .. tostring(cd15.disposition)
        .. ", not the record/fine-authority shape this rule excludes", 0)
    end
    local keys = {}
    for _, def in ipairs(defs) do keys[def.key] = true end
    local carriers = carrierSetOf(rows)
    if carriers.cd15 then error("cd15 is in the carrier set", 0) end
    local n = 0
    for _ in pairs(carriers) do n = n + 1 end
    if n ~= #defs then error("carrier count " .. n .. " ~= layer count " .. #defs, 0) end
    local problems = auditCarrierSet(carriers, keys)
    if #problems > 0 then error(table.concat(problems, "; "), 0) end
    -- and it agrees with the inventory's own predicate, so the rule has one meaning
    for _, row in ipairs(rows) do
      if (AuthorityDisposition.getsFineGridStore(row) == true) ~= (carriers[row.name] == true) then
        error("the predicate and the independent rule disagree on " .. tostring(row.name), 0)
      end
    end
    return true
  end))

T.ok("2M-P2B-C2 CONTROL the carrier-set auditor REFUSES crafted wrong sets by name: the "
  .. "per-cell record authority added, a layer dropped, a derived-view row added and a native "
  .. "map added are each refused for their own reason, and the right set passes", chk(function()
    local keys = {}
    for _, def in ipairs(defs) do keys[def.key] = true end
    local function variant(mutate)
      local s = {}
      for k in pairs(keys) do s[k] = true end
      mutate(s)
      return auditCarrierSet(s, keys)
    end
    local function has(problems, part)
      for _, p in ipairs(problems) do if p:find(part, 1, true) then return true end end
      return false
    end
    local dropped = defs[1].key
    return #variant(function() end) == 0
      and has(variant(function(s) s.cd15 = true end), "present: cd15")
      and has(variant(function(s) s[dropped] = nil end), "missing carriers: " .. dropped)
      and has(variant(function(s) s.zoneData = true end), "present: zoneData")
      and has(variant(function(s) s.nativeSprayMap = true end), "present: nativeSprayMap")
  end))

do
  local realRows = AuthorityDisposition and AuthorityDisposition.rows
  T.ok("2M-P2B-C3 CONTROL the C-D-E ACTIVATION BARRIER holds on the real inventory: gate id "
    .. BARRIER_GATE .. ", exactly the six named retirements, each live (at-cutover), inline and "
    .. "carrying that gate id, none flipped to done, and every authority keeps its disposition",
    chk(function()
      if type(realRows) ~= "table" then error("no inventory", 0) end
      return noProblems(barrierProblems(realRows, AuthorityDisposition.CUTOVER_GATE))
    end))

  T.ok("2M-P2B-C4 CONTROL the barrier auditor REFUSES a retirement flipped to done, one "
    .. "deleted, one re-gated, an extra one added, one re-kinded, a changed disposition and a "
    .. "wrong gate id, each naming the id, and passes the untouched rows", chk(function()
      if type(realRows) ~= "table" then error("no inventory", 0) end
      local function mutated(fn)
        local rows = cloneRows(realRows)
        fn(rows)
        return barrierProblems(rows, BARRIER_GATE)
      end
      local function has(problems, part)
        for _, p in ipairs(problems) do if p:find(part, 1, true) then return true end end
        return false
      end
      local function ret(rows, id)
        for _, row in ipairs(rows) do
          for i, ev in ipairs(row.retirements or {}) do
            if ev.id == id then return row, i, ev end
          end
        end
        error("fixture cannot find " .. id, 0)
      end
      if #mutated(function() end) ~= 0 then error("the untouched rows are refused", 0) end
      return has(mutated(function(r) local _, _, ev = ret(r, "ZD-READPOINT-CELL"); ev.phase = "done" end),
          "ZD-READPOINT-CELL phase is done")
        and has(mutated(function(r) local row, i = ret(r, "CC-OVERLAP-DECISION"); table.remove(row.retirements, i) end),
          "CC-OVERLAP-DECISION is missing")
        and has(mutated(function(r) local _, _, ev = ret(r, "FSC-PEST-FALLBACK"); ev.cutoverGate = "SOMETHING-ELSE" end),
          "FSC-PEST-FALLBACK cutoverGate is SOMETHING-ELSE")
        and has(mutated(function(r) local row = findRow(r, "zoneData")
            row.retirements[#row.retirements + 1] = { id = "ZD-EXTRA", kind = "inline", phase = "at-cutover",
              cutoverGate = BARRIER_GATE } end), "not exactly 6")
        and has(mutated(function(r) local _, _, ev = ret(r, "ZD-ESTABLISH-CELL"); ev.kind = "method" end),
          "ZD-ESTABLISH-CELL kind is method")
        and has(mutated(function(r) findRow(r, "cd15").disposition = "derived-view" end),
          "cd15 disposition is derived-view")
        and has(barrierProblems(realRows, "OTHER-GATE"), "cutover gate id is OTHER-GATE")
    end))
end

T.ok("2M-P2B-C5 CONTROL the gate's checksum oracle matches the record format's known answers "
  .. "(including the empty g4 header in each of its four spellings: standalone text, registry packed, packed without the binding and a text flavour with the binding), so a "
  .. "fixture sealed below is a genuine record and not a malformed one that would be refused for "
  .. "the wrong reason", chk(function()
    local want = {
      [""] = "811c9dc5", ["a"] = "050c5d80", ["g4|"] = "c9b08a4e", ["hello world"] = "57e873db",
      ["g4|soilFine2m:1;terrain=2048;cell=2;dim=1024;origin=CENTRED|ly=1:N|gen=1|cm=0|mv=1|eb=4000000|ob=1048576|rm=1|t=0|b=0|o=0|u=0|f=0|len=0|p=0|"] = "0e05c4fd",
      ["g4|soilFine2m:1;terrain=2048;cell=2;dim=1024;origin=CENTRED|ly=1:N|gen=1|cm=0|mv=1|mg=0|eb=4000000|ob=1048576|rm=1|t=0|b=0|o=0|u=0|f=0|len=0|p=0|"] = "d0cc762c",
      ["g4|soilFine2m:1;terrain=2048;cell=2;dim=1024;origin=CENTRED|ly=1:N|enc=packed|gen=1|cm=0|mv=1|mg=0|eb=4000000|ob=1048576|rm=1|t=0|b=0|o=0|u=0|f=0|len=0|p=0|"] = "94929acb",
      ["g4|soilFine2m:1;terrain=2048;cell=2;dim=1024;origin=CENTRED|ly=1:N|enc=packed|gen=1|cm=0|mv=1|eb=4000000|ob=1048576|rm=1|t=0|b=0|o=0|u=0|f=0|len=0|p=0|"] = "79cd02f2",
      ["g4|soilFine2m:1;terrain=2048;cell=2;dim=1024;origin=CENTRED|ly=1:N|enc=text|gen=1|cm=0|mv=1|mg=0|eb=4000000|ob=1048576|rm=1|t=0|b=0|o=0|u=0|f=0|len=0|p=0|"] = "7167829a",
    }
    for s, sum in pairs(want) do
      if oracleSum(s) ~= sum then error("oracle(" .. s:sub(1, 12) .. ") = " .. oracleSum(s) .. ", want " .. sum, 0) end
    end
    return true
  end))

-- -- fixtures that do not need the store: canonical dump, record splitter, hand sealer -------
-- A canonical dump of a value, keys sorted, so two states compare as strings. `skip` names
-- top-level keys left out (the fault and quarantine list, which a refusal is ALLOWED to add).
local function deepDump(v, skip, skipDeep)
  local seen, out = {}, {}
  local function put(x, top)
    local t = type(x)
    if t == "table" then
      if seen[x] then out[#out + 1] = "<cycle>"; return end
      seen[x] = true
      local keys = {}
      for k in pairs(x) do
        if not ((top and skip and skip[k]) or (skipDeep and skipDeep[k])) then keys[#keys + 1] = k end
      end
      table.sort(keys, function(a, b)
        local ta, tb = type(a), type(b)
        if ta ~= tb then return ta < tb end
        if ta == "number" or ta == "string" then return a < b end
        return tostring(a) < tostring(b)
      end)
      out[#out + 1] = "{"
      for _, k in ipairs(keys) do
        out[#out + 1] = type(k) .. ":" .. tostring(k) .. "="
        put(x[k], false)
        out[#out + 1] = ";"
      end
      out[#out + 1] = "}"
      seen[x] = nil
    elseif t == "string" then
      out[#out + 1] = string.format("%q", x)
    elseif t == "number" then
      out[#out + 1] = string.format("%.17g", x)
    else
      out[#out + 1] = t .. ":" .. tostring(x)
    end
  end
  put(v, true)
  return table.concat(out)
end

-- Split a record into prefix (through the bar before sum=), body, nested previous and sum.
local function splitRecord(blob)
  if type(blob) ~= "string" then return nil, "not a string" end
  local s, e, sum = blob:find("|sum=(%x%x%x%x%x%x%x%x)|")
  if not s then return nil, "no sum field" end
  local prefix = blob:sub(1, s)
  local rest = blob:sub(e + 1)
  local len = tonumber(prefix:match("|len=(%d+)|"))
  local plen = tonumber(prefix:match("|p=(%d+)|"))
  if not len or not plen then return nil, "no len or p field" end
  if #rest ~= len + plen then return nil, "declared lengths do not account for the bytes" end
  return { prefix = prefix, body = rest:sub(1, len), prev = rest:sub(len + 1), sum = sum }
end

local function reseal(parts)
  local rest = parts.body .. parts.prev
  return parts.prefix .. "sum=" .. oracleSum(parts.prefix .. rest) .. "|" .. rest
end

-- Re-version a record and RESEAL it, so it is a genuine record of that version and is refused
-- (if it is) for its version and not because the checksum no longer matches.
local function toVersion(blob, ver)
  local parts, why = splitRecord(blob)
  if not parts then error("fixture: " .. tostring(why), 0) end
  local prefix = parts.prefix:gsub("^g%d+|", ver .. "|", 1)
  return reseal({ prefix = prefix, body = parts.body, prev = parts.prev })
end

-- Re-version only the NESTED previous generation, then reseal the outer record around it.
local function nestedToVersion(blob, ver)
  local parts, why = splitRecord(blob)
  if not parts then error("fixture: " .. tostring(why), 0) end
  if parts.prev == "" then error("fixture: the record has no nested previous generation", 0) end
  local newPrev = toVersion(parts.prev, ver)
  local prefix = parts.prefix:gsub("|p=%d+|", "|p=" .. #newPrev .. "|", 1)
  return reseal({ prefix = prefix, body = parts.body, prev = newPrev })
end

local function headerField(blob, name)
  return type(blob) == "string" and blob:match("|" .. name .. "=([^|]*)|") or nil
end

local function versionOf(blob)
  return type(blob) == "string" and blob:match("^([^|]*)|") or nil
end

-- Change ONE prefix field of a genuine record and RESEAL it, so the result is a well-formed
-- record that differs from the original in that field only (and in its checksum). A record
-- refused afterwards is refused for that field and not for a broken seal.
local function withField(blob, name, value)
  local parts, why = splitRecord(blob)
  if not parts then error("fixture: " .. tostring(why), 0) end
  local prefix, n = parts.prefix:gsub("|" .. name .. "=[^|]*|", "|" .. name .. "=" .. tostring(value) .. "|", 1)
  if n ~= 1 then error("fixture: the record has no " .. name .. " field", 0) end
  return reseal({ prefix = prefix, body = parts.body, prev = parts.prev })
end

local function withoutField(blob, name)
  local parts, why = splitRecord(blob)
  if not parts then error("fixture: " .. tostring(why), 0) end
  local prefix, n = parts.prefix:gsub("|" .. name .. "=[^|]*|", "|", 1)
  if n ~= 1 then error("fixture: the record has no " .. name .. " field", 0) end
  return reseal({ prefix = prefix, body = parts.body, prev = parts.prev })
end

-- A hand-sealed LAYER record with no store involved at all. Defaults give the EMPTY g4 record for
-- terrain 2048 and layer N, bound to a fresh sidecar (mv=1, mg=0), whose checksum is a pinned
-- known answer (control C6). The header spelling is chosen by f.shape:
--   nil / "registry"  enc=packed AND mg=   the registry-bound shape this gate pins
--   "standalone"      neither              the Phase 1 text shape (f.omitMg is the same thing)
--   "encNoMg"         enc=packed, no mg=   a packed record with no binding
--   "mgNoEnc"         mg=, no enc=         a binding with no declared encoding
-- f.enc overrides the declared encoding text (default "packed").
local function buildRecord(f)
  f = f or {}
  local terrain = f.terrain or 2048
  local dim = terrain / 2
  local layer = f.layer or "N"
  local body, prev = f.body or "", f.prev or ""
  local rm = f.rm
  if rm == nil then rm = 1 end
  local shape = f.shape or (f.omitMg and "standalone") or "registry"
  local mg = (shape == "registry" or shape == "mgNoEnc") and string.format("mg=%d|", f.mg or 0) or ""
  local enc = (shape == "registry" or shape == "encNoMg") and ("enc=" .. (f.enc or "packed") .. "|") or ""
  local prefix = string.format(
    "%s|soilFine2m:1;terrain=%d;cell=2;dim=%d;origin=CENTRED|ly=%d:%s|%sgen=%d|cm=%d|mv=%d|%seb=%d|ob=%d|rm=%d|t=%d|b=%d|o=%d|u=%d|f=%d|len=%d|p=%d|",
    f.ver or "g4", terrain, dim, #layer, layer, enc, f.gen or 1, f.cm or 0, f.mv or 1, mg,
    f.eb or 4000000, f.ob or (dim * dim), rm,
    f.t or 0, f.b or 0, f.o or 0, f.u or 0, f.f or 0, #body, #prev)
  return reseal({ prefix = prefix, body = body, prev = prev })
end

T.ok("2M-P2B-C6 CONTROL the gate's own record builder reproduces the pinned known answers for "
  .. "the empty g4 layer record (bound to a fresh sidecar, and with the binding left out), splits "
  .. "back into the fields it was built from, withField and withoutField change exactly one field "
  .. "and reseal, and a re-versioned record is resealed to a checksum that matches its new bytes, "
  .. "so a fixture is a genuine record and cannot be refused for a broken seal", chk(function()
    local empty = buildRecord({})
    if headerField(empty, "sum") ~= "94929acb" then
      error("empty registry g4 record sum is " .. tostring(headerField(empty, "sum")) .. ", want 94929acb", 0)
    end
    if headerField(empty, "mv") ~= "1" or headerField(empty, "mg") ~= "0" or headerField(empty, "enc") ~= "packed" then
      error("the empty record is not bound to a fresh sidecar with a declared packed encoding", 0)
    end
    local unbound = buildRecord({ omitMg = true })
    if headerField(unbound, "sum") ~= "0e05c4fd" or headerField(unbound, "mg") ~= nil then
      error("the unbound empty record is not the pinned shape", 0)
    end
    local parts = splitRecord(empty)
    if not parts or parts.body ~= "" or parts.prev ~= "" or parts.sum ~= "94929acb" then
      error("the empty record does not split back to empty body and previous", 0)
    end
    local bumped = withField(empty, "mg", 9)
    if headerField(bumped, "mg") ~= "9" or headerField(bumped, "mv") ~= "1" or headerField(bumped, "ly") ~= headerField(empty, "ly") then
      error("withField changed more than the one field", 0)
    end
    local bp = splitRecord(bumped)
    if not bp or bp.sum ~= oracleSum(bp.prefix .. bp.body .. bp.prev) or bp.sum == parts.sum then
      error("withField did not reseal", 0)
    end
    if withField(bumped, "mg", 0) ~= empty then error("withField is not reversible byte for byte", 0) end
    local encNoMg = buildRecord({ shape = "encNoMg" })
    local mgNoEnc = buildRecord({ shape = "mgNoEnc" })
    local textEnc = buildRecord({ enc = "text" })
    if headerField(encNoMg, "sum") ~= "79cd02f2" or headerField(encNoMg, "mg") ~= nil or headerField(encNoMg, "enc") ~= "packed" then
      error("the packed record without a binding is not the pinned shape", 0)
    end
    if headerField(mgNoEnc, "sum") ~= "d0cc762c" or headerField(mgNoEnc, "enc") ~= nil or headerField(mgNoEnc, "mg") ~= "0" then
      error("the binding without a declared encoding is not the pinned shape", 0)
    end
    if headerField(textEnc, "sum") ~= "7167829a" or headerField(textEnc, "enc") ~= "text" then
      error("the record that declares a text encoding is not the pinned shape", 0)
    end
    if withoutField(empty, "mg") ~= encNoMg then error("withoutField(mg) did not give the packed record without a binding", 0) end
    if withoutField(empty, "enc") ~= mgNoEnc then error("withoutField(enc) did not give the binding without an encoding", 0) end
    if withField(empty, "enc", "text") ~= textEnc then error("withField(enc) did not give the text-declaring record", 0) end
    if withoutField(withoutField(empty, "mg"), "enc") ~= unbound then error("withoutField did not give the unbound record byte for byte", 0) end
    local inner = buildRecord({ gen = 1, cm = 1, body = "", layer = "N" })
    local outer = buildRecord({ gen = 2, prev = inner })
    local op = splitRecord(outer)
    if not op or op.prev ~= inner or headerField(outer, "p") ~= tostring(#inner) then
      error("the outer record does not carry the nested previous byte for byte", 0)
    end
    local g3 = toVersion(empty, "g3")
    local gp = splitRecord(g3)
    if versionOf(g3) ~= "g3" or not gp then error("re-versioned record lost its shape", 0) end
    if gp.sum ~= oracleSum(gp.prefix .. gp.body .. gp.prev) then error("g3 reseal is not self consistent", 0) end
    if gp.sum == parts.sum then error("a different version kept the same checksum", 0) end
    if #g3 ~= #empty then error("re-versioning changed the length", 0) end
    local n3 = nestedToVersion(outer, "g3")
    local np = splitRecord(n3)
    if versionOf(n3) ~= "g4" or not np or versionOf(np.prev) ~= "g3" then
      error("nested re-version did not leave a g4 outer around a g3 previous", 0)
    end
    if np.sum ~= oracleSum(np.prefix .. np.body .. np.prev) then error("outer reseal is stale", 0) end
    local inner3 = splitRecord(np.prev)
    if not inner3 or inner3.sum ~= oracleSum(inner3.prefix .. inner3.body .. inner3.prev) then
      error("nested reseal is stale", 0)
    end
    if headerField(np.prefix .. "sum=00000000|", "p") ~= tostring(#np.prev) then
      error("outer p= does not match the new nested length", 0)
    end
    return true
  end))

T.ok("2M-P2B-C7 CONTROL the canonical dump distinguishes states: equal for an unchanged table, "
  .. "different after one nested value changes, after a key is added and after a number moves "
  .. "by one part in 10^11, and the skip set leaves only the named top-level keys out, so the "
  .. "refusal rows' before and after comparison can actually fail", chk(function()
    local a = { x = { 1, 2, { y = "q" } }, fault = nil, n = 0.1 }
    local b = { x = { 1, 2, { y = "q" } }, n = 0.1 }
    if deepDump(a) ~= deepDump(b) then error("equal tables dump differently", 0) end
    b.x[3].y = "r"
    if deepDump(a) == deepDump(b) then error("a nested change is invisible", 0) end
    b.x[3].y = "q"
    b.extra = true
    if deepDump(a) == deepDump(b) then error("an added key is invisible", 0) end
    b.extra = nil
    b.n = 0.1 + 1e-12
    if deepDump(a) == deepDump(b) then error("a tiny number change is invisible", 0) end
    b.n = 0.1
    a.fault = { reason = "X" }
    if deepDump(a) == deepDump(b) then error("a fault is invisible", 0) end
    if deepDump(a, { fault = true }) ~= deepDump(b) then error("the skip set does not skip", 0) end
    a.x[3].fault = "kept"
    if deepDump(a, { fault = true }) == deepDump(b) then error("skip leaked into a nested table", 0) end
    local cyc = {}
    cyc.self = cyc
    if deepDump(cyc) ~= "{string:self=<cycle>;}" then error("a cycle is not guarded", 0) end
    local deepA = { sc = { hold = 1, generation = 2 } }
    local deepB = { sc = { hold = 0, generation = 2 } }
    if deepDump(deepA) == deepDump(deepB) then error("a nested hold difference is invisible without a deep skip", 0) end
    if deepDump(deepA, nil, { hold = true }) ~= deepDump(deepB, nil, { hold = true }) then error("the deep skip does not skip at depth", 0) end
    deepB.sc.generation = 3
    if deepDump(deepA, nil, { hold = true }) == deepDump(deepB, nil, { hold = true }) then error("the deep skip hid a different key", 0) end
    return true
  end))

-- -- the registry on the bench ---------------------------------------------------------------
local SIZES = {
  { name = "standard", terrain = 2048,  dim = 1024, tileDim = 32,  cells = 1048576,   tiles = 1024  },
  { name = "8x",       terrain = 8192,  dim = 4096, tileDim = 128, cells = 16777216,  tiles = 16384 },
  { name = "16x",      terrain = 16384, dim = 8192, tileDim = 256, cells = 67108864,  tiles = 65536 },
}

-- opts.membershipChannels is the field-ID width the MAP declares for the one shared membership
-- sidecar (default 8, the FarmlandManager bit-vector default numChannels).
local function newReg(terrain, rows, opts)
  local api = realApi()
  local geom, gwhy = need(api, "resolveGeometry")(terrain)
  if type(geom) ~= "table" then error("resolveGeometry(" .. terrain .. ") refused: " .. tostring(gwhy), 0) end
  local reg, rwhy = need(api, "newAuthorityStores")(geom, rows, opts)
  if type(reg) ~= "table" then error("newAuthorityStores refused: " .. tostring(rwhy), 0) end
  return api, geom, reg
end

local function carrierKeys()
  local keys = {}
  for _, def in ipairs(defs) do keys[#keys + 1] = def.key end
  table.sort(keys)
  return keys
end

-- Everything a refused registry-level call must NOT change: every store (table and serialised
-- bytes), the one sidecar's bytes and the permission revision. Compared as strings.
-- The player-visible hold (the sidecar's `hd=` field and its table key `hold`) is the ONE thing a
-- refused load is ALLOWED to set, like the fault and the quarantine list, so the sidecar bytes are
-- compared with `hd=` and every `sum=` taken out. Hold behaviour has its own rows (N3).
local HOLD_SKIP = { hold = true }

local function withoutHold(sidecarText)
  return (tostring(sidecarText):gsub("|hd=%d+|", "|"):gsub("|sum=%x+|", "|"))
end

local function regState(api, reg)
  local ser = need(api, "serialise")
  local out = {}
  for _, k in ipairs(sortedKeys(reg.stores)) do
    out[#out + 1] = k .. "=" .. deepDump(reg.stores[k], nil, HOLD_SKIP) .. "|" .. ser(reg.stores[k])
  end
  out[#out + 1] = "SIDECAR=" .. withoutHold(need(api, "serialiseMembership")(reg))
  out[#out + 1] = "PERMISSION=" .. tostring(need(api, "permissionRevision")(reg))
  return table.concat(out, "\n")
end

-- Only the refused budget rows below use this comparison.  The single
-- top-level runtime revision is asserted independently; saved bytes and all
-- other authored/runtime state remain in the comparison.
local function budgetRegState(api, reg)
  local out = {}
  for _, k in ipairs(sortedKeys(reg.stores)) do
    out[#out + 1] = k .. "=" .. deepDump(reg.stores[k], {valueRevision=true}, HOLD_SKIP)
      .. "|" .. need(api, "serialise")(reg.stores[k])
  end
  out[#out + 1] = "SIDECAR=" .. withoutHold(need(api, "serialiseMembership")(reg))
  out[#out + 1] = "PERMISSION=" .. tostring(need(api, "permissionRevision")(reg))
  return table.concat(out, "\n")
end
local function budgetRevisions(reg)
  local out = {}
  for k, store in pairs(reg.stores) do out[k] = store.valueRevision end
  return out
end
local function checkBudgetRevisions(reg, before, changed, amount, problems, label)
  for k, store in pairs(reg.stores) do
    local want = before[k] + (k == changed and amount or 0)
    if store.valueRevision ~= want then
      problems[#problems + 1] = label .. ": unexpected valueRevision for " .. k
        .. ": " .. tostring(store.valueRevision) .. " expected " .. tostring(want)
    end
  end
end

-- The ONE shared membership sidecar, by accessor. Accepts the registry or any of its stores.
local function sidecarOf(api, x)
  local sc = need(api, "membershipSidecar")(x)
  if type(sc) ~= "table" then error("membershipSidecar answered " .. type(sc) .. ", not a table", 0) end
  return sc
end

-- A value inside the layer's own declared range, so no row depends on whether the store clamps
-- or refuses an out-of-range write. frac is any number in (0,1); the result is not dyadic.
local function valueIn(key, frac)
  for _, d in ipairs(defs) do
    if d.key == key then return d.minVal + (d.maxVal - d.minVal) * (frac or 0.5) end
  end
  error("no such layer " .. tostring(key), 0)
end

-- =========================================================================================
-- R. The registry: one store per carrier, driven by the inventory, and nothing else
-- =========================================================================================
T.ok("2M-P2B-R1 NAMED: the store set equals the inventory's carrier set in BOTH directions, "
  .. "once each, and the registry's ordered layer list is that same set. Absent today because "
  .. "newAuthorityStores does not exist", chk(function()
    local _, _, reg = newReg(2048)
    if type(reg.stores) ~= "table" or type(reg.layers) ~= "table" then
      error("the registry has no stores and layers tables", 0)
    end
    local have = {}
    for k, store in pairs(reg.stores) do
      if type(store) ~= "table" then error("the store for " .. tostring(k) .. " is not a table", 0) end
      have[k] = true
    end
    if next(have) == nil then error("the registry holds no stores", 0) end
    local expected = carrierSetOf(AuthorityDisposition.rows)
    noProblems(auditCarrierSet(have, expected))
    local listed, n = {}, 0
    for _, k in ipairs(reg.layers) do
      if listed[k] then error("layer " .. tostring(k) .. " is listed twice", 0) end
      listed[k] = true
      n = n + 1
    end
    noProblems(auditCarrierSet(listed, expected))
    return n == #defs
  end))

T.ok("2M-P2B-R2 NAMED: the eight non-carrier rows each have NO store, and the registry is "
  .. "proven populated first so the absence is not an empty registry. The per-cell record "
  .. "authority is the one that carries fine-authority and is still excluded, because the "
  .. "rule is the layer kind AND the disposition and never the disposition alone",
  chk(function()
    local _, _, reg = newReg(2048)
    if type(reg.stores) ~= "table" or reg.stores[defs[1].key] == nil then
      error("the registry is not populated, so an absent non-carrier would prove nothing", 0)
    end
    local problems = {}
    for _, name in ipairs(NON_CARRIERS) do
      if reg.stores[name] ~= nil then problems[#problems + 1] = name .. " has a store" end
      for _, k in ipairs(reg.layers or {}) do
        if k == name then problems[#problems + 1] = name .. " is listed as a layer" end
      end
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-R3 NAMED: the registry is DATA DRIVEN. Handed an inventory with one layer "
  .. "demoted to derived-view it builds one fewer store, and handed the per-cell record "
  .. "authority promoted to a layer it builds one more, so no layer list is hard coded and "
  .. "the rule is the carrier predicate and not a name", chk(function()
    local api = realApi()
    local geom = need(api, "resolveGeometry")(2048)
    local dropped = defs[1].key
    local rowsA = cloneRows(AuthorityDisposition.rows)
    findRow(rowsA, dropped).disposition = "derived-view"
    local regA, whyA = need(api, "newAuthorityStores")(geom, rowsA)
    if type(regA) ~= "table" then error("refused a valid inventory: " .. tostring(whyA), 0) end
    local haveA = {}
    for k in pairs(regA.stores or {}) do haveA[k] = true end
    noProblems(auditCarrierSet(haveA, carrierSetOf(rowsA)))
    if regA.stores[dropped] ~= nil then error(dropped .. " kept a store after it was demoted", 0) end
    local rowsB = cloneRows(AuthorityDisposition.rows)
    findRow(rowsB, "cd15").kind = "layer"
    local regB, whyB = need(api, "newAuthorityStores")(geom, rowsB)
    if type(regB) ~= "table" then error("refused a valid inventory: " .. tostring(whyB), 0) end
    local haveB = {}
    for k in pairs(regB.stores or {}) do haveB[k] = true end
    noProblems(auditCarrierSet(haveB, carrierSetOf(rowsB)))
    return regB.stores.cd15 ~= nil
  end))

T.ok("2M-P2B-R4 NAMED: a malformed request is REFUSED with a named reason and builds nothing: "
  .. "no geometry, no inventory, and an inventory that names one carrier twice. A duplicate "
  .. "is never silently collapsed into one store", chk(function()
    local api = realApi()
    local make = need(api, "newAuthorityStores")
    local geom = need(api, "resolveGeometry")(2048)
    local function refused(...)
      local reg, why = make(...)
      return reg == nil and type(why) == "string" and why ~= ""
    end
    local dup = cloneRows(AuthorityDisposition.rows)
    dup[#dup + 1] = cloneRows({ findRow(dup, defs[1].key) })[1]
    local control = make(geom, cloneRows(AuthorityDisposition.rows))
    if type(control) ~= "table" then error("a valid request was refused, so the refusals prove nothing", 0) end
    if not refused(nil) then error("no geometry was not refused by name", 0) end
    if not refused(geom, 42) then error("a non-table inventory was not refused by name", 0) end
    if not refused(geom, dup) then error("a duplicated carrier row was not refused by name", 0) end
    return true
  end))

T.ok("2M-P2B-R5 NAMED: a record can be loaded ONLY into a carrier's slot. A genuine, "
  .. "correctly sealed g4 record for the per-cell record authority or a derived-view row is "
  .. "REFUSED by name with no store created, while the same builder's record for a real "
  .. "carrier loads, so the refusal is about the slot and not the record", chk(function()
    local api, geom, reg = newReg(2048)
    local load = need(api, "loadRecord")
    local layer = defs[1].key
    local good = load(reg, layer, buildRecord({ layer = layer }))
    if type(good) ~= "table" then error("a valid carrier record was refused, so the refusals prove nothing", 0) end
    local before = deepDump(reg.stores)
    for _, name in ipairs({ "cd15", "zoneData", "nativeSprayMap" }) do
      local got, why = load(reg, name, buildRecord({ layer = name }))
      if got ~= nil or type(why) ~= "string" then error(name .. " slot accepted a record", 0) end
      if reg.stores[name] ~= nil then error(name .. " now has a store", 0) end
    end
    return deepDump(reg.stores) == before
  end))

-- =========================================================================================
-- S. One exact 2 m world-anchored server store per carrier, independent of its siblings
-- =========================================================================================
T.ok("2M-P2B-S1 NAMED: every carrier's store is exactly 2 m, one layer, and carries the "
  .. "independently computed geometry fingerprint. The grain is the declared 2, not a value "
  .. "borrowed from the zone constant that the engine rewrites on a large map", chk(function()
    local api, geom, reg = newReg(2048)
    local problems = {}
    local want = "soilFine2m:1;terrain=2048;cell=2;dim=1024;origin=CENTRED"
    local count = 0
    for key, store in pairs(reg.stores or {}) do
      count = count + 1
      if type(store.geom) ~= "table" then
        problems[#problems + 1] = key .. " has no geometry"
      else
        if store.geom.cellSize ~= 2 then problems[#problems + 1] = key .. " cellSize " .. tostring(store.geom.cellSize) end
        if store.geom.dim ~= 1024 then problems[#problems + 1] = key .. " dim " .. tostring(store.geom.dim) end
        if store.geom.fingerprint ~= want then problems[#problems + 1] = key .. " fingerprint " .. tostring(store.geom.fingerprint) end
        if store.geom.origin ~= "CENTRED" then problems[#problems + 1] = key .. " origin " .. tostring(store.geom.origin) end
      end
      if store.layer ~= key then problems[#problems + 1] = key .. " carries layer " .. tostring(store.layer) end
    end
    if count ~= #defs then problems[#problems + 1] = "store count " .. count .. " is not " .. #defs end
    return noProblems(problems)
  end))

T.ok("2M-P2B-S2 NAMED: every store is WORLD ANCHORED the same way: the map's negative corner "
  .. "is cell 0,0 in every layer, the world origin lands on the boundary cell 512,512, the "
  .. "last metre is the last cell, and the positive edge and anything beyond it are refused "
  .. "rather than clamped. The same world point is the same cell in all layers",
  chk(function()
    local api, geom, reg = newReg(2048)
    local cellOf = need(api, "cellOfWorld")
    local problems = {}
    local n = 0
    for key, store in pairs(reg.stores or {}) do
      n = n + 1
      local ax, az = cellOf(store.geom, -1024, -1024)
      local bx, bz = cellOf(store.geom, 0, 0)
      local cx, cz = cellOf(store.geom, 1023.999, 1023.999)
      local ex, ez = cellOf(store.geom, 1024, 0)
      local fx = cellOf(store.geom, 0, -1024.001)
      if ax ~= 0 or az ~= 0 then problems[#problems + 1] = key .. " negative corner is " .. tostring(ax) .. "," .. tostring(az) end
      if bx ~= 512 or bz ~= 512 then problems[#problems + 1] = key .. " origin is " .. tostring(bx) .. "," .. tostring(bz) end
      if cx ~= 1023 or cz ~= 1023 then problems[#problems + 1] = key .. " last metre is " .. tostring(cx) .. "," .. tostring(cz) end
      if ex ~= nil then problems[#problems + 1] = key .. " accepted the positive edge" end
      if fx ~= nil then problems[#problems + 1] = key .. " accepted a point off the map" end
    end
    if n ~= #defs then problems[#problems + 1] = "only " .. n .. " stores were checked" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-S3 NAMED: layer VALUES are isolated and field MEMBERSHIP is shared. A value write "
  .. "to one layer is INVISIBLE to every sibling (value and serialised bytes, in both directions) "
  .. "and does not touch the sidecar, while a membership write through ONE layer's store is "
  .. "visible through all twenty, bumps the one sidecar generation by exactly one, and changes "
  .. "each sibling's record in its sidecar binding (mg) and nothing else",
  chk(function()
    local api, geom, reg = newReg(2048)
    local setM, setV = need(api, "setMembership"), need(api, "set")
    local get, memberOf, ser = need(api, "get"), need(api, "membershipOf"), need(api, "serialise")
    local gen = need(api, "membershipGeneration")
    local keys = carrierKeys()
    if #keys < 2 then error("fewer than two layers", 0) end
    local function snapshot()
      local s = {}
      for _, k in ipairs(keys) do s[k] = ser(reg.stores[k]) end
      return s
    end
    local function pass(writer, gx, gz)
      local problems = {}
      local mg0, before = gen(reg), snapshot()
      if not setM(reg.stores[writer], gx, gz, 7) then error("membership write to " .. writer .. " refused", 0) end
      if gen(reg) ~= mg0 + 1 then problems[#problems + 1] = "the sidecar generation moved from " .. mg0 .. " to " .. tostring(gen(reg)) .. ", not by one" end
      local afterM = snapshot()
      for _, k in ipairs(keys) do
        local s = reg.stores[k]
        if memberOf(s, gx, gz) ~= 7 then problems[#problems + 1] = k .. " did not see the shared membership of " .. writer end
        if headerField(afterM[k], "mg") ~= tostring(mg0 + 1) then problems[#problems + 1] = k .. " record is bound to mg=" .. tostring(headerField(afterM[k], "mg")) end
        if withField(afterM[k], "mg", mg0) ~= before[k] then problems[#problems + 1] = k .. " record changed in more than its sidecar binding" end
      end
      local mg1 = gen(reg)
      local wv = valueIn(writer, 0.425)
      if not setV(reg.stores[writer], gx, gz, wv, 7) then error("value write to " .. writer .. " refused", 0) end
      if gen(reg) ~= mg1 then problems[#problems + 1] = "a value write moved the sidecar generation" end
      for _, k in ipairs(keys) do
        local s = reg.stores[k]
        if k == writer then
          if get(s, gx, gz) ~= wv then problems[#problems + 1] = writer .. " lost its own write" end
          if ser(s) == afterM[k] then problems[#problems + 1] = writer .. " bytes did not change for its own value" end
        else
          if get(s, gx, gz) ~= nil then problems[#problems + 1] = k .. " saw the " .. writer .. " value" end
          if ser(s) ~= afterM[k] then problems[#problems + 1] = k .. " bytes changed by a value write to " .. writer end
        end
      end
      return noProblems(problems)
    end
    pass(keys[1], 10, 10)
    pass(keys[#keys], 300, 301)
    return true
  end))

T.ok("2M-P2B-S4 NAMED: every carrier store is a GAMEPLAY store. An unscoped write (no "
  .. "intended field) is refused and leaves the cell unknown, a write for the wrong field is "
  .. "refused, and the right field is accepted, in every layer", chk(function()
    local api, geom, reg = newReg(2048)
    local setM, setV, get = need(api, "setMembership"), need(api, "set"), need(api, "get")
    local problems = {}
    local n = 0
    for key, store in pairs(reg.stores or {}) do
      n = n + 1
      local v = valueIn(key, 0.5)
      if setV(store, 20, 20, v) ~= false then problems[#problems + 1] = key .. " accepted an unscoped write" end
      if get(store, 20, 20) ~= nil then problems[#problems + 1] = key .. " stored an unscoped write" end
      setM(store, 20, 20, 7)
      if setV(store, 20, 20, v, 9) ~= false then problems[#problems + 1] = key .. " accepted the wrong field" end
      if get(store, 20, 20) ~= nil then problems[#problems + 1] = key .. " stored a wrong-field write" end
      if setV(store, 20, 20, v, 7) ~= true then problems[#problems + 1] = key .. " refused the owning field" end
      if get(store, 20, 20) ~= v then problems[#problems + 1] = key .. " lost the owning-field write" end
    end
    if n ~= #defs then problems[#problems + 1] = "only " .. n .. " stores were checked" end
    return noProblems(problems)
  end))

-- =========================================================================================
-- G. Geometry at the standard, 8x and 16x map sizes, from independent arithmetic
-- =========================================================================================
-- The expected figures are written out in SIZES above from terrain / 2 and dim / 32, not read
-- back from the module. The 16x registry is built here in full: 20 empty stores of a
-- 67,108,864-cell grid, which is only possible because a store allocates nothing until written.
local function geometryRow(size)
  return chk(function()
    local api, geom, reg = newReg(size.terrain)
    local problems = {}
    local fp = string.format("soilFine2m:1;terrain=%d;cell=2;dim=%d;origin=CENTRED", size.terrain, size.dim)
    if size.dim * size.dim ~= size.cells or size.tileDim * size.tileDim ~= size.tiles then
      error("the row's own arithmetic is inconsistent", 0)
    end
    if need(api, "cellCount")(geom) ~= size.cells then problems[#problems + 1] = "cellCount " .. tostring(api.cellCount(geom)) end
    if need(api, "tileCount")(geom) ~= size.tiles then problems[#problems + 1] = "tileCount " .. tostring(api.tileCount(geom)) end
    local n, bytes = 0, 0
    for key, store in pairs(reg.stores or {}) do
      n = n + 1
      local g = store.geom
      if type(g) ~= "table" or g.cellSize ~= 2 then problems[#problems + 1] = key .. " is not 2 m at " .. size.name
      else
        if g.dim ~= size.dim then problems[#problems + 1] = key .. " dim " .. tostring(g.dim) end
        if g.tileDim ~= size.tileDim then problems[#problems + 1] = key .. " tileDim " .. tostring(g.tileDim) end
        if g.fingerprint ~= fp then problems[#problems + 1] = key .. " fingerprint " .. tostring(g.fingerprint) end
        local ax, az = need(api, "cellOfWorld")(g, -size.terrain / 2, -size.terrain / 2)
        local bx, bz = api.cellOfWorld(g, size.terrain / 2 - 0.001, size.terrain / 2 - 0.001)
        local cx = api.cellOfWorld(g, size.terrain / 2, 0)
        if ax ~= 0 or az ~= 0 then problems[#problems + 1] = key .. " corner is not cell 0,0" end
        if bx ~= size.dim - 1 or bz ~= size.dim - 1 then problems[#problems + 1] = key .. " far corner is not the last cell" end
        if cx ~= nil then problems[#problems + 1] = key .. " accepted the positive edge" end
      end
      if need(api, "countTiles")(store) ~= 0 or api.countKnown(store) ~= 0 or api.countOwned(store) ~= 0 then
        problems[#problems + 1] = key .. " was not created empty"
      end
      bytes = bytes + #need(api, "serialise")(store)
      if headerField(api.serialise(store), "ob") ~= tostring(size.cells) then
        problems[#problems + 1] = key .. " membership capacity is ob=" .. tostring(headerField(api.serialise(store), "ob")) .. ", not dim*dim " .. size.cells
      end
    end
    if n ~= #defs then problems[#problems + 1] = "store count " .. n end
    local sidecar = need(api, "serialiseMembership")(reg)
    if type(sidecar) ~= "string" then error("serialiseMembership answered " .. type(sidecar), 0) end
    if need(api, "countOwned")(reg) ~= 0 then problems[#problems + 1] = "the one sidecar was not created empty" end
    if headerField(sidecar, "ob") ~= tostring(size.cells) then problems[#problems + 1] = "sidecar capacity is ob=" .. tostring(headerField(sidecar, "ob")) .. ", not dim*dim " .. size.cells end
    if headerField(sidecar, "ch") ~= "8" then problems[#problems + 1] = "sidecar width is ch=" .. tostring(headerField(sidecar, "ch")) .. ", not the declared default 8" end
    -- an empty store is a header, not a grid: the twenty layers and the one sidecar together stay far below one dense tile row
    if bytes + #sidecar > (#defs + 1) * 400 then problems[#problems + 1] = "20 empty stores and the sidecar serialise to " .. (bytes + #sidecar) .. " bytes" end
    return noProblems(problems)
  end)
end

T.ok("2M-P2B-G1 NAMED: STANDARD map, 2048 m: dim 1024, 1,048,576 cells, 1,024 tiles of "
  .. "32 x 32, the exact fingerprint, corner and last-cell anchoring, and every layer created "
  .. "empty", geometryRow(SIZES[1]))

T.ok("2M-P2B-G2 NAMED: 8x map, 8192 m: dim 4096, 16,777,216 cells, 16,384 tiles, the same "
  .. "2 m grain (the zone constant would have coarsened it), exact fingerprint, anchoring "
  .. "and every layer created empty", geometryRow(SIZES[2]))

T.ok("2M-P2B-G3 NAMED: 16x map, 16384 m: dim 8192, 67,108,864 cells, 65,536 tiles, still "
  .. "exactly 2 m, exact fingerprint, anchoring, and all twenty layers created empty with no "
  .. "cell, tile or entry allocated", geometryRow(SIZES[3]))

T.ok("2M-P2B-G4 NAMED: building a 16x registry does NOT touch the shared zone constant that "
  .. "the engine path rewrites, so the authority grid cannot coarsen itself when the map grows "
  .. "and its grain cannot depend on initialisation order", chk(function()
    if type(SoilConstants) ~= "table" or type(SoilConstants.ZONE) ~= "table" then
      error("SoilConstants.ZONE is not on the bench", 0)
    end
    if type(ZONE_CELL_AT_LOAD) ~= "number" then error("ZONE.CELL_SIZE was not a number when this file loaded", 0) end
    local _, geom, reg = newReg(16384)
    local after = SoilConstants.ZONE.CELL_SIZE
    if after ~= ZONE_CELL_AT_LOAD then error("building the registry changed ZONE.CELL_SIZE from " .. ZONE_CELL_AT_LOAD .. " (as loaded) to " .. tostring(after), 0) end
    for key, store in pairs(reg.stores or {}) do
      if store.geom.cellSize ~= 2 then error(key .. " is not 2 m on a 16x map", 0) end
    end
    return next(reg.stores or {}) ~= nil
  end))

T.ok("2M-P2B-G5 NAMED: a terrain that is not a whole number of tiles, and a nonsense terrain, "
  .. "are REFUSED by the registry with a named reason and no stores, never rounded into "
  .. "fitting: 2050 m is whole cells but not whole tiles, 2047 m is not whole cells, and 0 "
  .. "and a negative are nonsense", chk(function()
    local api = realApi()
    local make, resolve = need(api, "newAuthorityStores"), need(api, "resolveGeometry")
    if type(make(resolve(2048))) ~= "table" then error("a valid terrain was refused", 0) end
    for _, bad in ipairs({ 2050, 2047, 0, -2048 }) do
      local geom, why = resolve(bad)
      if geom ~= nil or type(why) ~= "string" then error("terrain " .. bad .. " resolved a geometry", 0) end
      local reg, rwhy = make(geom)
      if reg ~= nil or type(rwhy) ~= "string" then error("the registry accepted no-geometry from " .. bad, 0) end
    end
    return true
  end))

-- =========================================================================================
-- M. Field membership: ONE canonical sidecar, three different things kept apart
-- =========================================================================================
-- Three different things are all loosely called geometry or ownership, and the split is the
-- point of this group.
--   GRID geometry (cell size, dim, origin, the fingerprint) is every store's immutable identity.
--   FIELD MEMBERSHIP (which field id a 2 m cell belongs to) is mutable and is held ONCE, in one
--   registry-level packed sidecar that all twenty layer stores consult. Layer VALUES stay in
--   their own stores. A membership change is ONE transition of the sidecar (its version mv and
--   its generation mg), never twenty. The membership causes are "geometry" (a field outline
--   moved, so a cell's field id is reassigned or the whole mask is dropped) and "plough".
--   FARMLAND OWNERSHIP (a farm buying or selling a farmland) is a PERMISSION revision. The cell's
--   field id is the same before and after, the owning farm is never encoded per 2 m cell, and it
--   is not a membership cause. FarmlandManager changes farmlandMapping and publishes a change; it
--   does not touch the cell-to-field mapping.
-- None of them changes the grid identity, and none of them erases authored values.
local CAUSES = { "geometry", "plough" }

local function firstLayer() return defs[1].key end

local function fingerprintOf(blob)
  return type(blob) == "string" and blob:match("^[^|]*|([^|]*)|") or nil
end

-- Membership for n cells along one row, written THROUGH THE FIRST LAYER's store only (so the
-- siblings can only know it through the shared sidecar), then one value per layer at an owned
-- cell. Field ids cycle 1..4, so every populated cell has a known id.
local function populate(api, reg, n, valuesToo)
  local setM, setV = need(api, "setMembership"), need(api, "set")
  local keys = carrierKeys()
  for i = 0, n - 1 do
    if not setM(reg.stores[keys[1]], i, 5, 1 + (i % 4)) then error("populate: membership write " .. i .. " refused", 0) end
  end
  if valuesToo then
    for j, k in ipairs(keys) do
      local i = (j - 1) % n
      if not setV(reg.stores[k], i, 5, valueIn(k, 0.3 + j / 100), 1 + (i % 4)) then
        error("populate: value write to " .. k .. " refused", 0)
      end
    end
  end
end

-- Every layer's values over the populated row, as one string, for before and after comparison.
local function valueDump(api, reg, n)
  local get = need(api, "get")
  local out = {}
  for _, k in ipairs(carrierKeys()) do
    local parts = {}
    for i = 0, n - 1 do
      local v = get(reg.stores[k], i, 5)
      parts[#parts + 1] = v == nil and "-" or string.format("%.17g", v)
    end
    out[#out + 1] = k .. ":" .. table.concat(parts, ",")
  end
  return table.concat(out, "\n")
end

-- Every store's version, as a list the row can compare to a single expected number.
local function versionsOfAll(api, reg)
  local mv, out = need(api, "membershipVersion"), {}
  for _, k in ipairs(carrierKeys()) do out[k] = mv(reg.stores[k]) end
  return out
end

local function allEqualTo(map, want, label, problems)
  for k, v in pairs(map) do
    if v ~= want then problems[#problems + 1] = k .. " " .. label .. " is " .. tostring(v) .. ", not " .. tostring(want) end
  end
end

local function bundleEquals(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  if a.membership ~= b.membership then return false end
  for _, k in ipairs(carrierKeys()) do
    if type(a.layers) ~= "table" or type(b.layers) ~= "table" or a.layers[k] ~= b.layers[k] then return false end
  end
  return true
end

T.ok("2M-P2B-M1 NAMED: every carrier store starts at membership version 1 and sidecar generation "
  .. "0, and the API, the registry accessor and the record headers (mv=, mg=) all say the same "
  .. "numbers, in every layer record and in the one sidecar record", chk(function()
    local api, geom, reg = newReg(2048)
    local mv, gen, ser = need(api, "membershipVersion"), need(api, "membershipGeneration"), need(api, "serialise")
    local problems, n = {}, 0
    for key, store in pairs(reg.stores or {}) do
      n = n + 1
      if mv(store) ~= 1 then problems[#problems + 1] = key .. " starts at version " .. tostring(mv(store)) end
      if gen(store) ~= 0 then problems[#problems + 1] = key .. " starts at generation " .. tostring(gen(store)) end
      local blob = ser(store)
      if headerField(blob, "mv") ~= "1" then problems[#problems + 1] = key .. " header says mv=" .. tostring(headerField(blob, "mv")) end
      if headerField(blob, "mg") ~= "0" then problems[#problems + 1] = key .. " header says mg=" .. tostring(headerField(blob, "mg")) end
    end
    if n ~= #defs then problems[#problems + 1] = "only " .. n .. " stores were checked" end
    if gen(reg) ~= 0 then problems[#problems + 1] = "the registry starts at generation " .. tostring(gen(reg)) end
    local sidecar = need(api, "serialiseMembership")(reg)
    if headerField(sidecar, "mv") ~= "1" or headerField(sidecar, "mg") ~= "0" then
      problems[#problems + 1] = "the sidecar record says mv=" .. tostring(headerField(sidecar, "mv")) .. " mg=" .. tostring(headerField(sidecar, "mg"))
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M2 NAMED: a geometry-cause invalidation, called through ONE layer's store, returns "
  .. "true and is ONE transition of the shared sidecar: every store's version moves by EXACTLY "
  .. "one, the generation by one, the cause is recorded, the ownership mask is dropped for every "
  .. "layer, and every authored value stays where it was, so a field edit costs the mask and "
  .. "never the measurements", chk(function()
    local api, geom, reg = newReg(2048)
    local cause, gen = need(api, "membershipCause"), need(api, "membershipGeneration")
    local inval, setV, get = need(api, "invalidateMembership"), need(api, "set"), need(api, "get")
    local memberOf, owned, known = need(api, "membershipOf"), need(api, "countOwned"), need(api, "countKnown")
    populate(api, reg, 8, true)
    local keys = carrierKeys()
    if memberOf(reg.stores[keys[2]], 3, 5) ~= 4 or owned(reg) ~= 8 then
      error("setup did not take membership, so the drop below would prove nothing", 0)
    end
    local values0 = valueDump(api, reg, 8)
    local counts0 = {}
    for _, k in ipairs(keys) do counts0[k] = known(reg.stores[k]) end
    local v0, g0 = need(api, "membershipVersion")(reg.stores[keys[1]]), gen(reg)
    if inval(reg.stores[keys[3]], "geometry") ~= true then error("a geometry invalidation was not accepted", 0) end
    local problems = {}
    allEqualTo(versionsOfAll(api, reg), v0 + 1, "version", problems)
    if gen(reg) ~= g0 + 1 then problems[#problems + 1] = "generation " .. tostring(gen(reg)) .. " is not " .. (g0 + 1) end
    if cause(reg.stores[keys[1]]) ~= "geometry" or cause(reg) ~= "geometry" then problems[#problems + 1] = "the cause is " .. tostring(cause(reg)) end
    for _, k in ipairs(keys) do
      local s = reg.stores[k]
      if memberOf(s, 3, 5) ~= nil or owned(s) ~= 0 then problems[#problems + 1] = k .. " kept the mask" end
      if known(s) ~= counts0[k] then problems[#problems + 1] = k .. " known-cell count moved" end
    end
    if valueDump(api, reg, 8) ~= values0 then problems[#problems + 1] = "an authored value was lost" end
    if setV(reg.stores[keys[1]], 3, 5, valueIn(keys[1], 0.9), 4) ~= false then problems[#problems + 1] = "a value write was accepted with no owner after the drop" end
    if valueDump(api, reg, 8) ~= values0 then problems[#problems + 1] = "the refused write changed a value" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M3 NAMED: geometry and plough each bump the version by exactly one AND the "
  .. "generation by exactly one and record their OWN cause. A farm buying or selling farmland "
  .. "(cause 'ownership') is a PERMISSION change, not a membership cause: it is REFUSED by name "
  .. "and bumps nothing. A cause with no name still bumps (the adopted F5 behaviour); an unknown "
  .. "cause is REFUSED with a named reason and changes nothing", chk(function()
    local api, geom, reg = newReg(2048)
    local mv, gen, cause, inval = need(api, "membershipVersion"), need(api, "membershipGeneration"), need(api, "membershipCause"), need(api, "invalidateMembership")
    local store = reg.stores[firstLayer()]
    populate(api, reg, 4, true)
    local gStart = gen(reg)
    local problems = {}
    for _, c in ipairs(CAUSES) do
      local v0, g0 = mv(store), gen(reg)
      if inval(store, c) ~= true then problems[#problems + 1] = c .. " was refused" end
      if mv(store) ~= v0 + 1 then problems[#problems + 1] = c .. " moved the version to " .. tostring(mv(store)) end
      if gen(reg) ~= g0 + 1 then problems[#problems + 1] = c .. " moved the generation to " .. tostring(gen(reg)) end
      if cause(store) ~= c then problems[#problems + 1] = c .. " recorded cause " .. tostring(cause(store)) end
    end
    local v1 = mv(store)
    if v1 ~= 3 then problems[#problems + 1] = "two named causes did not take version 1 to 3 (" .. tostring(v1) .. ")" end
    local frozen = regState(api, reg)
    for _, refused in ipairs({ "ownership", "weather", "", "GEOMETRY", 42, true }) do
      local ok, why = inval(store, refused)
      if ok == true or type(why) ~= "string" or why == "" then problems[#problems + 1] = "cause " .. tostring(refused) .. " was not refused by name" end
      if regState(api, reg) ~= frozen then problems[#problems + 1] = "cause " .. tostring(refused) .. " still changed the registry" end
    end
    local c2 = cause(store)
    if inval(store) ~= true or mv(store) ~= v1 + 1 then problems[#problems + 1] = "an unnamed cause did not bump by one" end
    if gen(reg) ~= gStart + 3 then problems[#problems + 1] = "three accepted invalidations did not take generation from " .. tostring(gStart) .. " to " .. tostring(gStart + 3) .. " (" .. tostring(gen(reg)) .. ")" end
    if c2 ~= "plough" then problems[#problems + 1] = "the refusals changed the recorded cause to " .. tostring(c2) end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M4 NAMED: the version is MONOTONIC over a run of membership transitions and "
  .. "SURVIVES a save and load of the bundle, so a restored registry cannot be mistaken for an "
  .. "older mask: the final version is in the sidecar record and in all twenty layer records, "
  .. "loads back into a fresh registry as the same number, and re-serialises to identical bytes",
  chk(function()
    local api, geom, reg = newReg(2048)
    local mv, inval, setM = need(api, "membershipVersion"), need(api, "invalidateMembership"), need(api, "setMembership")
    local ser, serBundle, loadBundle = need(api, "serialise"), need(api, "serialiseBundle"), need(api, "loadBundle")
    local store = reg.stores[firstLayer()]
    setM(store, 10, 10, 3)
    local last = mv(store)
    local steps = {
      { run = function() return inval(store, "geometry") end },
      { prep = function() setM(store, 12, 12, 3) end, run = function() return setM(store, 12, 12, 4) end },
      { run = function() return inval(store, "plough") end },
      { run = function() return inval(store) end },
    }
    for i, step in ipairs(steps) do
      if step.prep then
        step.prep()
        last = mv(store)
      end
      if step.run() ~= true then error("step " .. i .. " was refused", 0) end
      if mv(store) ~= last + 1 then error("step " .. i .. " moved the version from " .. last .. " to " .. tostring(mv(store)), 0) end
      last = mv(store)
    end
    setM(store, 14, 14, 2)
    local bundle = serBundle(reg)
    if type(bundle) ~= "table" or type(bundle.membership) ~= "string" or type(bundle.layers) ~= "table" then
      error("serialiseBundle did not answer a membership record and a layer table", 0)
    end
    local problems = {}
    if headerField(bundle.membership, "mv") ~= tostring(last) then problems[#problems + 1] = "the sidecar says mv=" .. tostring(headerField(bundle.membership, "mv")) end
    for _, k in ipairs(carrierKeys()) do
      if headerField(bundle.layers[k], "mv") ~= tostring(last) then problems[#problems + 1] = k .. " says mv=" .. tostring(headerField(bundle.layers[k], "mv")) end
    end
    local _, _, fresh = newReg(2048)
    local ok, why = loadBundle(fresh, bundle)
    if ok ~= true then error("the bundle was refused by a fresh registry: " .. tostring(why), 0) end
    allEqualTo(versionsOfAll(api, fresh), last, "restored version", problems)
    if not bundleEquals(serBundle(fresh), bundle) then problems[#problems + 1] = "the restored registry does not re-serialise to the same bytes" end
    if need(api, "membershipOf")(fresh.stores[carrierKeys()[5]], 14, 14) ~= 2 then problems[#problems + 1] = "the restored membership is not visible through a sibling" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M5 NAMED: a cell's FIELD-ID REASSIGNMENT (a geometry change, not a sale) bumps the "
  .. "version exactly once for the whole registry whichever layer's store it is made through, "
  .. "records cause 'geometry', and moves the generation by one. Re-asserting the same id is a "
  .. "complete no-op, a VALUE write moves neither counter, and the authored value survives. First "
  .. "population of an unowned cell is left unspecified for the version", chk(function()
    local api, geom, reg = newReg(2048)
    local mv, gen, cause = need(api, "membershipVersion"), need(api, "membershipGeneration"), need(api, "membershipCause")
    local setM, setV, memberOf = need(api, "setMembership"), need(api, "set"), need(api, "membershipOf")
    local keys = carrierKeys()
    local a, b = reg.stores[keys[1]], reg.stores[keys[2]]
    if not setM(a, 10, 10, 7) then error("first population refused", 0) end
    local v1, g1 = mv(a), gen(reg)
    local frozen = regState(api, reg)
    if not setM(b, 10, 10, 7) then error("an idempotent re-assert through a sibling was refused", 0) end
    if regState(api, reg) ~= frozen then error("re-asserting the same field id changed something", 0) end
    local wv = valueIn(keys[1], 0.425)
    if not setV(a, 10, 10, wv, 7) then error("an owned value write was refused", 0) end
    if mv(a) ~= v1 or gen(reg) ~= g1 then error("a value write moved a membership counter", 0) end
    if not setM(b, 10, 10, 9) then error("the reassignment was refused", 0) end
    local problems = {}
    for _, k in ipairs(keys) do
      if memberOf(reg.stores[k], 10, 10) ~= 9 then problems[#problems + 1] = k .. " did not see the new field id" end
    end
    allEqualTo(versionsOfAll(api, reg), v1 + 1, "version", problems)
    if gen(reg) ~= g1 + 1 then problems[#problems + 1] = "the generation moved by " .. tostring(gen(reg) - g1) end
    if cause(reg) ~= "geometry" then problems[#problems + 1] = "the cause is " .. tostring(cause(reg)) end
    if need(api, "get")(a, 10, 10) ~= wv then problems[#problems + 1] = "the reassignment disturbed the authored value" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M6 NAMED: grid geometry IDENTITY is split from the membership revision. After many "
  .. "membership writes and two invalidations the grid geometry tables and the header fingerprint "
  .. "are unchanged in all twenty layers and in the sidecar while the version has moved, a "
  .. "bundle at that version loads under a freshly resolved geometry, and the same bundle is "
  .. "REFUSED under a different grid by name with the other registry left untouched", chk(function()
    local api, geom, reg = newReg(2048)
    local mv, inval, ser = need(api, "membershipVersion"), need(api, "invalidateMembership"), need(api, "serialise")
    local keys = carrierKeys()
    local a = reg.stores[keys[1]]
    local want = "soilFine2m:1;terrain=2048;cell=2;dim=1024;origin=CENTRED"
    local dump0 = deepDump(a.geom)
    if fingerprintOf(ser(a)) ~= want then error("the header fingerprint is " .. tostring(fingerprintOf(ser(a))) .. ", not the independent one", 0) end
    for i = 0, 40 do need(api, "setMembership")(a, i, 5, 1 + (i % 4)) end
    for _, c in ipairs(CAUSES) do inval(a, c) end
    need(api, "setMembership")(a, 3, 3, 2)
    if mv(a) == 1 then error("the version did not move, so the split proves nothing", 0) end
    local problems = {}
    for _, k in ipairs(keys) do
      local s = reg.stores[k]
      if deepDump(s.geom) ~= dump0 then problems[#problems + 1] = k .. " grid geometry changed with membership" end
      if fingerprintOf(ser(s)) ~= want then problems[#problems + 1] = k .. " fingerprint moved with membership" end
    end
    local bundle = need(api, "serialiseBundle")(reg)
    if fingerprintOf(bundle.membership) ~= want then problems[#problems + 1] = "the sidecar fingerprint is " .. tostring(fingerprintOf(bundle.membership)) end
    local fresh = select(3, newReg(2048))
    local ok, why = need(api, "loadBundle")(fresh, bundle)
    if ok ~= true then problems[#problems + 1] = "the bundle was refused under the same grid: " .. tostring(why) end
    local other = select(3, newReg(4096))
    local frozen = regState(api, other)
    local no, nwhy = api.loadBundle(other, bundle)
    if no == true or type(nwhy) ~= "string" or not nwhy:find("GEOMETRY_MISMATCH", 1, true) then
      problems[#problems + 1] = "the bundle was not refused under a different grid by name: " .. tostring(nwhy)
    end
    if regState(api, other) ~= frozen then problems[#problems + 1] = "the refused bundle changed the other registry" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M7 NAMED: invalidating a whole registry is ALL OR NONE and ONE transition. A valid "
  .. "cause moves every store's version by exactly ONE (not by twenty), the generation by one, "
  .. "records the cause once, drops every owner, leaves every value, and rebinds all twenty "
  .. "layer records to the new (mv, mg). An unknown cause, the permission cause and no registry "
  .. "are each refused by name and leave every store, the sidecar and the permission revision "
  .. "byte for byte as they were", chk(function()
    local api, geom, reg = newReg(2048)
    local all, mv, gen = need(api, "invalidateMembershipAll"), need(api, "membershipVersion"), need(api, "membershipGeneration")
    local cause, ser, owned = need(api, "membershipCause"), need(api, "serialise"), need(api, "countOwned")
    populate(api, reg, 8, true)
    local keys = carrierKeys()
    if #keys ~= #defs then error("the registry holds " .. #keys .. " stores", 0) end
    local layersBefore = deepDump(reg.layers)
    local values0 = valueDump(api, reg, 8)
    local v0, g0 = mv(reg.stores[keys[1]]), gen(reg)
    local frozen = regState(api, reg)
    for _, refused in ipairs({ "weather", "ownership" }) do
      local ok, why = all(reg, refused)
      if ok == true or type(why) ~= "string" or why == "" then error("cause " .. refused .. " was not refused by name", 0) end
      if regState(api, reg) ~= frozen then error("the refused cause " .. refused .. " still changed the registry", 0) end
    end
    local nilReg, nwhy = all(nil, "plough")
    if nilReg == true or type(nwhy) ~= "string" then error("no registry was not refused by name", 0) end
    if all(reg, "plough") ~= true then error("a valid cause was refused", 0) end
    local problems = {}
    allEqualTo(versionsOfAll(api, reg), v0 + 1, "version", problems)
    if gen(reg) ~= g0 + 1 then problems[#problems + 1] = "generation " .. tostring(gen(reg)) .. " is not " .. (g0 + 1) end
    if cause(reg) ~= "plough" then problems[#problems + 1] = "cause is " .. tostring(cause(reg)) end
    if owned(reg) ~= 0 then problems[#problems + 1] = "owners remain in the sidecar" end
    for _, k in ipairs(keys) do
      local blob = ser(reg.stores[k])
      if cause(reg.stores[k]) ~= "plough" then problems[#problems + 1] = k .. " cause is " .. tostring(cause(reg.stores[k])) end
      if owned(reg.stores[k]) ~= 0 then problems[#problems + 1] = k .. " kept owners" end
      if headerField(blob, "mv") ~= tostring(v0 + 1) or headerField(blob, "mg") ~= tostring(g0 + 1) then
        problems[#problems + 1] = k .. " record is bound to mv=" .. tostring(headerField(blob, "mv")) .. " mg=" .. tostring(headerField(blob, "mg"))
      end
    end
    local side = need(api, "serialiseMembership")(reg)
    if headerField(side, "mv") ~= tostring(v0 + 1) or headerField(side, "mg") ~= tostring(g0 + 1) then
      problems[#problems + 1] = "the sidecar record is at mv=" .. tostring(headerField(side, "mv")) .. " mg=" .. tostring(headerField(side, "mg"))
    end
    if valueDump(api, reg, 8) ~= values0 then problems[#problems + 1] = "an authored value was lost" end
    if deepDump(reg.layers) ~= layersBefore then problems[#problems + 1] = "the layer list changed" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M8 NAMED: there is ONE canonical field-membership sidecar. The registry and all "
  .. "twenty stores answer the SAME table (and a second registry answers its own), membership "
  .. "written through one layer is owned and usable by every sibling with no call of their own, "
  .. "and NO layer holds an owner map of its own: after 64 membership writes every layer record "
  .. "is still a header with no tile body and grew only by its binding digits, while the one "
  .. "sidecar record carries the tiles", chk(function()
    local api, geom, reg = newReg(2048)
    local sc = sidecarOf(api, reg)
    local keys = carrierKeys()
    local problems = {}
    for _, k in ipairs(keys) do
      if not rawequal(sidecarOf(api, reg.stores[k]), sc) then problems[#problems + 1] = k .. " has a sidecar of its own" end
    end
    local other = select(3, newReg(2048))
    if rawequal(sidecarOf(api, other), sc) then problems[#problems + 1] = "two registries share one sidecar table" end
    local ser, owned = need(api, "serialise"), need(api, "countOwned")
    local before = {}
    for _, k in ipairs(keys) do before[k] = ser(reg.stores[k]) end
    local sideBefore = need(api, "serialiseMembership")(reg)
    populate(api, reg, 64, false)
    for _, k in ipairs(keys) do
      local after = ser(reg.stores[k])
      local parts = splitRecord(after)
      if not parts or parts.body ~= "" or parts.prev ~= "" then problems[#problems + 1] = k .. " record carries a body after a membership-only write" end
      if headerField(after, "o") ~= "0" then problems[#problems + 1] = k .. " header declares owner tiles o=" .. tostring(headerField(after, "o")) end
      if #after - #before[k] > 3 then problems[#problems + 1] = k .. " grew by " .. (#after - #before[k]) .. " bytes for 64 shared membership cells" end
      if owned(reg.stores[k]) ~= 64 then problems[#problems + 1] = k .. " counts " .. tostring(owned(reg.stores[k])) .. " owners, not 64" end
    end
    local side = need(api, "serialiseMembership")(reg)
    local sp = splitRecord(side)
    if not sp or sp.body == "" or headerField(side, "o") == "0" then problems[#problems + 1] = "the sidecar record carries no membership" end
    if #side <= #sideBefore then problems[#problems + 1] = "the sidecar record did not grow" end
    local setV, get = need(api, "set"), need(api, "get")
    local sibling = reg.stores[keys[#keys]]
    local v = valueIn(keys[#keys], 0.6)
    if setV(sibling, 6, 5, v, 1 + (6 % 4)) ~= true then problems[#problems + 1] = "a sibling refused the owning field written through another layer" end
    if get(sibling, 6, 5) ~= v then problems[#problems + 1] = "the sibling lost that value" end
    if setV(sibling, 7, 5, v, 1) ~= false then problems[#problems + 1] = "a sibling accepted the wrong field for a shared cell" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M9 NAMED: field ids are bounded by the width the MAP declares for the sidecar, not "
  .. "by an invented constant. By default 8 channels (the FarmlandManager bit-vector default): id "
  .. "255 is accepted and 256, 0, -1, 1.5 and a string are REFUSED by name. A map declaring 12 "
  .. "channels accepts 4095 and refuses 4096, and 5 channels accepts 31 and refuses 32. A "
  .. "nonsense width (zero, negative, fractional, text, a boolean, infinite, or wider than the 53 "
  .. "bits a Lua number holds exactly) builds nothing. The logical membership capacity stays dim*dim and a write "
  .. "beyond it is refused whole", chk(function()
    local problems = {}
    local function widthCase(opts, okId, badId, label)
      local api, geom, reg = newReg(2048, nil, opts)
      local setM, owned = need(api, "setMembership"), need(api, "countOwned")
      local store = reg.stores[firstLayer()]
      local want = (opts and opts.membershipChannels) or 8
      if headerField(need(api, "serialiseMembership")(reg), "ch") ~= tostring(want) then
        problems[#problems + 1] = label .. " sidecar declares ch=" .. tostring(headerField(api.serialiseMembership(reg), "ch"))
      end
      if setM(store, 1, 1, okId) ~= true then problems[#problems + 1] = label .. " refused its largest id " .. okId end
      local frozen = regState(api, reg)
      for _, bad in ipairs({ badId, 0, -1, 1.5, "7" }) do
        local ok, why = setM(store, 2, 2, bad)
        if ok ~= false then problems[#problems + 1] = label .. " accepted id " .. tostring(bad) end
        if bad == badId and (type(why) ~= "string" or why == "") then problems[#problems + 1] = label .. " refused the over-range id " .. tostring(bad) .. " without a named reason" end
        if regState(api, reg) ~= frozen then problems[#problems + 1] = label .. " id " .. tostring(bad) .. " changed the registry" end
      end
      if owned(reg) ~= 1 then problems[#problems + 1] = label .. " owns " .. tostring(owned(reg)) .. " cells, not 1" end
    end
    widthCase(nil, 255, 256, "default width")
    widthCase({ membershipChannels = 12 }, 4095, 4096, "12 channels")
    widthCase({ membershipChannels = 5 }, 31, 32, "5 channels")
    local api = realApi()
    local geom = need(api, "resolveGeometry")(2048)
    for _, bad in ipairs({ 0, -1, 2.5, "8", true, 54, 1e9, math.huge }) do
      local reg, why = need(api, "newAuthorityStores")(geom, nil, { membershipChannels = bad })
      if reg ~= nil or type(why) ~= "string" or why == "" then problems[#problems + 1] = "width " .. tostring(bad) .. " built a registry" end
    end
    local _, _, reg = newReg(2048)
    local setM, owned = need(api, "setMembership"), need(api, "countOwned")
    if need(api, "ownerBudget")(reg) ~= 1024 * 1024 or need(api, "ownerBudget")(reg.stores[firstLayer()]) ~= 1024 * 1024 then
      problems[#problems + 1] = "the logical membership capacity is not dim*dim"
    end
    need(api, "setOwnerBudget")(reg, 3)
    local store = reg.stores[carrierKeys()[4]]
    for i = 1, 3 do
      if setM(store, i, 1, 1) ~= true then problems[#problems + 1] = "cell " .. i .. " was refused inside the capacity" end
    end
    local frozenBundle = need(api, "serialiseBundle")(reg)
    if need(api, "isOverBudget")(store) ~= false then problems[#problems + 1] = "the store reports a fault before any refusal" end
    if setM(store, 9, 1, 1) ~= false then problems[#problems + 1] = "a write beyond the capacity was not refused" end
    local fault = need(api, "budgetFault")(store)
    if api.isOverBudget(store) ~= true or type(fault) ~= "table" or fault.reason ~= "OWNER_BUDGET_EXCEEDED" then
      problems[#problems + 1] = "the refusal raised no visible OWNER_BUDGET_EXCEEDED fault"
    end
    if not bundleEquals(api.serialiseBundle(reg), frozenBundle) then problems[#problems + 1] = "the refused write changed the saved bytes" end
    if api.membershipOf(store, 9, 1) ~= nil then problems[#problems + 1] = "the refused cell became a member" end
    if setM(store, 1, 1, 1) ~= true or setM(store, 2, 1, 4) ~= true then problems[#problems + 1] = "an existing cell was refused at the capacity" end
    if owned(reg) ~= 3 then problems[#problems + 1] = "the sidecar owns " .. tostring(owned(reg)) .. " cells at a capacity of 3" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M10 NAMED: a farm buying or selling farmland is a PERMISSION revision and is NOT "
  .. "membership. notePermissionChange raises the permission revision by exactly one per call and "
  .. "changes NOTHING else: not the version, not the generation, not one cell's field id, not "
  .. "the owner count, and not one byte of the sidecar or of any layer record, so no owning farm "
  .. "is encoded per 2 m cell and the same field id is still accepted for a value write. A "
  .. "malformed farmland id is refused by name. The revision is not persisted", chk(function()
    local api, geom, reg = newReg(2048)
    local note, rev = need(api, "notePermissionChange"), need(api, "permissionRevision")
    local mv, gen, owned, memberOf = need(api, "membershipVersion"), need(api, "membershipGeneration"), need(api, "countOwned"), need(api, "membershipOf")
    local serBundle = need(api, "serialiseBundle")
    populate(api, reg, 8, true)
    local keys = carrierKeys()
    local bytes0, v0, g0, owned0 = serBundle(reg), mv(reg.stores[keys[1]]), gen(reg), owned(reg)
    local r0 = rev(reg)
    if type(r0) ~= "number" then error("permissionRevision answered " .. type(r0), 0) end
    local problems = {}
    for i, farmland in ipairs({ 3, 3, 11 }) do
      if note(reg, farmland) ~= true then problems[#problems + 1] = "permission change " .. i .. " was refused" end
      if rev(reg) ~= r0 + i then problems[#problems + 1] = "revision is " .. tostring(rev(reg)) .. " after change " .. i .. ", not " .. (r0 + i) end
    end
    allEqualTo(versionsOfAll(api, reg), v0, "version", problems)
    if gen(reg) ~= g0 then problems[#problems + 1] = "the generation moved to " .. tostring(gen(reg)) end
    if owned(reg) ~= owned0 then problems[#problems + 1] = "the owner count moved to " .. tostring(owned(reg)) end
    for i = 0, 7 do
      if memberOf(reg.stores[keys[(i % #keys) + 1]], i, 5) ~= 1 + (i % 4) then problems[#problems + 1] = "cell " .. i .. " changed its field id" end
    end
    if not bundleEquals(serBundle(reg), bytes0) then problems[#problems + 1] = "a permission change altered the serialised bytes" end
    local wv = valueIn(keys[2], 0.7)
    if need(api, "set")(reg.stores[keys[2]], 2, 5, wv, 1 + (2 % 4)) ~= true then problems[#problems + 1] = "the unchanged field id was refused after a permission change" end
    local r1 = rev(reg)
    local frozen = regState(api, reg)
    for _, bad in ipairs({ 0, -1, 1.5, "3" }) do
      local ok, why = note(reg, bad)
      if ok == true or type(why) ~= "string" or why == "" then problems[#problems + 1] = "farmland id " .. tostring(bad) .. " was not refused by name" end
    end
    local ok2, why2 = note(reg)
    if ok2 == true or type(why2) ~= "string" then problems[#problems + 1] = "no farmland id was not refused by name" end
    if rev(reg) ~= r1 or regState(api, reg) ~= frozen then problems[#problems + 1] = "a refused permission change changed the registry" end
    local fresh = select(3, newReg(2048))
    if need(api, "loadBundle")(fresh, bytes0) ~= true then problems[#problems + 1] = "the bundle did not load into a fresh registry" end
    if rev(fresh) ~= rev(select(3, newReg(2048))) then problems[#problems + 1] = "a permission revision was restored from a save" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-M11 NAMED: loading a bundle keeps the ONE canonical sidecar. The sidecar the registry "
  .. "names is the SAME object before and after the load (it is changed in place, not replaced), "
  .. "every store reaches that same object, a store handle taken BEFORE the load reaches it too "
  .. "and answers the LOADED membership and not the membership it held before. A load never leaves "
  .. "two sidecars alive, so no consumer holding a store can read a stale field-membership map",
  chk(function()
    local api, geom, reg = newReg(2048)
    local src = select(3, newReg(2048))
    populate(api, src, 8, true)
    local keys = carrierKeys()
    local setM, memberOf = need(api, "setMembership"), need(api, "membershipOf")
    if setM(reg.stores[keys[1]], 20, 5, 2) ~= true then error("the old membership was refused", 0) end
    local before = sidecarOf(api, reg)
    local oldHandle = reg.stores[keys[3]]
    if sidecarOf(api, oldHandle) ~= before then error("the setup sidecars already differ", 0) end
    if memberOf(oldHandle, 20, 5) ~= 2 then error("the old handle does not hold the old membership", 0) end
    local ok, why = need(api, "loadBundle")(reg, need(api, "serialiseBundle")(src))
    if ok ~= true then error("the bundle was refused: " .. tostring(why), 0) end
    local problems = {}
    local after = sidecarOf(api, reg)
    if after ~= before then problems[#problems + 1] = "the load replaced the sidecar object instead of changing it in place" end
    for _, k in ipairs(keys) do
      if sidecarOf(api, reg.stores[k]) ~= after then problems[#problems + 1] = k .. " reaches another sidecar after the load" end
    end
    if sidecarOf(api, oldHandle) ~= after then problems[#problems + 1] = "a store handle taken before the load reaches another sidecar" end
    if memberOf(oldHandle, 3, 5) ~= 1 + (3 % 4) then problems[#problems + 1] = "the old handle does not answer the loaded membership" end
    if memberOf(oldHandle, 20, 5) ~= nil then problems[#problems + 1] = "the old handle still answers the membership it held before the load" end
    return noProblems(problems)
  end))

-- =========================================================================================
-- L. Record version, the sidecar binding, and legacy input
-- =========================================================================================
-- The store's record version moves g3 to g4. A g3 record was never shipped to players, so a
-- valid top-level g3 is REFUSED BY NAME before any store is touched, is never rewritten as g4,
-- and its discovery REOPENS migration instead of being read. The PUBLIC legacy input (the old
-- coarse zoneData and ledger values, imported through beginImport and commitImport) is a
-- different thing and must not be mistaken for it, in either direction.
--
-- A registry layer record carries no owner map. It is BOUND to the one shared membership
-- sidecar by that sidecar's version and generation (mv= and mg=), and a layer record that does
-- not match the live sidecar is refused (MEMBERSHIP_BINDING), as is a bundle whose records were
-- saved at different sidecar generations (a torn save). Loading is all or none.
--
-- A scenario `sc` is a bundle of closures over ONE registry, so the same auditors run against
-- the real module and against the in-file fakes in group F:
--   sc.load(blob), sc.loadInto(slot, blob)  -> store, or nil and a reason
--   sc.snapshot()                           -> canonical dump of every store AND the sidecar
--   sc.state()                              -> { reopened = boolean, discovered = table }
--   sc.records()                            -> the serialised bytes of every store and the sidecar
--   sc.legacyImport()                       -> cells applied, or nil and a reason
local function versionsIn(rec)
  local out = { versionOf(rec) }
  local parts = splitRecord(rec)
  if parts and parts.prev ~= "" then out[#out + 1] = versionOf(parts.prev) end
  return out
end

-- The membership every fixture record was saved against: six cells of field 7 in one row.
-- Replaying it into a scenario registry puts that registry's sidecar at the SAME (mv, mg), so a
-- fixture layer record binds to it. Which layer's store makes the writes does not matter.
local FIXTURE_CELLS = 6

local function seedMembership(api, reg, layer)
  for i = 0, FIXTURE_CELLS - 1 do
    if not api.setMembership(reg.stores[layer], 10 + i, 10, 7) then error("fixture membership refused", 0) end
  end
end

local function realScenario(layer, seeded)
  local api, geom, reg = newReg(2048)
  local load, mstate, ser = need(api, "loadRecord"), need(api, "migrationState"), need(api, "serialise")
  local sc = { api = api, geom = geom, reg = reg, layer = layer }
  -- A seeded scenario is at COMMITTED generation 1, the generation every fixture layer record was
  -- sealed at, because a single layer record joins a registry only as a member of the live
  -- sidecar's own generation (see T9). openGeneration moves the whole bundle to generation 2.
  if seeded then
    seedMembership(api, reg, layer)
    if need(api, "commitBundle")(reg) ~= true then error("the scenario bundle did not commit", 0) end
  end
  function sc.openGeneration()
    if need(api, "beginBundle")(reg) ~= true then error("the scenario could not open generation 2", 0) end
  end
  function sc.loadInto(slot, blob) return load(reg, slot, blob) end
  function sc.load(blob) return load(reg, layer, blob) end
  function sc.snapshot() return regState(api, reg) end
  function sc.state()
    local m = mstate(reg)
    if type(m) ~= "table" or type(m.reopened) ~= "boolean" or type(m.discovered) ~= "table" then
      error("migrationState did not return { reopened = boolean, discovered = table }", 0)
    end
    return m
  end
  function sc.records()
    local out = {}
    for _, k in ipairs(sortedKeys(reg.stores)) do out[#out + 1] = ser(reg.stores[k]) end
    out[#out + 1] = need(api, "serialiseMembership")(reg)
    return out
  end
  function sc.legacyImport()
    local store = reg.stores[layer]
    for gx = 0, 19 do
      for gz = 0, 19 do
        if not api.setMembership(store, gx, gz, 7) then return nil, "setup membership refused" end
      end
    end
    local session, why = need(api, "beginImport")(store, { fieldId = 7, layer = layer, coarseSize = 40,
      origin = "CENTRED", gridSource = "savegame.schema:v12;mapEra=4x" })
    if type(session) ~= "table" then return nil, "beginImport refused: " .. tostring(why) end
    api.addLegacyCell(session, 0, 0, 11.5)
    return need(api, "commitImport")(store, session)
  end
  return sc
end

-- The same scenario, but the thing loaded is a whole BUNDLE (the sidecar record and all twenty
-- layer records), loaded all or none.
local function bundleScenario()
  local sc = realScenario(carrierKeys()[1], false)
  function sc.load(bundle) return sc.api.loadBundle(sc.reg, bundle) end
  return sc
end

-- A genuine, correctly sealed populated g4 layer record made through the real API from a source
-- registry, and the pair of a committed generation plus its successor, which carries the first
-- one as its previous. Returns the record, the store it came from and the source registry.
local function g4Fixture(layer, withPrevious)
  local api, geom, src = newReg(2048)
  seedMembership(api, src, layer)
  local s = src.stores[layer]
  for i = 0, FIXTURE_CELLS - 1 do
    if not api.set(s, 10 + i, 10, valueIn(layer, 0.30 + i * 0.05), 7) then error("fixture write refused", 0) end
  end
  need(api, "commitGeneration")(s)
  if not withPrevious then return api.serialise(s), s, src end
  local two = need(api, "beginGeneration")(s)
  if type(two) ~= "table" then error("fixture: beginGeneration refused", 0) end
  if not api.set(two, 10, 10, valueIn(layer, 0.95), 7) then error("fixture: second generation write refused", 0) end
  return api.serialise(two), two, src
end

-- Bundles for the torn-save rows: B1 is saved at the fixture membership, B2 one membership write
-- later (so its sidecar generation is one higher), both with real values in two layers.
local function twoBundles()
  local api, geom, src = newReg(2048)
  local keys = carrierKeys()
  seedMembership(api, src, keys[1])
  for j = 1, 2 do
    for i = 0, FIXTURE_CELLS - 1 do
      if not api.set(src.stores[keys[j]], 10 + i, 10, valueIn(keys[j], 0.35 + i * 0.05), 7) then error("fixture value refused", 0) end
    end
  end
  local b1 = need(api, "serialiseBundle")(src)
  if not api.setMembership(src.stores[keys[3]], 40, 40, 5) then error("fixture membership refused", 0) end
  local b2 = api.serialiseBundle(src)
  if headerField(b1.membership, "mg") == headerField(b2.membership, "mg") then error("the two bundles are at one generation", 0) end
  return b1, b2, api
end

local function copyBundle(b)
  local out = { membership = b.membership, layers = {} }
  for k, v in pairs(b.layers) do out.layers[k] = v end
  return out
end

local function g3Anywhere(sc)
  local bad = {}
  for i, rec in ipairs(sc.records()) do
    for _, v in ipairs(versionsIn(rec)) do
      if v == "g3" then bad[#bad + 1] = "stored record " .. i .. " carries g3" end
    end
  end
  return bad
end

-- THE refusal auditor. Returns a list of problems, empty when the refusal was clean.
--   opts.reason   substring the reason must contain
--   opts.reopens  true: migration must be reopened by this load; false: must stay closed
--   opts.notG3    the reason must not mention g3 at all (legacy input is not a g3 record)
local function auditRefusal(sc, blob, opts)
  local problems = {}
  local before = sc.snapshot()
  local s0 = sc.state()
  local got, why = sc.load(blob)
  local after = sc.snapshot()
  if got ~= nil then problems[#problems + 1] = "the input was ACCEPTED" end
  if type(why) ~= "string" or not why:find(opts.reason, 1, true) then
    problems[#problems + 1] = "reason " .. tostring(why) .. " does not name " .. opts.reason
  end
  if opts.notG3 and type(why) == "string" and why:find("g3", 1, true) then
    problems[#problems + 1] = "the reason " .. why .. " mistakes legacy input for a g3 record"
  end
  if after ~= before then problems[#problems + 1] = "a store or the sidecar was MUTATED by the refused load" end
  local s1 = sc.state()
  if opts.reopens == true and (s1.reopened ~= true or s0.reopened == true) then
    problems[#problems + 1] = "migration was not reopened by this load"
  end
  if opts.reopens == false and (s1.reopened ~= false or next(s1.discovered) ~= nil) then
    problems[#problems + 1] = "migration was reopened or a discovery was recorded"
  end
  for _, p in ipairs(g3Anywhere(sc)) do problems[#problems + 1] = p end
  local got2, why2 = sc.load(blob)
  if got2 ~= nil or why2 ~= why then problems[#problems + 1] = "a second identical load answered differently" end
  if sc.snapshot() ~= after then problems[#problems + 1] = "a second identical load changed a store" end
  if opts.reopens == true and sc.state().reopened ~= true then problems[#problems + 1] = "the reopen did not stick" end
  return problems
end

local function auditLegacyImport(sc)
  local problems = {}
  local n, why = sc.legacyImport()
  if type(n) ~= "number" or n <= 0 then
    problems[#problems + 1] = "the public legacy import was refused: " .. tostring(why)
  end
  local st = sc.state()
  if st.reopened ~= false or next(st.discovered) ~= nil then
    problems[#problems + 1] = "the public legacy import reopened migration, as if it were a g3 record"
  end
  for _, p in ipairs(g3Anywhere(sc)) do problems[#problems + 1] = p end
  return problems
end

local function layerPair() local k = carrierKeys(); return k[1], k[#k] end

T.ok("2M-P2B-L1 NAMED: a valid TOP-LEVEL g3 record is REFUSED BY NAME as RECORD_VERSION:g3, "
  .. "before any store mutation, for an empty slot and for a slot already holding a good g4 "
  .. "store, with a clean and with an unreadable body (so the body is never read), and it is "
  .. "never rewritten as g4 and reopens migration", chk(function()
    local layer = layerPair()
    local good = g4Fixture(layer, false)
    if versionOf(good) ~= "g4" then error("the fixture is not a g4 record", 0) end
    local g3 = toVersion(good, "g3")
    local parts = splitRecord(g3)
    local garbled = reseal({ prefix = parts.prefix, body = string.rep("x", #parts.body), prev = "" })
    local problems = {}
    for _, case in ipairs({ { "clean g3", g3, false }, { "unreadable g3", garbled, false },
        { "clean g3 over a good store", g3, true } }) do
      local sc = realScenario(layer, true)
      if case[3] and not sc.load(good) then error("could not preload the good g4 record", 0) end
      for _, p in ipairs(auditRefusal(sc, case[2], { reason = "RECORD_VERSION:g3", reopens = true })) do
        problems[#problems + 1] = case[1] .. ": " .. p
      end
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L2 NAMED: a g4 record whose NESTED previous generation is g3 is refused WHOLE by "
  .. "name (PREVIOUS_INVALID:RECORD_VERSION:g3), with no store mutated, and it also reopens "
  .. "migration, because a g3 rollback copy is a deployed g3 record. This takes the addendum's "
  .. "'refused or quarantined' as REFUSED", chk(function()
    local layer = layerPair()
    local pair = g4Fixture(layer, true)
    if versionOf(pair) ~= "g4" or splitRecord(pair).prev == "" then error("the fixture has no nested previous", 0) end
    local nested = nestedToVersion(pair, "g3")
    if versionOf(nested) ~= "g4" or versionOf(splitRecord(nested).prev) ~= "g3" then
      error("the nested fixture is not a g4 outer around a g3 previous", 0)
    end
    local problems = {}
    for _, p in ipairs(auditRefusal(realScenario(layer, true), nested,
        { reason = "PREVIOUS_INVALID:RECORD_VERSION:g3", reopens = true })) do
      problems[#problems + 1] = p
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L3 NAMED: a VALID g4 current with a valid g4 previous loads, is installed in its "
  .. "slot still consulting the ONE shared sidecar, serialises to the SAME bytes it was loaded "
  .. "from, keeps its previous generation byte for byte, reads its values, leaves every other "
  .. "slot and the sidecar alone and does not reopen migration", chk(function()
    local layer, other = layerPair()
    local sc = realScenario(layer, true)
    sc.openGeneration()
    local pair, source = g4Fixture(layer, true)
    local prev = splitRecord(pair).prev
    if prev == "" or versionOf(pair) ~= "g4" or versionOf(prev) ~= "g4" then error("the fixture is not g4 over g4", 0) end
    local otherBefore = deepDump(sc.reg.stores[other])
    local sideBefore = need(sc.api, "serialiseMembership")(sc.reg)
    local got, why = sc.load(pair)
    if type(got) ~= "table" then error("a valid g4 pair was refused: " .. tostring(why), 0) end
    local problems = {}
    if sc.reg.stores[layer] ~= got then problems[#problems + 1] = "the loaded store is not installed in its slot" end
    if not rawequal(sidecarOf(sc.api, got), sidecarOf(sc.api, sc.reg)) then problems[#problems + 1] = "the loaded store has a sidecar of its own" end
    if sc.api.serialise(got) ~= pair then problems[#problems + 1] = "the round trip changed the bytes" end
    if sc.api.previousGeneration(got) ~= prev then problems[#problems + 1] = "the previous generation changed" end
    if sc.api.get(got, 10, 10) ~= valueIn(layer, 0.95) or sc.api.get(got, 10, 10) ~= sc.api.get(source, 10, 10) then
      problems[#problems + 1] = "the current value is wrong"
    end
    local kept = sc.api.get(got, 12, 10)
    if kept == nil or kept ~= sc.api.get(source, 12, 10) then
      problems[#problems + 1] = "an unchanged value was lost or altered"
    end
    local back = sc.api.parse(sc.geom, prev, layer, true)
    if type(back) ~= "table" or sc.api.get(back, 10, 10) ~= valueIn(layer, 0.30) then problems[#problems + 1] = "the previous record does not read back" end
    if deepDump(sc.reg.stores[other]) ~= otherBefore then problems[#problems + 1] = "another slot changed" end
    if sc.api.serialiseMembership(sc.reg) ~= sideBefore then problems[#problems + 1] = "loading a layer record changed the sidecar" end
    if sc.api.membershipOf(got, 12, 10) ~= 7 then problems[#problems + 1] = "the loaded layer does not see the shared membership" end
    local st = sc.state()
    if st.reopened ~= false or next(st.discovered) ~= nil then problems[#problems + 1] = "a valid g4 reopened migration" end
    for _, p in ipairs(g3Anywhere(sc)) do problems[#problems + 1] = p end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L4 NAMED: the PUBLIC legacy input is distinguished from an unshipped g3. A coarse "
  .. "table and legacy-looking text are refused as what they are (not a record, not g3), do not "
  .. "reopen migration and touch nothing, while the real beginImport and commitImport route "
  .. "still applies its cells on a g4 store without reopening migration", chk(function()
    local layer = layerPair()
    local problems = {}
    local legacyTable = { zone = { [1] = { N = 11.5 }, [2] = { N = 12.5 } }, cellSize = 40 }
    for _, p in ipairs(auditRefusal(realScenario(layer), legacyTable,
        { reason = "NO_RECORD", reopens = false, notG3 = true })) do
      problems[#problems + 1] = "table: " .. p
    end
    for _, p in ipairs(auditRefusal(realScenario(layer), "zone(1)#N=11.5;zone(2)#N=12.5",
        { reason = "MALFORMED_HEADER", reopens = false, notG3 = true })) do
      problems[#problems + 1] = "text: " .. p
    end
    for _, p in ipairs(auditLegacyImport(realScenario(layer))) do problems[#problems + 1] = "import: " .. p end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L5 NAMED: discovery of ANY previously deployed g3 record reopens migration, per "
  .. "layer. A fresh registry is closed; a g3 for one layer reopens it and records that layer "
  .. "only; a g3 for a second layer adds it; and a later valid g4 load does NOT quietly close "
  .. "it again", chk(function()
    local a, b = layerPair()
    local sc = realScenario(a, true)
    local s0 = sc.state()
    if s0.reopened ~= false or next(s0.discovered) ~= nil then error("a fresh registry is not closed", 0) end
    local goodA = g4Fixture(a, false)
    local goodB = g4Fixture(b, false)
    sc.loadInto(a, toVersion(goodA, "g3"))
    local s1 = sc.state()
    local problems = {}
    if s1.reopened ~= true then problems[#problems + 1] = "one g3 did not reopen migration" end
    if (s1.discovered[a] or 0) < 1 then problems[#problems + 1] = "layer " .. a .. " was not recorded" end
    if s1.discovered[b] ~= nil then problems[#problems + 1] = "layer " .. b .. " was recorded before any g3 for it" end
    sc.loadInto(b, toVersion(goodB, "g3"))
    local s2 = sc.state()
    if (s2.discovered[b] or 0) < 1 or (s2.discovered[a] or 0) < 1 then problems[#problems + 1] = "the second layer was not added" end
    if not sc.loadInto(a, goodA) then problems[#problems + 1] = "a valid g4 load was refused after a g3 discovery" end
    local s3 = sc.state()
    if s3.reopened ~= true or (s3.discovered[a] or 0) < 1 then problems[#problems + 1] = "a later valid g4 load closed migration again" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L6 NAMED: versions that are not g4 are refused by their own name WITHOUT reopening "
  .. "migration (only g3 was ever deployed); a record-shaped g3 whose body is corrupt still "
  .. "reports g3 and reopens, because the version is read before the checksum; and a g3 stub "
  .. "that is not record-shaped stays a malformed header and reopens nothing", chk(function()
    local layer = layerPair()
    local good = g4Fixture(layer, false)
    local problems = {}
    for _, ver in ipairs({ "g1", "g2", "g5", "zz" }) do
      for _, p in ipairs(auditRefusal(realScenario(layer, true), toVersion(good, ver),
          { reason = "RECORD_VERSION:" .. ver, reopens = false })) do
        problems[#problems + 1] = ver .. ": " .. p
      end
    end
    local g3 = toVersion(good, "g3")
    local at = #g3 - 3
    local corrupt = g3:sub(1, at - 1) .. (g3:sub(at, at) == "9" and "8" or "9") .. g3:sub(at + 1)
    if corrupt == g3 then error("the corruption did not change the record", 0) end
    for _, p in ipairs(auditRefusal(realScenario(layer, true), corrupt, { reason = "RECORD_VERSION:g3", reopens = true })) do
      problems[#problems + 1] = "corrupt g3: " .. p
    end
    for _, p in ipairs(auditRefusal(realScenario(layer, true), "g3|", { reason = "MALFORMED_HEADER", reopens = false })) do
      problems[#problems + 1] = "g3 stub: " .. p
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L7 NAMED: a genuine g4 record for ANOTHER layer, and a g4 record that declares "
  .. "requireMembership off, are each refused by name with no store mutated and migration left "
  .. "closed. A carrier slot is a gameplay store, so a record that would make it permissive is "
  .. "not loadable (a derived consequence of S4). Both are bound correctly to the fresh sidecar, "
  .. "so the refusal is about the layer and the mode and not the binding", chk(function()
    local layer, other = layerPair()
    local problems = {}
    for _, p in ipairs(auditRefusal(realScenario(layer), buildRecord({ layer = other }),
        { reason = "LAYER_MISMATCH", reopens = false })) do
      problems[#problems + 1] = "wrong layer: " .. p
    end
    for _, p in ipairs(auditRefusal(realScenario(layer), buildRecord({ layer = layer, rm = 0 }),
        { reason = "MEMBERSHIP", reopens = false })) do
      problems[#problems + 1] = "permissive record: " .. p
    end
    local sc = realScenario(layer)
    if type(sc.load(buildRecord({ layer = layer }))) ~= "table" then
      problems[#problems + 1] = "the control record (same builder, this layer, gameplay, bound to a fresh sidecar) was refused"
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L8 NAMED: a layer record is BOUND to the shared sidecar by its version and "
  .. "generation. A record saved against the live sidecar loads; the same record resealed with "
  .. "another generation, another version, or NO binding at all (the shape a record sealed before "
  .. "the sidecar existed has), and a record saved before a later membership write, are each "
  .. "REFUSED by name as MEMBERSHIP_BINDING with no store or sidecar changed and migration left "
  .. "closed", chk(function()
    local layer = layerPair()
    local good, _, src = g4Fixture(layer, false)
    local mg, mv = tonumber(headerField(good, "mg")), tonumber(headerField(good, "mv"))
    if mg == nil or mg < 1 or mv == nil then error("the fixture is not bound to a populated sidecar", 0) end
    local problems = {}
    local control = realScenario(layer, true)
    if type(control.load(good)) ~= "table" then
      problems[#problems + 1] = "the control record (saved against this very sidecar) was refused"
    end
    local cases = {
      { "a later generation", withField(good, "mg", mg + 1) },
      { "an earlier generation", withField(good, "mg", mg - 1) },
      { "another version", withField(good, "mv", mv + 1) },
      { "no binding", withoutField(good, "mg") },
    }
    for _, case in ipairs(cases) do
      for _, p in ipairs(auditRefusal(realScenario(layer, true), case[2], { reason = "MEMBERSHIP_BINDING", reopens = false })) do
        problems[#problems + 1] = case[1] .. ": " .. p
      end
    end
    local late = realScenario(layer, true)
    if not late.api.setMembership(late.reg.stores[layer], 40, 40, 5) then error("the later membership write was refused", 0) end
    for _, p in ipairs(auditRefusal(late, good, { reason = "MEMBERSHIP_BINDING", reopens = false })) do
      problems[#problems + 1] = "saved before a later membership write: " .. p
    end
    if headerField(need(control.api, "serialise")(src.stores[layer]), "mg") ~= tostring(mg) then
      problems[#problems + 1] = "the source registry is no longer at the fixture generation"
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L9 NAMED: a bundle (the sidecar record and all twenty layer records) loads ALL OR "
  .. "NONE. A consistent bundle loads and re-serialises to the same bytes; a TORN save (one layer "
  .. "from an older generation, or the sidecar from an older generation than the layers) is "
  .. "refused by name as MEMBERSHIP_BINDING; a bundle missing a layer is refused as "
  .. "BUNDLE_INCOMPLETE; a bundle carrying a record for a non-carrier is refused as "
  .. "NOT_A_CARRIER_SLOT; a corrupt sidecar seal is refused. Every refusal leaves ALL twenty "
  .. "stores, the sidecar and the permission revision exactly as they were, so no good layer is "
  .. "installed beside a bad one", chk(function()
    local b1, b2 = twoBundles()
    local keys = carrierKeys()
    local problems = {}
    local ok = bundleScenario()
    local loaded, why = ok.load(b2)
    if loaded ~= true then error("a consistent bundle was refused: " .. tostring(why), 0) end
    if not bundleEquals(ok.api.serialiseBundle(ok.reg), b2) then problems[#problems + 1] = "a consistent bundle does not re-serialise to the same bytes" end
    for _, k in ipairs(keys) do
      if not rawequal(sidecarOf(ok.api, ok.reg.stores[k]), sidecarOf(ok.api, ok.reg)) then problems[#problems + 1] = k .. " lost the shared sidecar on load" end
    end
    if ok.api.membershipOf(ok.reg.stores[keys[7]], 40, 40) ~= 5 then problems[#problems + 1] = "the loaded membership is not visible through a sibling" end
    local tornLayer = copyBundle(b2)
    tornLayer.layers[keys[2]] = b1.layers[keys[2]]
    local tornSidecar = { membership = b1.membership, layers = b2.layers }
    local incomplete = copyBundle(b2)
    incomplete.layers[keys[5]] = nil
    local extra = copyBundle(b2)
    extra.layers.cd15 = buildRecord({ layer = "cd15", mg = tonumber(headerField(b2.membership, "mg")), mv = tonumber(headerField(b2.membership, "mv")) })
    local sealBroken = copyBundle(b2)
    sealBroken.membership = sealBroken.membership:sub(1, -2) .. (sealBroken.membership:sub(-1) == "0" and "1" or "0")
    local cases = {
      { "one torn layer", tornLayer, "MEMBERSHIP_BINDING" },
      { "an older sidecar over newer layers", tornSidecar, "MEMBERSHIP_BINDING" },
      { "a missing layer", incomplete, "BUNDLE_INCOMPLETE" },
      { "a non-carrier slot", extra, "NOT_A_CARRIER_SLOT" },
    }
    for _, case in ipairs(cases) do
      for _, p in ipairs(auditRefusal(bundleScenario(), case[2], { reason = case[3], reopens = false })) do
        problems[#problems + 1] = case[1] .. ": " .. p
      end
    end
    local sc = bundleScenario()
    local before = sc.snapshot()
    local got, bwhy = sc.load(sealBroken)
    if got ~= nil or type(bwhy) ~= "string" or bwhy == "" then problems[#problems + 1] = "a corrupt sidecar seal was not refused by name" end
    if sc.snapshot() ~= before then problems[#problems + 1] = "a corrupt sidecar seal changed the registry" end
    local nothing, nwhy = bundleScenario().load(nil)
    if nothing ~= nil or type(nwhy) ~= "string" then problems[#problems + 1] = "no bundle was not refused by name" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-L10 NAMED: the sidecar record is a record like any other. Its version is read "
  .. "first (g5 is refused by name and reopens nothing), a sidecar declaring another field-id "
  .. "width than the map declared is refused whole, a layer record in the sidecar's place and the "
  .. "sidecar in a layer's place are each refused, and a sidecar saved at a higher version than "
  .. "the layers is refused as MEMBERSHIP_BINDING. None changes the registry", chk(function()
    local b1, b2 = twoBundles()
    local keys = carrierKeys()
    local problems = {}
    local function bundleWith(side)
      local b = copyBundle(b2)
      b.membership = side
      return b
    end
    for _, p in ipairs(auditRefusal(bundleScenario(), bundleWith(toVersion(b2.membership, "g5")),
        { reason = "RECORD_VERSION:g5", reopens = false })) do
      problems[#problems + 1] = "g5 sidecar: " .. p
    end
    for _, p in ipairs(auditRefusal(bundleScenario(), bundleWith(withField(b2.membership, "ch", 12)),
        { reason = "MEMBERSHIP", reopens = false })) do
      problems[#problems + 1] = "another width: " .. p
    end
    for _, p in ipairs(auditRefusal(bundleScenario(), bundleWith(b2.layers[keys[1]]),
        { reason = "MEMBERSHIP", reopens = false })) do
      problems[#problems + 1] = "a layer record as the sidecar: " .. p
    end
    local swapped = copyBundle(b2)
    swapped.layers[keys[1]] = b2.membership
    for _, p in ipairs(auditRefusal(bundleScenario(), swapped, { reason = "LAYER", reopens = false })) do
      problems[#problems + 1] = "the sidecar as a layer record: " .. p
    end
    local ahead = bundleWith(withField(b2.membership, "mg", tonumber(headerField(b2.membership, "mg")) + 3))
    for _, p in ipairs(auditRefusal(bundleScenario(), ahead, { reason = "MEMBERSHIP_BINDING", reopens = false })) do
      problems[#problems + 1] = "a sidecar ahead of its layers: " .. p
    end
    if headerField(b1.membership, "ch") ~= "8" then problems[#problems + 1] = "the fixture sidecar does not declare the default width" end
    return noProblems(problems)
  end))

-- =========================================================================================
-- B. Budget: an overrun is all-or-none and visible, and bytes meet a MEASURED REGRESSION TARGET
-- =========================================================================================
-- THE CONTROL. The dense 8192 raster is 8192 x 8192 x 1 byte = 67,108,864 bytes per layer. It
-- is also exactly one float32 per 2 m cell of an 8x map (4096 x 4096 x 4). It is a COMPARISON
-- BASELINE and not a capacity claim: no row says a map "supports" anything. Twenty layers of
-- it would be 1,342,177,280 bytes, which is why the control is quoted per layer.
--
-- WHAT IS MEASURED, AND WHAT IS NOT. Bytes here are SERIALISED bytes under fengari, exact and
-- regime independent. No heap figure is obtainable in this harness and none is asserted.
--
-- THE FIGURE IS A MEASURED REGRESSION TARGET, NOT A MATHEMATICAL UPPER BOUND. This group
-- measures the SERIALISED COST OF ONE TILE (the unit the record is built from) at the far-edge
-- coordinates, which have the widest keys, over every value and field-id width the rows list,
-- through the store's OWN Lua 5.1 manual encoder (string.pack is stubbed to raise for this whole
-- file), and takes the MAXIMUM of the samples. A line fitted to those maxima sits on or over
-- every sample by construction and is CHECKED on a held-out set of random layouts the fit never
-- saw, so it is a REGRESSION TARGET: it catches a store that gets dearer than what was
-- measured. It proves nothing about an input nobody sampled, so no row calls it an upper bound.
-- The ONLY analytic fixed-width maximum this bar asserts is FG.tileBytes, tested EQUAL to the
-- measured tile body for the listed widths (row E8). It is not a heap figure and not a claim
-- about any other encoding.
--
-- PROPOSED, NOT RULED. The constants below, and the choice of the dense raster as the ceiling
-- for a fully-used default budget, are Barry's proposal for George and Brian to ratify or
-- replace. A ruling that changes a number changes it HERE, in one place.
local DENSE_8192 = 8192 * 8192 * 1
local WORKLOAD_SIDE = 200
local WORKLOAD_FRACTION = 0.02
local WORKLOAD_LIMIT = math.floor(WORKLOAD_FRACTION * DENSE_8192)
local DEFAULT_ENTRY_BUDGET = 4000000
local ENVELOPE_SLACK = 512 -- a TEMPORARY regression allowance for the header's moving digit counts, not a proved maximum
local TILE_SIDE = 32
local TILE_CELLS = TILE_SIDE * TILE_SIDE
local MIN_HELD_OUT = 8

-- Worst-case serialised bytes for `entries` entries spread over at most `tiles` tiles.
--   "tile"   a tile costs at most h whatever it holds (a packed tile: the cost is the width of
--            the tile, not the number of entries), so the bound is tiles * h.
--   "linear" a tile holding k entries costs at most h + k * b, so T tiles holding E entries
--            cost at most T * h + E * b, dearest with every entry alone: T = min(E, tiles).
-- `slack` is a temporary regression allowance for the record header, whose digit counts move with
-- the totals. It is NOT a proved header maximum; the exact aggregate invariant lives in group A.
local function envelopeBound(model, entries, tiles, h, b, slack)
  if model == "tile" then return tiles * h + slack end
  return math.min(entries, tiles) * h + entries * b + slack
end

-- Fits the per-tile line from SAMPLES { k = entries in the tile, cost = serialised tile bytes }.
-- Tile model: h is the MAXIMUM sample cost. Linear model: `a` is the dearest lone entry, b is
-- the steepest marginal slope over the larger samples (never below zero), h = a - b (never
-- below zero), so h + k * b covers every sample by construction.
local function envelopeFit(model, samples)
  if model == "tile" then
    local top = 0
    for _, s in ipairs(samples) do top = math.max(top, s.cost) end
    return top, 0
  end
  local a = 0
  for _, s in ipairs(samples) do
    if s.k == 1 then a = math.max(a, s.cost) end
  end
  local b = 0
  for _, s in ipairs(samples) do
    if s.k > 1 then b = math.max(b, (s.cost - a) / (s.k - 1)) end
  end
  return math.max(a - b, 0), b
end

local function isPositive(x) return type(x) == "number" and x == x and x > 0 and x < math.huge end

-- Shared by the real rows and the crafted controls. `m`:
--   label, model ("tile" | "linear"), budget (entries), tiles (map tile count), slack, dense
--   samples   { { k, cost, tags = { name = true } } }  measured, one per tile layout
--   needTags  names that at least one sample must carry (coverage of the input space)
--   held      { { entries, tiles, cost } }  held-out layouts the fit never saw
--   h, b      optional: a bound supplied from outside (a controls-only way to feed an
--             average-based figure); the real rows leave them nil and get the maximum fit
-- Returns a list of named problems.
local function auditEnvelope(m)
  local problems = {}
  local function bad(text) problems[#problems + 1] = m.label .. ": " .. text end
  for _, f in ipairs({ "budget", "tiles", "dense" }) do
    if not isPositive(m[f]) then bad(f .. " is " .. tostring(m[f]) .. ", not a positive number") end
  end
  if type(m.slack) ~= "number" or m.slack ~= m.slack or m.slack < 0 then
    bad("slack is " .. tostring(m.slack) .. ", not a non-negative number")
  end
  if m.model ~= "tile" and m.model ~= "linear" then bad("model is " .. tostring(m.model) .. ", not tile or linear") end
  if type(m.samples) ~= "table" or #m.samples == 0 then bad("no measured samples") end
  if #problems > 0 then return problems end
  local lone = false
  for i, s in ipairs(m.samples) do
    if type(s) ~= "table" or type(s.k) ~= "number" or s.k ~= math.floor(s.k) or s.k < 1 then
      bad("sample " .. i .. " has k " .. tostring(type(s) == "table" and s.k or nil) .. ", not a positive integer")
    elseif not isPositive(s.cost) then
      bad("sample " .. i .. " has cost " .. tostring(s.cost) .. ", not a positive number")
    elseif s.k == 1 then
      lone = true
    end
  end
  if #problems > 0 then return problems end
  if m.model == "linear" and not lone then bad("no lone-entry sample (k = 1), so the fixed per-tile cost is unmeasured") end
  for _, tag in ipairs(m.needTags or {}) do
    local seen = false
    for _, s in ipairs(m.samples) do
      if type(s.tags) == "table" and s.tags[tag] then seen = true; break end
    end
    if not seen then bad("coverage: no sample tagged " .. tag) end
  end
  if #problems > 0 then return problems end
  local h, b
  if m.h ~= nil or m.b ~= nil then
    h, b = m.h, m.b
    if type(h) ~= "number" or type(b) ~= "number" or h ~= h or b ~= b or h < 0 or b < 0 then
      bad("supplied h " .. tostring(h) .. " and b " .. tostring(b) .. " are not non-negative numbers")
      return problems
    end
  else
    h, b = envelopeFit(m.model, m.samples)
  end
  for i, s in ipairs(m.samples) do
    local line = (m.model == "tile") and h or (h + s.k * b)
    if s.cost > line + 1e-9 then
      bad(string.format("the bound understates measured sample %d: a tile of %d entries serialised to %.3f bytes, the bound allows %.3f",
        i, s.k, s.cost, line))
    end
  end
  if type(m.held) ~= "table" or #m.held < MIN_HELD_OUT then
    bad("no held-out layouts (" .. tostring(type(m.held) == "table" and #m.held or 0) .. ", need at least " .. MIN_HELD_OUT .. ")")
  else
    for i, hs in ipairs(m.held) do
      local cap = envelopeBound(m.model, hs.entries, hs.tiles, h, b, m.slack)
      if not isPositive(hs.cost) then
        bad("held-out layout " .. i .. " has cost " .. tostring(hs.cost) .. ", not a positive number")
      elseif hs.cost > cap then
        bad(string.format("held-out layout %d (%d entries over %d tiles) serialised to %.0f bytes, above the measured envelope %.0f",
          i, hs.entries, hs.tiles, hs.cost, cap))
      end
    end
  end
  local worst = envelopeBound(m.model, m.budget, m.tiles, h, b, m.slack)
  if worst > m.dense then
    bad(string.format("the bound at the declared budget (%d entries over %d tiles; per-tile h %.3f, per-entry b %.3f) is %.0f bytes, which exceeds the dense control %d bytes by %.2fx",
      m.budget, m.tiles, h, b, worst, m.dense, worst / m.dense))
  end
  return problems
end

T.ok("2M-P2B-C8 CONTROL the byte-bound arithmetic is pinned by independent known answers: the "
  .. "dense control is 67,108,864 bytes, equal to one float32 per cell of an 8x map, twenty "
  .. "layers of it are 1,342,177,280, the proposed workload limit is 1,342,177, the TEMPORARY "
  .. "regression allowance for the record header is 512 bytes (not a proved maximum), the per-tile "
  .. "envelope gives the hand-computed figure on each side of the tile-count knee for a tile "
  .. "bound and a linear bound, and the fit takes the MAXIMUM (clipping a negative slope at "
  .. "zero) and covers every sample it was fitted to",
  chk(function()
    if DENSE_8192 ~= 67108864 then error("dense control is " .. DENSE_8192, 0) end
    if 4096 * 4096 * 4 ~= DENSE_8192 then error("dense control is not one float32 per 8x cell", 0) end
    if DENSE_8192 * 20 ~= 1342177280 then error("twenty layers is " .. DENSE_8192 * 20, 0) end
    if WORKLOAD_LIMIT ~= 1342177 then error("workload limit is " .. WORKLOAD_LIMIT, 0) end
    if DEFAULT_ENTRY_BUDGET ~= 4000000 then error("default entry budget constant is " .. DEFAULT_ENTRY_BUDGET, 0) end
    if ENVELOPE_SLACK ~= 512 then error("envelope slack is " .. ENVELOPE_SLACK, 0) end
    if TILE_CELLS ~= 1024 then error("tile cells is " .. TILE_CELLS, 0) end
    if envelopeBound("linear", 100, 1000, 10, 20, 0) ~= 3000 then error("below the knee", 0) end
    if envelopeBound("linear", 1000, 1000, 10, 20, 0) ~= 30000 then error("at the knee", 0) end
    if envelopeBound("linear", 1500, 1000, 10, 20, 0) ~= 40000 then error("above the knee", 0) end
    if envelopeBound("linear", 0, 1000, 10, 20, 0) ~= 0 then error("zero entries", 0) end
    if envelopeBound("linear", 0, 1000, 10, 20, 512) ~= 512 then error("slack is not added", 0) end
    if envelopeBound("tile", 99999, 16, 1000, 0, 100) ~= 16100 then error("tile bound", 0) end
    local h, b = envelopeFit("linear", { { k = 1, cost = 30 }, { k = 1, cost = 28 }, { k = 2, cost = 48 }, { k = 4, cost = 100 } })
    if math.abs(b - 70 / 3) > 1e-9 or math.abs(h - (30 - 70 / 3)) > 1e-9 then error("linear fit is h " .. h .. " b " .. b, 0) end
    h, b = envelopeFit("linear", { { k = 1, cost = 30 }, { k = 3, cost = 20 } })
    if h ~= 30 or b ~= 0 then error("a negative slope was not clipped: h " .. h .. " b " .. b, 0) end
    h, b = envelopeFit("linear", { { k = 1, cost = 10 }, { k = 2, cost = 40 } })
    if h ~= 0 or b ~= 30 then error("h was not clipped at zero: h " .. h .. " b " .. b, 0) end
    h, b = envelopeFit("tile", { { k = 3, cost = 100 }, { k = 7, cost = 250 }, { k = 5, cost = 180 } })
    if h ~= 250 or b ~= 0 then error("tile fit is h " .. h .. " b " .. b, 0) end
    return true
  end))

-- -- an overrun: refused whole, visible, and nothing downsampled -----------------------------
-- A budget case `bc` is a closure interface so the SAME auditors drive the real registry and
-- the crafted fakes in group F:
--   setup(mode, n)  a fresh registry for `mode` "over" (the budget is one short of what the
--                   import needs) or "exact" (the budget is exactly what it needs), with n
--                   fresh baselines waiting in an open import session
--   attempt()       commit the session; returns cellsApplied or nil, reason
--   state()         canonical dump of everything a refusal must NOT change
--   visible()       { over, fault, faultReason, layerOver, quarantine = { reason strings } }
--   values(), baselines(), expect(i)   what an accepted import should have left
-- opts: reason (the refusal's name), flag and faultName (what the visible answers are called,
-- for the messages), layerOver (when not nil, what the PER-LAYER over-budget flag must say, so
-- a registry-level refusal is not misread as one layer running out), currentlyOver (what the
-- over flag must say AFTER the refusal; default true. A refusal that changed nothing leaves a
-- bundle that is NOT currently over, so the AGGREGATE case passes false and the receipt, not
-- the flag, carries the history).
local function auditOverrun(bc, n, opts)
  opts = opts or {}
  local reason = opts.reason or "ENTRY_BUDGET_EXCEEDED"
  local flag = opts.flag or "isOverBudget"
  local faultName = opts.faultName or "budgetFault"
  local problems = {}
  bc.setup("over", n)
  local before = bc.state()
  local revision = bc.revision and bc.revision() or nil
  local revisions = bc.revisions and bc.revisions() or nil
  local applied, why = bc.attempt()
  if applied ~= nil then
    problems[#problems + 1] = "an over-budget import reported " .. tostring(applied) .. " cells applied"
  end
  if type(why) ~= "string" or not why:find(reason, 1, true) then
    problems[#problems + 1] = "the refusal reason is " .. tostring(why) .. ", not " .. reason
  end
  if bc.state() ~= before then
    problems[#problems + 1] = "the refused import changed the store (partial apply, truncation or downsample)"
  end
  if revision ~= nil and bc.revision() ~= revision + bc.refusalRevisionDelta() then
    problems[#problems + 1] = "first refused import has unexpected runtime revision"
  end
  if revisions ~= nil then bc.checkRevisions(revisions, bc.refusalRevisionDelta(), problems, "first refused import") end
  local v = bc.visible()
  local wantOver = (opts.currentlyOver ~= false)
  if v.over ~= wantOver then
    if wantOver then
      problems[#problems + 1] = flag .. " does not say so"
    else
      problems[#problems + 1] = flag .. " reads true after a refusal that changed nothing (a historical refusal is not a currently over-budget state)"
    end
  end
  if v.fault ~= true then problems[#problems + 1] = faultName .. " is empty, so the overrun is invisible" end
  if v.fault == true and opts.faultReason ~= nil and v.faultReason ~= opts.faultReason then
    problems[#problems + 1] = faultName .. " names " .. tostring(v.faultReason) .. ", not " .. opts.faultReason
  end
  if opts.layerOver ~= nil and v.layerOver ~= opts.layerOver then
    problems[#problems + 1] = "the per-layer over-budget flag reads " .. tostring(v.layerOver) .. ", not " .. tostring(opts.layerOver)
  end
  local named = false
  for _, r in ipairs(v.quarantine or {}) do
    if type(r) == "string" and r:find(reason, 1, true) then named = true end
  end
  if not named then problems[#problems + 1] = "the quarantine list does not record the overrun by name" end
  local again, why2 = bc.attempt()
  if again ~= nil then problems[#problems + 1] = "the second attempt was accepted" end
  if type(why2) ~= "string" or not why2:find(reason, 1, true) then
    problems[#problems + 1] = "the second attempt's reason is " .. tostring(why2)
  end
  if bc.state() ~= before then problems[#problems + 1] = "the second refused attempt changed the store" end
  if revision ~= nil and bc.revision() ~= revision + 2 * bc.refusalRevisionDelta() then
    problems[#problems + 1] = "second refused import has unexpected runtime revision"
  end
  if revisions ~= nil then bc.checkRevisions(revisions, 2 * bc.refusalRevisionDelta(), problems, "second refused import") end
  return problems
end

-- At EXACTLY the budget the import is whole and nothing is flagged: the bound is inclusive.
local function auditExact(bc, n, opts)
  opts = opts or {}
  local flag = opts.flag or "isOverBudget"
  local faultName = opts.faultName or "budgetFault"
  local problems = {}
  bc.setup("exact", n)
  local applied, why = bc.attempt()
  if type(applied) ~= "number" or applied <= 0 then
    problems[#problems + 1] = "an import at exactly the budget was refused: " .. tostring(why)
    return problems
  end
  local v = bc.visible()
  if v.over == true then problems[#problems + 1] = flag .. " is set at exactly the budget" end
  if v.fault == true then problems[#problems + 1] = "a " .. faultName .. " is recorded at exactly the budget" end
  if bc.baselines() ~= n then
    problems[#problems + 1] = "baselines held " .. tostring(bc.baselines()) .. ", not " .. n
  end
  local vals = bc.values()
  for i = 1, n do
    if vals[i] == nil or vals[i] ~= bc.expect(i) then
      problems[#problems + 1] = "cell " .. i .. " reads " .. tostring(vals[i]) .. ", not " .. tostring(bc.expect(i))
    end
  end
  return problems
end

-- The membership for the import below: every fine cell the legacy cells cover, in field 7,
-- written through the layer's own store (the registry shares it with every sibling).
local function seedImportMembership(api, store, n)
  for gx = 0, 2 * n - 1 do
    for gz = 0, 1 do
      if not need(api, "setMembership")(store, gx, gz, 7) then error("ownership setup refused", 0) end
    end
  end
end

local function openImport(api, store, layer, n, expectFn)
  local session, why = need(api, "beginImport")(store, { fieldId = 7, layer = layer, coarseSize = 4,
    origin = "CENTRED", gridSource = "savegame.schema:v12;mapEra=4x" })
  if session == nil then error("beginImport refused: " .. tostring(why), 0) end
  for i = 1, n do
    if not need(api, "addLegacyCell")(session, i - 1, 0, expectFn(i)) then error("addLegacyCell refused", 0) end
  end
  return session
end

local function bundleText(api, reg)
  local b = need(api, "serialiseBundle")(reg)
  if type(b) ~= "table" or type(b.layers) ~= "table" then error("serialiseBundle answered " .. type(b), 0) end
  local out = { tostring(b.membership) }
  for _, k in ipairs(carrierKeys()) do out[#out + 1] = k .. "=" .. tostring(b.layers[k]) end
  return table.concat(out, "\n")
end

local function quarantineReasons(api, store)
  local out = {}
  for _, q in ipairs(need(api, "quarantinedImports")(store) or {}) do out[#out + 1] = q.reason end
  return out
end

-- kind "entry": the layer's own entry budget is one short of, or exactly, what the import adds.
-- kind "aggregate": the registry's one aggregate serialised-byte budget is one short of, or
-- exactly, the bytes the whole bundle needs after the import (learned from a twin registry
-- that commits first), while every layer's own entry budget stays at its default.
local function realBudgetCase(kind)
  local layer = firstLayer()
  local bc, api, reg, store, session, count = {}, nil, nil, nil, nil, 0
  function bc.expect(i) return valueIn(layer, i / (count + 2)) end
  function bc.setup(mode, n)
    local geom
    api, geom, reg = newReg(2048)
    store, count = reg.stores[layer], n
    seedImportMembership(api, store, n)
    if kind == "entry" then
      if need(api, "setEntryBudget")(store, mode == "over" and n - 1 or n) ~= true then error("the entry budget was refused", 0) end
    else
      local tapi, _, twin = newReg(2048)
      local tstore = twin.stores[layer]
      seedImportMembership(tapi, tstore, n)
      local tsession = openImport(tapi, tstore, layer, n, bc.expect)
      if need(tapi, "commitImport")(tstore, tsession) == nil then error("the twin import was refused", 0) end
      local need_ = need(tapi, "bundleBytes")(twin)
      if not isPositive(need_) then error("bundleBytes answered " .. tostring(need_), 0) end
      if need(api, "setAggregateBudget")(reg, mode == "over" and need_ - 1 or need_) ~= true then
        error("the aggregate budget was refused", 0)
      end
    end
    session = openImport(api, store, layer, n, bc.expect)
  end
  function bc.attempt() return need(api, "commitImport")(store, session) end
  function bc.state()
    return deepDump(store, { quarantined = true, overBudget = true, fault = true, valueRevision = true })
      .. "\n" .. bundleText(api, reg) .. "\nPERMISSION=" .. tostring(need(api, "permissionRevision")(reg))
  end
  function bc.revision() return store.valueRevision end
  function bc.revisions() return budgetRevisions(reg) end
  function bc.refusalRevisionDelta() return kind == "entry" and 1 or count + 1 end
  function bc.checkRevisions(before, amount, problems, label)
    checkBudgetRevisions(reg, before, layer, amount, problems, label)
  end
  function bc.visible()
    local out = { layerOver = need(api, "isOverBudget")(store) == true, quarantine = quarantineReasons(api, store) }
    if kind == "entry" then
      out.over = out.layerOver
      local f = need(api, "budgetFault")(store)
      out.fault = f ~= nil
      out.faultReason = type(f) == "table" and f.reason or nil
    else
      out.over = need(api, "isOverAggregateBudget")(reg) == true
      local f = need(api, "aggregateBudgetFault")(reg)
      out.fault = f ~= nil
      out.faultReason = type(f) == "table" and f.reason or nil
    end
    return out
  end
  function bc.baselines() return need(api, "countBaselines")(store) end
  function bc.values()
    local out = {}
    for i = 1, count do out[i] = need(api, "get")(store, 2 * (i - 1), 0) end
    return out
  end
  return bc
end

T.ok("2M-P2B-B1 NAMED: an import that would take a layer one entry over its entry budget is "
  .. "REFUSED WHOLE and the refusal is VISIBLE. No baseline, tile, exception, unresolved record or "
  .. "owner changes (so nothing is truncated or downsampled to fit), the store says it is over "
  .. "budget with a fault record, the quarantine list names ENTRY_BUDGET_EXCEEDED, and trying "
  .. "again changes nothing. Absent today because the store does not exist, so there is no "
  .. "budget case to run (a missing store never reads as a passing all-or-none)",
  chk(function() return noProblems(auditOverrun(realBudgetCase("entry"), 5)) end))

T.ok("2M-P2B-B2 NAMED: the bound is INCLUSIVE. The same import at exactly its budget is accepted "
  .. "whole, nothing is flagged, every cell reads back its baseline value and the baseline count "
  .. "is the number sent, so B1's refusal is the bound working and not the import being broken",
  chk(function() return noProblems(auditExact(realBudgetCase("entry"), 5)) end))

T.ok("2M-P2B-B3 NAMED: the budget is PER LAYER. Setting one layer's entry budget to zero makes "
  .. "that layer refuse an owned write and record a visible fault, while every sibling keeps its "
  .. "own declared positive default, accepts the same write, and shows no flag, fault or zero "
  .. "budget. One layer running out is never every layer running out", chk(function()
    local api, geom, reg = newReg(2048)
    local setM, setV, get = need(api, "setMembership"), need(api, "set"), need(api, "get")
    local eb, setEb = need(api, "entryBudget"), need(api, "setEntryBudget")
    local over, fault = need(api, "isOverBudget"), need(api, "budgetFault")
    local keys = carrierKeys()
    local target = keys[1]
    if setEb(reg.stores[target], 0) ~= true then error("the target budget was refused", 0) end
    local problems, n = {}, 0
    for _, k in ipairs(keys) do
      n = n + 1
      local s = reg.stores[k]
      local v = valueIn(k, 0.5)
      if not setM(s, 20, 20, 7) then problems[#problems + 1] = k .. " refused the ownership write" end
      local ok = setV(s, 20, 20, v, 7)
      if k == target then
        if ok ~= false then problems[#problems + 1] = k .. " accepted a write over a zero budget" end
        if get(s, 20, 20) ~= nil then problems[#problems + 1] = k .. " stored a refused write" end
        if over(s) ~= true then problems[#problems + 1] = k .. " does not say it is over budget" end
        if fault(s) == nil then problems[#problems + 1] = k .. " has no budget fault" end
      else
        if type(eb(s)) ~= "number" or eb(s) <= 0 then problems[#problems + 1] = k .. " has no positive default budget" end
        if ok ~= true then problems[#problems + 1] = k .. " refused a write inside its own budget" end
        if get(s, 20, 20) ~= v then problems[#problems + 1] = k .. " lost its write" end
        if over(s) == true then problems[#problems + 1] = k .. " inherited the over-budget flag" end
        if fault(s) ~= nil then problems[#problems + 1] = k .. " inherited the fault" end
      end
    end
    if n ~= #defs then problems[#problems + 1] = "only " .. n .. " stores were checked" end
    return noProblems(problems)
  end))

-- -- measured serialised bytes of one tile, at the far edge, over the widths listed ----------
-- The unit measured is the serialised cost of the cells written into a tile, as the growth of
-- the record (a layer record for values, the one sidecar record for field membership) from just
-- before the writes to just after. Every sample uses a FRESH registry, so no sample's cost
-- depends on another's. Samples sit in the far-edge tile (the dearest key digits on that map);
-- the held-out layouts sit anywhere, including the far edge, and are never used to fit.
local LCG_MOD = 2147483647
local function lcg(seed)
  local s = seed
  return function() s = (s * 16807) % LCG_MOD; return s end
end
local function fracFrom(nextFn) return (nextFn() % 999983 + 0.5) / 999983.7 end

local TILE_FILLS = {
  lone   = function(lx, lz) return lx == TILE_SIDE - 1 and lz == TILE_SIDE - 1 end,
  full   = function(lx, lz) return true end,
  half   = function(lx, lz) return (lx + lz) % 2 == 0 end,
  sparse = function(lx, lz) return (lx * TILE_SIDE + lz) % 7 == 0 end,
}
local FILL_ORDER = { "lone", "full", "half", "sparse" }
local UNIFORM_FRACS = { 0.000001, 0.5, 1 / 3, 0.999999, 0.1234567890123456 }

local function tileCells(tx, tz, keep)
  local out = {}
  for lx = 0, TILE_SIDE - 1 do
    for lz = 0, TILE_SIDE - 1 do
      local id = keep(lx, lz)
      if id then out[#out + 1] = { tx * TILE_SIDE + lx, tz * TILE_SIDE + lz, id } end
    end
  end
  return out
end

-- The distinct value ranges the layers declare (about seven), one representative layer each.
local function distinctRanges()
  local seen, out = {}, {}
  for _, k in ipairs(carrierKeys()) do
    for _, d in ipairs(defs) do
      if d.key == k then
        local sig = tostring(d.minVal) .. ":" .. tostring(d.maxVal)
        if not seen[sig] then seen[sig] = true; out[#out + 1] = { key = k, sig = sig } end
      end
    end
  end
  return out
end

-- Membership first (ids as given by each cell), then the values; the cost is the layer
-- record's growth across the value writes only.
local function writeValueCells(api, store, cells, valueOf)
  local setM, setV, ser = need(api, "setMembership"), need(api, "set"), need(api, "serialise")
  for _, c in ipairs(cells) do
    if not setM(store, c[1], c[2], c[3]) then error("membership write refused at " .. c[1] .. "," .. c[2], 0) end
  end
  local before = #ser(store)
  for i, c in ipairs(cells) do
    if not setV(store, c[1], c[2], valueOf(i), c[3]) then error("value write refused at " .. c[1] .. "," .. c[2], 0) end
  end
  return #cells, #ser(store) - before
end

local function valueEnvelopeModel()
  local api = realApi()
  local samples, held = {}, {}
  local function add(layer, sig, fillName, valueTag, valueOf, fieldId)
    local _, _, reg = newReg(8192)
    local k, cost = writeValueCells(api, reg.stores[layer],
      tileCells(127, 127, function(lx, lz) return TILE_FILLS[fillName](lx, lz) and fieldId or nil end), valueOf)
    local tags = { farEdge = true, [fillName] = true, [valueTag] = true, ["range:" .. sig] = true }
    samples[#samples + 1] = { k = k, cost = cost, tags = tags }
  end
  local function uniform(layer, f) return function() return valueIn(layer, f) end end
  local function entropy(layer, seed)
    local nextFn = lcg(seed)
    return function() return valueIn(layer, fracFrom(nextFn)) end
  end
  local ranges = distinctRanges()
  local needTags = { "farEdge", "lone", "full", "half", "sparse", "uniformValue", "entropy" }
  for ri, r in ipairs(ranges) do
    needTags[#needTags + 1] = "range:" .. r.sig
    if ri == 1 then
      for _, fillName in ipairs(FILL_ORDER) do
        for _, f in ipairs(UNIFORM_FRACS) do add(r.key, r.sig, fillName, "uniformValue", uniform(r.key, f), 1) end
        add(r.key, r.sig, fillName, "entropy", entropy(r.key, 7001 + ri), 1)
      end
      add(r.key, r.sig, "full", "entropy", entropy(r.key, 7101), 255)
      add(r.key, r.sig, "lone", "entropy", entropy(r.key, 7102), 255)
    else
      for _, f in ipairs({ 0.000001, 0.5, 0.999999 }) do add(r.key, r.sig, "lone", "uniformValue", uniform(r.key, f), 1) end
      add(r.key, r.sig, "full", "entropy", entropy(r.key, 7001 + ri), 1)
    end
  end
  local nextFn = lcg(20261129)
  local keys = carrierKeys()
  for layoutNo = 1, 25 do
    local layer = keys[1 + nextFn() % #keys]
    local nTiles = 1 + nextFn() % 4
    local used, cells, left = {}, {}, 700
    for _ = 1, nTiles do
      local tx, tz = nextFn() % 128, nextFn() % 128
      if layoutNo % 5 == 0 then tx, tz = 127 - (nextFn() % 2), 127 end
      local key = tx * 128 + tz
      if not used[key] and left > 0 then
        used[key] = true
        local density = 1 + nextFn() % 60
        local fieldId = 1 + nextFn() % 255
        for _, c in ipairs(tileCells(tx, tz, function(lx, lz)
          if left > 0 and nextFn() % 100 < density then left = left - 1; return fieldId end
        end)) do cells[#cells + 1] = c end
      end
    end
    if #cells == 0 then cells = { { 0, 0, 1 } } end
    local valueOf = (nextFn() % 2 == 0) and uniform(layer, fracFrom(nextFn)) or entropy(layer, 9000 + layoutNo)
    local _, _, reg = newReg(8192)
    local n, cost = writeValueCells(api, reg.stores[layer], cells, valueOf)
    local tilesUsed = 0
    for _ in pairs(used) do tilesUsed = tilesUsed + 1 end
    held[#held + 1] = { entries = n, tiles = math.max(tilesUsed, 1), cost = cost }
  end
  local geom = need(api, "resolveGeometry")(8192)
  local _, _, probe = newReg(8192)
  return {
    label = "values", model = "linear", samples = samples, held = held, needTags = needTags,
    budget = need(api, "entryBudget")(probe.stores[keys[1]]),
    tiles = need(api, "tileCount")(geom),
    slack = ENVELOPE_SLACK, dense = DENSE_8192,
  }
end

-- The one membership sidecar: its cost per tile depends on how many distinct ids the tile holds
-- and on the width the MAP declares for them, so the patterns below cover a uniform tile of the
-- smallest id, a uniform tile of the largest id the width admits, a two-id checker, a two-id
-- boundary, several ids, every cell distinct, one lone cell, and a half-filled tile.
local SIDE_PATTERNS = {
  uniform    = function(lx, lz, maxId) return 1 end,
  uniformMax = function(lx, lz, maxId) return maxId end,
  checker    = function(lx, lz, maxId) return ((lx + lz) % 2 == 0) and 1 or 2 end,
  boundary   = function(lx, lz, maxId) return (lx < 16) and 1 or 2 end,
  several    = function(lx, lz, maxId) return 1 + (lx * 3 + lz) % 7 end,
  distinct   = function(lx, lz, maxId)
    local lk = lx * TILE_SIDE + lz
    if lk == 0 then return maxId end
    return 1 + (lk * 7919) % maxId
  end,
  lone       = function(lx, lz, maxId) if lx == TILE_SIDE - 1 and lz == TILE_SIDE - 1 then return maxId end end,
  partial    = function(lx, lz, maxId)
    local lk = lx * TILE_SIDE + lz
    if lk < 512 then return 1 + lk % 5 end
  end,
}
local SIDE_PATTERN_ORDER = { "uniform", "uniformMax", "checker", "boundary", "several", "distinct", "lone", "partial" }
local SIDE_WIDTHS = { 5, 8, 12 }

local function writeSidecarCells(api, reg, cells)
  local setM, ser = need(api, "setMembership"), need(api, "serialiseMembership")
  local store = reg.stores[firstLayer()]
  local before = #ser(reg)
  for _, c in ipairs(cells) do
    if not setM(store, c[1], c[2], c[3]) then error("membership write refused at " .. c[1] .. "," .. c[2] .. " id " .. tostring(c[3]), 0) end
  end
  return #cells, #ser(reg) - before
end

local function sidecarEnvelopeModel(size, width)
  local api = realApi()
  local maxId = math.floor(2 ^ width + 0.5) - 1
  local edge = size.tileDim - 1
  local samples, held = {}, {}
  local needTags = { "farEdge", "ch:" .. width }
  for _, name in ipairs(SIDE_PATTERN_ORDER) do
    needTags[#needTags + 1] = name
    local _, _, reg = newReg(size.terrain, nil, { membershipChannels = width })
    local k, cost = writeSidecarCells(api, reg, tileCells(edge, edge, function(lx, lz) return SIDE_PATTERNS[name](lx, lz, maxId) end))
    samples[#samples + 1] = { k = k, cost = cost, tags = { [name] = true, farEdge = true, ["ch:" .. width] = true } }
  end
  local nextFn = lcg(31337 + width + size.tileDim)
  for layoutNo = 1, 8 do
    local nTiles = 1 + nextFn() % 2
    local used, cells = {}, {}
    local density = 5 + nextFn() % 96
    local palette = {}
    for i = 1, 1 + nextFn() % 10 do palette[i] = 1 + nextFn() % maxId end
    for _ = 1, nTiles do
      local tx, tz = nextFn() % size.tileDim, nextFn() % size.tileDim
      if layoutNo % 4 == 0 then tx, tz = edge, edge - (nextFn() % 2) end
      local key = tx * size.tileDim + tz
      if not used[key] then
        used[key] = true
        for _, c in ipairs(tileCells(tx, tz, function(lx, lz)
          if nextFn() % 100 < density then return palette[1 + nextFn() % #palette] end
        end)) do cells[#cells + 1] = c end
      end
    end
    if #cells == 0 then cells = { { 0, 0, 1 } } end
    local _, _, reg = newReg(size.terrain, nil, { membershipChannels = width })
    local n, cost = writeSidecarCells(api, reg, cells)
    local tilesUsed = 0
    for _ in pairs(used) do tilesUsed = tilesUsed + 1 end
    held[#held + 1] = { entries = n, tiles = math.max(tilesUsed, 1), cost = cost }
  end
  return {
    label = "sidecar " .. size.name .. " ch=" .. width, model = "tile", samples = samples, held = held,
    needTags = needTags, budget = size.dim * size.dim, tiles = size.tiles, slack = ENVELOPE_SLACK,
    dense = size.terrain * size.terrain,
  }
end

T.ok("2M-P2B-B4 NAMED (SOURCE REGRESSION TARGET, NOT A HEAP OR RELEASE CLAIM): a realistic "
  .. "WORKLOAD stays small against the control. A fully authored and fully owned " .. WORKLOAD_SIDE
  .. " x " .. WORKLOAD_SIDE .. " block of 2 m cells (16 ha) on an 8192 m map serialises, as one "
  .. "layer record plus the one shared membership record, to at most " .. WORKLOAD_LIMIT
  .. " bytes, 2% of the 67,108,864-byte dense raster. SERIALISED bytes under fengari; no heap "
  .. "figure; the other nineteen layer records are empty and not counted. The 2% is a proposal "
  .. "for George to rule on",
  chk(function()
    local api, geom, reg = newReg(8192)
    local layer = firstLayer()
    local store = reg.stores[layer]
    local setM, setV = need(api, "setMembership"), need(api, "set")
    local n = 0
    for gx = 1000, 1000 + WORKLOAD_SIDE - 1 do
      for gz = 1000, 1000 + WORKLOAD_SIDE - 1 do
        n = n + 1
        if not setM(store, gx, gz, 7) then error("ownership write refused at cell " .. n, 0) end
        if not setV(store, gx, gz, valueIn(layer, ((n * 37) % 997 + 0.5) / 997.37), 7) then
          error("value write refused at cell " .. n, 0)
        end
      end
    end
    if need(api, "countOwned")(store) ~= n or need(api, "countKnown")(store) ~= n then
      error("the workload was not fully held, so its size would prove nothing", 0)
    end
    local layerBytes = #need(api, "serialise")(store)
    local sideBytes = #need(api, "serialiseMembership")(reg)
    local bytes = layerBytes + sideBytes
    if bytes > WORKLOAD_LIMIT then
      error(string.format("%d x %d authored and owned cells serialise to %d bytes (layer %d, membership %d), over the proposed %d (%.2f%% of the dense control)",
        WORKLOAD_SIDE, WORKLOAD_SIDE, bytes, layerBytes, sideBytes, WORKLOAD_LIMIT, bytes * 100 / DENSE_8192), 0)
    end
    return true
  end))

T.ok("2M-P2B-B5 NAMED (MEASURED REGRESSION TARGET, NOT A PROVED UPPER BOUND): the serialised "
  .. "cost of authored values stays under a target fitted to the MEASURED MAXIMUM through the "
  .. "store's own Lua 5.1 manual encoder (string.pack raises here), not to an average. One-tile "
  .. "costs are measured at the "
  .. "far-edge tile of an 8192 m map over a lone entry, a full, a half-full and a sparse tile, "
  .. "uniform values at five fractions and high-entropy values, every distinct value range the "
  .. "layers declare, and the largest field id the default width admits. A per-tile line is "
  .. "fitted to the maximum, so every sample is under it, and is then CHECKED on 25 held-out "
  .. "random layouts it never saw. At the layer's declared default entry budget over every "
  .. "tile of the map the target does not exceed the 67,108,864-byte dense control. The 512-byte "
  .. "slack is a temporary regression allowance. Serialised "
  .. "bytes under fengari, no heap figure, no full-budget build; baseline provenance bytes are "
  .. "counted by the aggregate invariant of group A, not by this row", chk(function()
    return noProblems(auditEnvelope(valueEnvelopeModel()))
  end))

T.ok("2M-P2B-B6 NAMED (MEASURED REGRESSION TARGET, NOT A PROVED UPPER BOUND): the serialised "
  .. "cost of the ONE membership sidecar meets a target fitted to the MEASURED MAXIMUM TILE "
  .. "through the store's own Lua 5.1 manual packer, because a packed tile costs by "
  .. "its width and not by how many ids it holds. For each map-declared field-id width (5, 8 and "
  .. "12 channels, the map's own number and not an invented one) on an 8192 m map and on a "
  .. "16384 m map, the far-edge tile is measured for a uniform tile of the smallest and of the "
  .. "largest id, a two-id checker, a two-id boundary, several ids, every cell distinct, a lone "
  .. "cell and a half-filled tile; the maximum, checked on held-out random tiles, times every "
  .. "tile of the map stays under the dense control for that map (terrain squared: 67,108,864 "
  .. "bytes at 8192 m, which equals the layer control, and 268,435,456 at 16384 m, a PROPOSED "
  .. "extension). Empty tiles are absent from the record. Serialised bytes under fengari, no "
  .. "heap figure", chk(function()
    local problems = {}
    for _, size in ipairs({ SIZES[2], SIZES[3] }) do
      for _, width in ipairs(SIDE_WIDTHS) do
        for _, p in ipairs(auditEnvelope(sidecarEnvelopeModel(size, width))) do problems[#problems + 1] = p end
      end
    end
    return noProblems(problems)
  end))

-- -- the accepted defaults, the aggregate budget, and empty tiles -----------------------------
-- d651ea0f replaced the old four-byte estimate with a complete
-- serialized current/previous generation bound, including all layer headers.
local PINNED_AGGREGATE = { standard = 548422992, ["8x"] = 2131664208, ["16x"] = 2286591312 }

T.ok("2M-P2B-B7 NAMED: the ACCEPTED defaults are kept, by value, on every map size. Every one "
  .. "of the twenty layer stores declares the 4,000,000 logical authored-entry budget, and the "
  .. "membership capacity is dim*dim cells (1,048,576 at 2048 m, 16,777,216 at 8192 m, "
  .. "67,108,864 at 16384 m) on the registry, on every store and in the sidecar record. A "
  .. "3,000,000 entry budget (the reduced variant V1) and a halved membership capacity (V2) fail "
  .. "this row. Neither number is lowered to make a scratch text encoding fit", chk(function()
    local problems = {}
    for _, size in ipairs(SIZES) do
      local api, geom, reg = newReg(size.terrain)
      if need(api, "cellCount")(geom) ~= size.cells then problems[#problems + 1] = size.name .. " cell count is " .. tostring(api.cellCount(geom)) end
      local want = size.dim * size.dim
      if need(api, "ownerBudget")(reg) ~= want then problems[#problems + 1] = size.name .. " registry membership capacity is " .. tostring(api.ownerBudget(reg)) .. ", not " .. want end
      if headerField(need(api, "serialiseMembership")(reg), "ob") ~= tostring(want) then
        problems[#problems + 1] = size.name .. " sidecar record declares ob=" .. tostring(headerField(api.serialiseMembership(reg), "ob"))
      end
      local n = 0
      for _, k in ipairs(carrierKeys()) do
        n = n + 1
        local s = reg.stores[k]
        if need(api, "entryBudget")(s) ~= DEFAULT_ENTRY_BUDGET then problems[#problems + 1] = size.name .. " " .. k .. " entry budget is " .. tostring(api.entryBudget(s)) .. ", not " .. DEFAULT_ENTRY_BUDGET end
        if need(api, "ownerBudget")(s) ~= want then problems[#problems + 1] = size.name .. " " .. k .. " membership capacity is " .. tostring(api.ownerBudget(s)) .. ", not " .. want end
        if headerField(need(api, "serialise")(s), "eb") ~= tostring(DEFAULT_ENTRY_BUDGET) then problems[#problems + 1] = size.name .. " " .. k .. " record declares eb=" .. tostring(headerField(api.serialise(s), "eb")) end
      end
      if n ~= #defs then problems[#problems + 1] = size.name .. " only " .. n .. " stores were checked" end
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-B8 NAMED: the registry carries the map-derived aggregate serialized capacity "
  .. "for all layer records and membership, including a previous generation. The pinned "
  .. "values reflect the 13-byte packed entries and record envelopes. Budgets are registry "
  .. "local, invalid values are refused by name, and bundleBytes equals the serialized "
  .. "members before and after writes", chk(function()
    local problems = {}
    for _, size in ipairs(SIZES) do
      local api, geom, reg = newReg(size.terrain)
      local got = need(api, "aggregateBudget")(reg)
      if got ~= PINNED_AGGREGATE[size.name] then
        problems[#problems + 1] = size.name .. " aggregate budget is " .. tostring(got) .. ", not " .. PINNED_AGGREGATE[size.name]
      end
    end
    local api, geom, reg = newReg(2048)
    local other = select(3, newReg(2048))
    local setAgg, agg, bytes = need(api, "setAggregateBudget"), need(api, "aggregateBudget"), need(api, "bundleBytes")
    local function exact(r, label)
      local b = need(api, "serialiseBundle")(r)
      local sum = #b.membership
      for _, k in ipairs(carrierKeys()) do sum = sum + #b.layers[k] end
      if bytes(r) ~= sum then problems[#problems + 1] = label .. " bundleBytes is " .. tostring(bytes(r)) .. ", not the " .. sum .. " bytes of the bundle" end
    end
    exact(reg, "fresh")
    populate(api, reg, 64, true)
    exact(reg, "populated")
    if setAgg(reg, 123456) ~= true or agg(reg) ~= 123456 then problems[#problems + 1] = "a valid aggregate budget was not accepted" end
    if agg(other) ~= PINNED_AGGREGATE.standard then problems[#problems + 1] = "a second registry's budget moved to " .. tostring(agg(other)) end
    local frozen = regState(api, reg)
    for _, bad in ipairs({ -1, 1.5, "100", 0 / 0, math.huge, true }) do
      local ok, why = setAgg(reg, bad)
      if ok == true or type(why) ~= "string" or why == "" then problems[#problems + 1] = "aggregate budget " .. tostring(bad) .. " was not refused by name" end
      if agg(reg) ~= 123456 or regState(api, reg) ~= frozen then problems[#problems + 1] = "a refused aggregate budget " .. tostring(bad) .. " changed the registry" end
    end
    local ok2, why2 = setAgg(reg)
    if ok2 == true or type(why2) ~= "string" then problems[#problems + 1] = "an absent aggregate budget was not refused by name" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-B9 NAMED (PROPOSED, NEEDS A RULING): an import that would take the whole bundle one "
  .. "byte over the AGGREGATE budget is REFUSED WHOLE and VISIBLY: nothing applied, nothing "
  .. "truncated, every layer record, the sidecar record and the permission revision "
  .. "byte-identical, the registry keeps a receipt of the refusal with a fault that names "
  .. "AGGREGATE_BUDGET_EXCEEDED outside the saved bytes (a historical receipt: the bundle is "
  .. "NOT currently over, because the refusal changed nothing), the quarantine list names it, the "
  .. "PER-LAYER over-budget flag stays false (one layer has not run out), and trying again "
  .. "changes nothing. The same import at exactly the bundle's size is accepted whole, so the "
  .. "bound is inclusive", chk(function()
    local opts = { reason = "AGGREGATE_BUDGET_EXCEEDED", flag = "isOverAggregateBudget",
      faultName = "aggregateBudgetFault", faultReason = "AGGREGATE_BUDGET_EXCEEDED", layerOver = false,
      currentlyOver = false }
    local problems = auditOverrun(realBudgetCase("aggregate"), 5, opts)
    for _, p in ipairs(auditExact(realBudgetCase("aggregate"), 5, opts)) do problems[#problems + 1] = p end
    return noProblems(problems)
  end))

T.ok("2M-P2B-B10 NAMED (PROPOSED, NEEDS A RULING): the aggregate budget refuses a WRITE whole as "
  .. "well. At exactly the bundle's size a membership write that would open a new tile in the "
  .. "sidecar, and a value write that would open a new tile in a layer record, each return "
  .. "false and leave every store, every record byte and the permission revision identical, "
  .. "the cell unowned or unwritten, a historical receipt with a named fault and no per-layer "
  .. "flag and the registry NOT currently over the budget; re-asserting an existing cell (no growth) is still "
  .. "accepted at the bound; and after the budget is raised the SAME writes succeed, so the "
  .. "refusal was the budget and not a broken write", chk(function()
    local problems = {}
    local api, geom, reg = newReg(2048)
    local keys = carrierKeys()
    local layer = keys[3]
    local store = reg.stores[layer]
    local setM, setV, get, memberOf = need(api, "setMembership"), need(api, "set"), need(api, "get"), need(api, "membershipOf")
    local bytes, setAgg = need(api, "bundleBytes"), need(api, "setAggregateBudget")
    local over, fault = need(api, "isOverAggregateBudget"), need(api, "aggregateBudgetFault")
    populate(api, reg, 8, true)
    if setM(store, 500, 500, 3) ~= true then error("the distant membership could not be written", 0) end
    local function refused(label, writeFn, undoCheck, changed)
      local frozen, revisions = budgetRegState(api, reg), budgetRevisions(reg)
      if writeFn() ~= false then problems[#problems + 1] = label .. " was not refused whole" end
      checkBudgetRevisions(reg, revisions, changed, 1, problems, label)
      if budgetRegState(api, reg) ~= frozen then problems[#problems + 1] = label .. " changed the registry" end
      if over(reg) ~= false then problems[#problems + 1] = label .. " left isOverAggregateBudget " .. tostring(over(reg)) .. " after a refusal that changed nothing" end
      local f = fault(reg)
      if type(f) ~= "table" or f.reason ~= "AGGREGATE_BUDGET_EXCEEDED" then problems[#problems + 1] = label .. " raised no visible AGGREGATE_BUDGET_EXCEEDED fault" end
      if need(api, "isOverBudget")(store) ~= false then problems[#problems + 1] = label .. " set the per-layer flag" end
      if undoCheck() ~= true then problems[#problems + 1] = label .. " left a partial cell behind" end
    end
    if setAgg(reg, bytes(reg)) ~= true then error("the aggregate budget was refused", 0) end
    if setM(store, 3, 5, 1 + (3 % 4)) ~= true then problems[#problems + 1] = "re-asserting an existing cell was refused at the bound" end
    refused("a new-tile value write", function() return setV(store, 500, 500, valueIn(layer, 0.4), 3) end,
      function() return get(store, 500, 500) == nil end, layer)
    local sibling = reg.stores[keys[5]]
    refused("a new-tile membership write", function() return setM(sibling, 900, 900, 5) end,
      function() return memberOf(sibling, 900, 900) == nil end)
    if setAgg(reg, bytes(reg) + 100000) ~= true then problems[#problems + 1] = "the aggregate budget could not be raised" end
    if setV(store, 500, 500, valueIn(layer, 0.4), 3) ~= true or get(store, 500, 500) ~= valueIn(layer, 0.4) then problems[#problems + 1] = "the value write failed after the budget was raised" end
    if setM(sibling, 900, 900, 5) ~= true or memberOf(sibling, 900, 900) ~= 5 then problems[#problems + 1] = "the membership write failed after the budget was raised" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-B11 NAMED: EMPTY TILES ARE ABSENT. A fresh registry's layer records declare no "
  .. "value tile and carry no body, and its sidecar declares no tile and carries no body, so a "
  .. "map costs bytes only where something was written. One far-edge write makes exactly one "
  .. "tile in that layer's record and one in the sidecar and nowhere else; a second write in the "
  .. "same tile makes no new tile; dropping membership returns the sidecar to no tiles while the "
  .. "layer values stay; and the empty records are the same length to within the digits of the "
  .. "map size on a 2048 m and a 16384 m map, so size is never paid in advance",
  chk(function()
    local problems = {}
    local api, geom, reg = newReg(8192)
    local keys = carrierKeys()
    local ser, serSide = need(api, "serialise"), need(api, "serialiseMembership")
    local function tilesOf(label)
      local side = serSide(reg)
      local out = { sideTiles = headerField(side, "o"), sideBody = (splitRecord(side) or {}).body }
      out.layers = {}
      for _, k in ipairs(keys) do
        local rec = ser(reg.stores[k])
        local parts = splitRecord(rec)
        out.layers[k] = { t = headerField(rec, "t"), body = parts and parts.body or nil }
      end
      return out
    end
    local fresh = tilesOf("fresh")
    if fresh.sideTiles ~= "0" or fresh.sideBody ~= "" then problems[#problems + 1] = "a fresh sidecar is not empty (o=" .. tostring(fresh.sideTiles) .. ")" end
    for _, k in ipairs(keys) do
      if fresh.layers[k].t ~= "0" or fresh.layers[k].body ~= "" then problems[#problems + 1] = "a fresh " .. k .. " record is not empty" end
    end
    local layer = keys[2]
    local store = reg.stores[layer]
    local setM, setV = need(api, "setMembership"), need(api, "set")
    local gx, gz = 4095, 4095
    if setM(store, gx, gz, 9) ~= true or setV(store, gx, gz, valueIn(layer, 0.3), 9) ~= true then error("the far-edge write was refused", 0) end
    local one = tilesOf("one write")
    if one.sideTiles ~= "1" then problems[#problems + 1] = "one write made " .. tostring(one.sideTiles) .. " sidecar tiles" end
    for _, k in ipairs(keys) do
      local want = (k == layer) and "1" or "0"
      if one.layers[k].t ~= want then problems[#problems + 1] = k .. " declares t=" .. tostring(one.layers[k].t) .. " after one write, not " .. want end
      if k ~= layer and one.layers[k].body ~= "" then problems[#problems + 1] = k .. " carries a body it never wrote" end
    end
    if setM(store, gx - 1, gz, 9) ~= true or setV(store, gx - 1, gz, valueIn(layer, 0.6), 9) ~= true then error("the second write was refused", 0) end
    local two = tilesOf("second write")
    if two.sideTiles ~= "1" or two.layers[layer].t ~= "1" then problems[#problems + 1] = "a second write in the same tile made a new tile" end
    if need(api, "invalidateMembership")(store, "geometry") == nil then error("invalidateMembership was refused", 0) end
    local gone = tilesOf("dropped")
    if gone.sideTiles ~= "0" or gone.sideBody ~= "" then problems[#problems + 1] = "dropping membership left sidecar tiles" end
    if gone.layers[layer].t ~= "1" then problems[#problems + 1] = "dropping membership removed layer values" end
    local small = select(3, newReg(2048))
    local big = select(3, newReg(16384))
    local sd = #need(api, "serialiseMembership")(big) - #api.serialiseMembership(small)
    local ld = #ser(big.stores[layer]) - #ser(small.stores[layer])
    if sd < 0 or sd > 24 then problems[#problems + 1] = "the empty sidecar is " .. sd .. " bytes longer on the 16384 m map" end
    if ld < 0 or ld > 24 then problems[#problems + 1] = "an empty layer record is " .. ld .. " bytes longer on the 16384 m map" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-B12 NAMED (PROPOSED, NEEDS A RULING): the aggregate budget holds across a RUN of "
  .. "writes and at its exact edge, not only on one write from a cold start. With a little room "
  .. "left, a creep of small writes into an existing tile is accepted until the room is gone and "
  .. "then every further write is refused whole (the refusal changed nothing, so the bundle is "
  .. "not currently over), and the bundle never measures over the budget at "
  .. "any step; a write that would open a new sidecar tile (about a kilobyte) is refused when only "
  .. "a little room is left, even straight after accepted writes; and a write that takes the bundle "
  .. "to EXACTLY the budget is accepted while the same write against a budget one byte smaller is "
  .. "refused, for a new sidecar tile, a new value tile and a value in an existing tile. Neither "
  .. "bound is read from a stale or understated estimate of what a write adds, including the "
  .. "last measurement taken before a bundle or a single layer record was loaded over the registry",
  chk(function()
    local problems = {}
    local keys = carrierKeys()
    local layer = keys[3]
    local function fresh(extra)
      local api, geom, reg = newReg(2048)
      populate(api, reg, 8, true)
      if extra ~= nil then extra(api, reg) end
      return api, reg
    end
    local function names(api)
      return need(api, "setMembership"), need(api, "set"), need(api, "bundleBytes"),
        need(api, "setAggregateBudget"), need(api, "isOverAggregateBudget")
    end

    local function creep(label, api, reg, budget)
      local setM, setV, bytes, _, over = names(api)
      local store = reg.stores[layer]
      local accepted, refusedAt = 0, nil
      for i = 8, 31 do
        if setM(store, i, 5, 3) ~= true then refusedAt = "membership " .. i; break end
        local frozen, revisions = budgetRegState(api, reg), budgetRevisions(reg)
        if setV(store, i, 5, valueIn(layer, 0.4), 3) ~= true then
          refusedAt = "value " .. i
          checkBudgetRevisions(reg, revisions, layer, 1, problems, label)
          if budgetRegState(api, reg) ~= frozen then problems[#problems + 1] = label .. ": the refused creep write changed the registry" end
          break
        end
        accepted = accepted + 1
        if bytes(reg) > budget then
          problems[#problems + 1] = label .. ": the bundle measures " .. bytes(reg) .. " after creep write " .. i .. ", over the " .. budget .. " budget"
          return
        end
      end
      if accepted < 1 then problems[#problems + 1] = label .. ": no creep write was accepted although there was room" end
      if refusedAt == nil then problems[#problems + 1] = label .. ": 24 creep writes were all accepted into the room left" end
      if refusedAt ~= nil and over(reg) ~= false then problems[#problems + 1] = label .. ": the creep ended in a refusal that changed nothing but isOverAggregateBudget is " .. tostring(over(reg)) end
    end

    do
      local api, reg = fresh()
      local _, _, bytes, setAgg = names(api)
      local budget = bytes(reg) + 150
      if setAgg(reg, budget) ~= true then error("the aggregate budget was refused", 0) end
      creep("a creep of small writes", api, reg, budget)
    end

    local function loadOk(shape, res, reg)
      if shape == "bundle" then return res == true end
      return type(res) == "table" and rawequal(res, reg.stores[layer])
    end
    local function afterLoad(label, shared, srcOnly, preWrite, makeBlob, loadInto, shape)
      local function build(withSource)
        return fresh(function(api, reg)
          if shared ~= nil then shared(api, reg) end
          if withSource then srcOnly(api, reg) end
        end)
      end
      local apiS, regS = build(true)
      local blob = makeBlob(apiS, regS)
      local apiZ, regZ = build(false)
      local okZ, whyZ = loadInto(apiZ, regZ, blob)
      if not loadOk(shape, okZ, regZ) then error(label .. ": the scratch load did not return the exact success shape: " .. tostring(okZ) .. " " .. tostring(whyZ), 0) end
      local big = need(apiZ, "bundleBytes")(regZ)
      local api, reg = build(false)
      local _, _, bytes, setAgg = names(api)
      local budget = big + 100
      if setAgg(reg, budget) ~= true then error("the aggregate budget was refused", 0) end
      preWrite(api, reg)
      local pre = bytes(reg)
      if big - pre < 3000 then error(label .. ": the loaded state is only " .. (big - pre) .. " bytes over the pre-load one, too little to expose a stale measurement", 0) end
      local ok, why = loadInto(api, reg, blob)
      if not loadOk(shape, ok, reg) then error(label .. ": the load did not return the exact success shape: " .. tostring(ok) .. " " .. tostring(why), 0) end
      if bytes(reg) ~= big then error(label .. ": the loaded registry measures " .. bytes(reg) .. ", not " .. big, 0) end
      creep(label, api, reg, budget)
    end
    afterLoad("a creep after a bundle load", nil, function(api, reg)
      for _, at in ipairs({ { 900, 900 }, { 100, 900 }, { 900, 100 }, { 500, 500 } }) do
        if api.setMembership(reg.stores[keys[5]], at[1], at[2], 5) ~= true then error("the distant membership was refused", 0) end
      end
    end, function(api, reg)
      if api.setMembership(reg.stores[layer], 40, 5, 3) ~= true or api.set(reg.stores[layer], 40, 5, valueIn(layer, 0.45), 3) ~= true then
        error("the write before the bundle load was refused", 0)
      end
    end, function(api, reg) return need(api, "serialiseBundle")(reg) end,
    function(api, reg, blob) return need(api, "loadBundle")(reg, blob) end, "bundle")
    afterLoad("a creep after a single record load", function(api, reg)
      for j = 1, 20 do
        for c = 0, 15 do
          local x = 32 * j + c
          if api.setMembership(reg.stores[keys[1]], x, 5, 1 + (x % 4)) ~= true then error("a distant membership was refused", 0) end
        end
      end
    end, function(api, reg)
      for j = 1, 20 do
        for c = 0, 15 do
          local x = 32 * j + c
          if api.set(reg.stores[layer], x, 5, valueIn(layer, 0.4), 1 + (x % 4)) ~= true then error("a distant value was refused", 0) end
        end
      end
    end, function(api, reg)
      if api.set(reg.stores[layer], 32, 5, valueIn(layer, 0.45), 1 + (32 % 4)) ~= true then error("the value write before the record load was refused", 0) end
    end, function(api, reg) return need(api, "serialise")(reg.stores[layer]) end,
    function(api, reg, blob) return need(api, "loadRecord")(reg, layer, blob) end, "record")

    do
      local api, reg = fresh()
      local setM, setV, bytes, setAgg, over = names(api)
      local store = reg.stores[layer]
      local budget = bytes(reg) + 150
      if setAgg(reg, budget) ~= true then error("the aggregate budget was refused", 0) end
      if setM(store, 8, 5, 3) ~= true or setV(store, 8, 5, valueIn(layer, 0.4), 3) ~= true then error("the first small write was refused", 0) end
      local sibling = reg.stores[keys[5]]
      local frozen = regState(api, reg)
      if setM(sibling, 900, 900, 5) ~= false then problems[#problems + 1] = "a new sidecar tile was accepted with 150 bytes of room" end
      if regState(api, reg) ~= frozen then problems[#problems + 1] = "the refused new sidecar tile changed the registry" end
      if bytes(reg) > budget then problems[#problems + 1] = "the bundle measures " .. bytes(reg) .. " after the new sidecar tile, over the " .. budget .. " budget" end
      if over(reg) ~= false then problems[#problems + 1] = "the refused new sidecar tile left isOverAggregateBudget " .. tostring(over(reg)) .. ", not false (nothing changed)" end
    end

    local function edge(label, extra, step)
      local apiA, regA = fresh(extra)
      local _, _, bytesA = names(apiA)
      if step(apiA, regA) ~= true then problems[#problems + 1] = label .. ": the unbounded write was refused"; return end
      local want = bytesA(regA)
      local apiB, regB = fresh(extra)
      local _, _, bytesB, setAggB = names(apiB)
      if setAggB(regB, want) ~= true then error("the aggregate budget was refused", 0) end
      local gotB = step(apiB, regB)
      if gotB ~= true then problems[#problems + 1] = label .. ": a write that takes the bundle to EXACTLY the budget was refused (the bound is not inclusive)" end
      if bytesB(regB) ~= want then problems[#problems + 1] = label .. ": the exact-fit bundle is " .. tostring(bytesB(regB)) .. ", not " .. want end
      local apiC, regC = fresh(extra)
      local _, _, bytesC, setAggC, overC = names(apiC)
      local before = bytesC(regC)
      if setAggC(regC, want - 1) ~= true then error("the aggregate budget was refused", 0) end
      local isValue = label == "a new value tile" or label == "a value in an existing tile"
      local frozen = isValue and budgetRegState(apiC, regC) or regState(apiC, regC)
      local revisions = budgetRevisions(regC)
      local gotC = step(apiC, regC)
      if gotC ~= false then problems[#problems + 1] = label .. ": a write one byte over the budget was accepted" end
      checkBudgetRevisions(regC, revisions, isValue and layer or nil, 1, problems, label)
      local current = isValue and budgetRegState(apiC, regC) or regState(apiC, regC)
      if current ~= frozen or bytesC(regC) ~= before then problems[#problems + 1] = label .. ": the write one byte over the budget changed the registry" end
      if overC(regC) ~= false then problems[#problems + 1] = label .. ": isOverAggregateBudget is " .. tostring(overC(regC)) .. " after a refusal that changed nothing" end
    end
    edge("a new sidecar tile", nil, function(api, reg)
      return api.setMembership(reg.stores[keys[5]], 900, 900, 5)
    end)
    edge("a new value tile", function(api, reg)
      if api.setMembership(reg.stores[layer], 500, 500, 3) ~= true then error("the distant membership was refused", 0) end
    end, function(api, reg)
      return api.set(reg.stores[layer], 500, 500, valueIn(layer, 0.4), 3)
    end)
    edge("a value in an existing tile", function(api, reg)
      if api.setMembership(reg.stores[layer], 20, 5, 2) ~= true then error("the nearby membership was refused", 0) end
    end, function(api, reg)
      return api.set(reg.stores[layer], 20, 5, valueIn(layer, 0.4), 2)
    end)
    return noProblems(problems)
  end))

-- =========================================================================================
-- F. Fake-API controls: every risky auditor is shown to refuse a bad implementation by name
-- =========================================================================================
-- These rows pass TODAY and keep passing, because they never touch the store. They exist
-- because a gate whose auditors have only ever seen a good implementation has not shown it can
-- fail. Each bad fake below breaks exactly ONE contract, and the row demands that the auditor
-- report THAT problem (a named substring), not merely some problem, so a control cannot pass
-- for the wrong reason. The good fake must come back clean.
--
-- The rows of groups M and B that are written inline (the sidecar counters, the all-or-none
-- invalidation, the permission separation, the canonical sidecar) are NOT covered here. They are
-- shown to fail by the mutation battery recorded with the build report, which breaks one
-- contract at a time in a scratch implementation and requires the named row to go red.

-- A pure-Lua stand-in for a registry. It holds record bytes per slot and a one-line sidecar, and
-- decides by header text alone, which is all these auditors ever ask of it.
local function fakeScenario(kind)
  local stores, side, nloads = {}, {}, 0
  local sidecar = { mv = 1, mg = 5 }
  local st = { reopened = false, discovered = {} }
  local sc = { layer = "N" }
  local function reopen(slot)
    st.reopened = true
    st.discovered[slot] = (st.discovered[slot] or 0) + 1
  end
  function sc.snapshot() return deepDump(stores) .. "|" .. deepDump(sidecar) end
  function sc.state() return { reopened = st.reopened, discovered = st.discovered } end
  function sc.records()
    local out = {}
    for _, k in ipairs(sortedKeys(stores)) do out[#out + 1] = stores[k] end
    for _, r in ipairs(side) do out[#out + 1] = r end
    return out
  end
  local function loadBundle(bundle)
    if type(bundle) ~= "table" or type(bundle.layers) ~= "table" or type(bundle.membership) ~= "string" then
      return nil, "NO_BUNDLE"
    end
    local want = tonumber(headerField(bundle.membership, "mg"))
    local slots = sortedKeys(bundle.layers)
    local torn = false
    for _, k in ipairs(slots) do
      if tonumber(headerField(bundle.layers[k], "mg")) ~= want then torn = true end
    end
    if torn and kind == "acceptsTorn" then
      for _, k in ipairs(slots) do stores[k] = bundle.layers[k] end
      return true
    end
    if torn then
      if kind == "partialBundle" then stores[slots[1]] = bundle.layers[slots[1]] end
      if kind == "sidecarMoves" then sidecar.mg = sidecar.mg + 1 end
      if kind == "bundleWrongReason" then return nil, "BAD_BUNDLE" end
      return nil, "MEMBERSHIP_BINDING"
    end
    for _, k in ipairs(slots) do stores[k] = bundle.layers[k] end
    return true
  end
  function sc.loadInto(slot, blob)
    nloads = nloads + 1
    if type(blob) == "table" then return loadBundle(blob) end
    if type(blob) ~= "string" then return nil, "NO_RECORD" end
    local ver = versionOf(blob)
    if ver == nil then
      if kind == "legacyReopens" then reopen(slot) end
      if kind == "legacyAsG3" then return nil, "RECORD_VERSION:g3" end
      return nil, "MALFORMED_HEADER"
    end
    if ver == "g3" then
      if kind == "silentAccept" then stores[slot] = blob; return stores end
      if kind == "rewriteToG4" then stores[slot] = toVersion(blob, "g4") end
      if kind == "mutateThenRefuse" then stores["junk"] = "x" end
      if kind == "sidecarThenRefuse" then sidecar.mv = sidecar.mv + 1 end
      if kind == "persistG3" then side[#side + 1] = blob end
      if kind == "unsticky" and nloads > 1 then st.reopened = false else
        if kind ~= "noReopen" then reopen(slot) end
      end
      if kind == "wrongReason" then return nil, "BAD_RECORD" end
      if kind == "unstableSecond" and nloads > 1 then return nil, "RECORD_VERSION:g3 (again)" end
      if kind == "secondMutates" and nloads > 1 then stores["again"] = "x" end
      return nil, "RECORD_VERSION:g3"
    end
    if ver ~= "g4" then return nil, "RECORD_VERSION:" .. ver end
    local parts = splitRecord(blob)
    if parts and parts.prev ~= "" and versionOf(parts.prev) == "g3" then
      if kind == "ignoresNested" then stores[slot] = blob; return stores end
      reopen(slot)
      return nil, "PREVIOUS_INVALID:RECORD_VERSION:g3"
    end
    local mg = headerField(blob, "mg")
    if kind ~= "ignoresBinding" and tonumber(mg) ~= sidecar.mg then return nil, "MEMBERSHIP_BINDING" end
    stores[slot] = blob
    return stores
  end
  function sc.load(blob) return sc.loadInto(sc.layer, blob) end
  function sc.legacyImport()
    if kind == "importRefused" then return nil, "refused" end
    if kind == "importReopens" then reopen(sc.layer) end
    if kind == "importPersistsG3" then side[#side + 1] = toVersion(buildRecord({ layer = "N", mg = 5, mv = 1 }), "g3") end
    return 4
  end
  return sc
end

local function problemMentions(problems, needle)
  for _, p in ipairs(problems) do
    if p:find(needle, 1, true) then return true end
  end
  return false
end

-- Runs `cases` = { { name, run(), expect } }. expect == nil means the case must come back
-- clean; otherwise it must report that substring. Returns a list of what failed to behave.
local function auditAuditors(cases)
  local bad = {}
  for _, c in ipairs(cases) do
    local problems = c.run()
    if c.expect == nil then
      if #problems > 0 then bad[#bad + 1] = c.name .. " should be clean but reported: " .. table.concat(problems, "; ") end
    else
      if #problems == 0 then
        bad[#bad + 1] = c.name .. " was NOT refused (the auditor cannot fail on this defect)"
      elseif not problemMentions(problems, c.expect) then
        bad[#bad + 1] = c.name .. " was refused for the wrong reason: " .. table.concat(problems, "; ")
      end
    end
  end
  return bad
end

-- The fake sidecar sits at mg=5, so a record bound to mg=5 is a good one and mg=4 is torn.
local function fakeLayerRecord(layer, mg) return buildRecord({ layer = layer, mg = mg, mv = 1 }) end
local FAKE_MG = 5

local G3 = toVersion(fakeLayerRecord("N", FAKE_MG), "g3")
local NESTED_G3 = nestedToVersion(buildRecord({ mg = FAKE_MG, gen = 2, prev = buildRecord({ mg = FAKE_MG, gen = 1, cm = 1 }) }), "g3")
local LEGACY_TEXT = "zone(1)#N=11.5;zone(2)#N=12.5"

local function refusalCase(name, kind, blob, opts, expect)
  return { name = name, expect = expect, run = function()
    return auditRefusal(fakeScenario(kind), blob, opts)
  end }
end

T.ok("2M-P2B-F1 CONTROL the refusal auditor passes a good implementation and refuses each of "
  .. "fourteen bad ones BY NAME: a g3 that is silently accepted, rewritten to g4, mutated before "
  .. "the refusal, persisted outside the stores, not reopening, reopening and then forgetting, "
  .. "refused for the wrong reason, answering differently the second time, changing a store the "
  .. "second time, a nested g3 that is "
  .. "ignored, legacy text mistaken for g3, legacy text that reopens migration, a refusal that "
  .. "moves the shared sidecar first, and a layer record accepted with no binding check",
  chk(function()
    local topG3 = { reason = "RECORD_VERSION:g3", reopens = true }
    local nested = { reason = "PREVIOUS_INVALID:RECORD_VERSION:g3", reopens = true }
    local legacy = { reason = "MALFORMED_HEADER", reopens = false, notG3 = true }
    local unbound = fakeLayerRecord("N", FAKE_MG - 1)
    return noProblems(auditAuditors({
      refusalCase("good g3", "good", G3, topG3, nil),
      refusalCase("good nested g3", "good", NESTED_G3, nested, nil),
      refusalCase("good legacy text", "good", LEGACY_TEXT, legacy, nil),
      refusalCase("good g1", "good", toVersion(fakeLayerRecord("N", FAKE_MG), "g1"), { reason = "RECORD_VERSION:g1", reopens = false }, nil),
      refusalCase("good unbound record", "good", unbound, { reason = "MEMBERSHIP_BINDING", reopens = false }, nil),
      refusalCase("silent accept", "silentAccept", G3, topG3, "ACCEPTED"),
      refusalCase("rewrite to g4", "rewriteToG4", G3, topG3, "MUTATED"),
      refusalCase("mutate then refuse", "mutateThenRefuse", G3, topG3, "MUTATED"),
      refusalCase("sidecar moves then refuse", "sidecarThenRefuse", G3, topG3, "MUTATED"),
      refusalCase("persist the g3", "persistG3", G3, topG3, "carries g3"),
      refusalCase("no reopen", "noReopen", G3, topG3, "not reopened"),
      refusalCase("reopen then forget", "unsticky", G3, topG3, "did not stick"),
      refusalCase("wrong reason", "wrongReason", G3, topG3, "does not name"),
      refusalCase("unstable second answer", "unstableSecond", G3, topG3, "second identical load answered differently"),
      refusalCase("second load mutates a store", "secondMutates", G3, topG3, "second identical load changed a store"),
      refusalCase("ignores nested g3", "ignoresNested", NESTED_G3, nested, "ACCEPTED"),
      refusalCase("legacy as g3", "legacyAsG3", LEGACY_TEXT, legacy, "mistakes legacy input"),
      refusalCase("legacy reopens", "legacyReopens", LEGACY_TEXT, legacy, "reopened or a discovery"),
      refusalCase("no binding check", "ignoresBinding", unbound, { reason = "MEMBERSHIP_BINDING", reopens = false }, "ACCEPTED"),
    }))
  end))

T.ok("2M-P2B-F2 CONTROL the legacy-import auditor passes an import that applies cells and "
  .. "leaves migration closed, and refuses an import that is refused, an import that reopens "
  .. "migration as if the public coarse input were a deployed g3 record, and an import that "
  .. "leaves a g3 record in the stores", chk(function()
    local function importCase(name, kind, expect)
      return { name = name, expect = expect, run = function() return auditLegacyImport(fakeScenario(kind)) end }
    end
    return noProblems(auditAuditors({
      importCase("good import", "good", nil),
      importCase("refused import", "importRefused", "was refused"),
      importCase("reopening import", "importReopens", "reopened migration"),
      importCase("import that persists a g3", "importPersistsG3", "carries g3"),
    }))
  end))

-- Fake budget cases over plain counters, in the interface the budget auditors expect. `reason`
-- is what the fake calls its refusal, so one fake serves the per-layer and the aggregate budget.
local function fakeBudgetCase(kind, reason)
  reason = reason or "ENTRY_BUDGET_EXCEEDED"
  local derived = (reason == "AGGREGATE_BUDGET_EXCEEDED")
  local bc = {}
  local budget, n, held, flags, quarantine, attempts
  local function snapshotState() return "held=" .. held .. ";budget=" .. budget end
  function bc.expect(i) return 100 + i end
  function bc.setup(mode, count)
    n = count
    budget = (mode == "over") and (count - 1) or count
    held, attempts = 0, 0
    flags = { over = false, fault = false, layerOver = false, faultReason = nil }
    quarantine = {}
  end
  function bc.attempt()
    attempts = attempts + 1
    local exclusive = (kind == "exclusiveBound")
    if n > budget or (exclusive and n >= budget) then
      if kind == "partialApply" then held = held + math.floor(n / 2) end
      if kind == "silentTruncate" then held = budget; return budget, nil end
      if kind == "mutateOnSecond" and attempts > 1 then held = held + 1 end
      if kind ~= "invisibleFault" then
        flags.over, flags.fault = (not derived) or kind == "stickyOver", true
        if kind == "overOnly" then flags.fault = false end
        flags.faultReason = (kind == "wrongFaultName") and "SOMETHING_ELSE" or reason
        if kind ~= "noQuarantine" then quarantine[#quarantine + 1] = reason end
      end
      if kind == "layerFlagInstead" then flags.layerOver = true end
      if kind == "wrongReason" then return nil, "TOO_BIG" end
      if kind == "secondWrongReason" and attempts > 1 then return nil, "TOO_BIG" end
      if kind == "acceptsSecond" and attempts > 1 then return n * 4, nil end
      return nil, reason
    end
    held = held + ((kind == "dropsBaselines") and (n - 1) or n)
    if kind == "flagsAtExact" then flags.over = true end
    if kind == "faultAtExact" then flags.fault = true end
    return n * 4, nil
  end
  function bc.state() return snapshotState() end
  function bc.visible()
    return { over = flags.over, fault = flags.fault, faultReason = flags.faultReason,
      layerOver = flags.layerOver, quarantine = quarantine }
  end
  function bc.baselines() return held end
  function bc.values()
    local out = {}
    for i = 1, n do out[i] = (kind == "wrongValue") and 0 or (100 + i) end
    return out
  end
  return bc
end

T.ok("2M-P2B-F3 CONTROL the budget auditors pass a store that refuses whole and visibly and is "
  .. "inclusive at the bound, for the per-layer entry budget AND for the one aggregate serialised "
  .. "budget, and refuse by name: a partial apply, a silent truncation, an invisible fault, a "
  .. "wrong reason, a second attempt that changes the store, is accepted, or gives another reason, "
  .. "a bound that is exclusive (refusing at exactly the budget), an accepted import that reads "
  .. "back wrong, drops baselines, or sets the flag or a fault at exactly the budget, a fault "
  .. "flag with nothing recorded, an overrun missing from the quarantine list, a fault that names "
  .. "the wrong refusal, an aggregate refusal that is misreported as ONE layer running out, and an "
  .. "aggregate refusal that leaves the registry flagged currently over although it changed nothing",
  chk(function()
    local AGG = { reason = "AGGREGATE_BUDGET_EXCEEDED", flag = "isOverAggregateBudget",
      faultName = "aggregateBudgetFault", faultReason = "AGGREGATE_BUDGET_EXCEEDED", layerOver = false,
      currentlyOver = false }
    local ENT = { reason = "ENTRY_BUDGET_EXCEEDED", flag = "isOverBudget", faultName = "budgetFault",
      faultReason = "ENTRY_BUDGET_EXCEEDED" }
    local function over(name, kind, opts, expect)
      return { name = name, expect = expect, run = function()
        return auditOverrun(fakeBudgetCase(kind, opts.reason), 5, opts)
      end }
    end
    local function exact(name, kind, opts, expect)
      return { name = name, expect = expect, run = function()
        return auditExact(fakeBudgetCase(kind, opts.reason), 5, opts)
      end }
    end
    return noProblems(auditAuditors({
      over("good entry overrun", "good", ENT, nil),
      exact("good entry exact", "good", ENT, nil),
      over("good aggregate overrun", "good", AGG, nil),
      exact("good aggregate exact", "good", AGG, nil),
      over("partial apply", "partialApply", ENT, "the refused import changed the store"),
      over("fault flag set but nothing recorded", "overOnly", ENT, "budgetFault is empty"),
      over("aggregate fault never recorded", "invisibleFault", AGG, "aggregateBudgetFault is empty"),
      over("aggregate over flag left sticky after a refusal that changed nothing", "stickyOver", AGG,
        "reads true after a refusal that changed nothing"),
      over("overrun missing from the quarantine list", "noQuarantine", ENT, "quarantine list does not record"),
      over("second attempt accepted", "acceptsSecond", ENT, "the second attempt was accepted"),
      over("second attempt gives another reason", "secondWrongReason", ENT, "the second attempt's reason is"),
      over("silent truncation", "silentTruncate", ENT, "cells applied"),
      over("invisible fault", "invisibleFault", ENT, "isOverBudget does not say so"),
      over("wrong reason", "wrongReason", ENT, "not ENTRY_BUDGET_EXCEEDED"),
      over("wrong aggregate reason", "wrongReason", AGG, "not AGGREGATE_BUDGET_EXCEEDED"),
      over("fault names another refusal", "wrongFaultName", AGG, "aggregateBudgetFault names SOMETHING_ELSE"),
      over("aggregate misread as one layer", "layerFlagInstead", AGG, "per-layer over-budget flag reads true"),
      over("second attempt changes the store", "mutateOnSecond", ENT, "second refused attempt changed the store"),
      exact("exclusive bound", "exclusiveBound", ENT, "at exactly the budget was refused"),
      exact("exclusive aggregate bound", "exclusiveBound", AGG, "at exactly the budget was refused"),
      exact("wrong read back", "wrongValue", ENT, "reads 0"),
      exact("flag set at exactly the budget", "flagsAtExact", ENT, "isOverBudget is set at exactly the budget"),
      exact("fault recorded at exactly the budget", "faultAtExact", ENT, "is recorded at exactly the budget"),
      exact("baselines dropped at exactly the budget", "dropsBaselines", ENT, "baselines held"),
    }))
  end))

-- Builds a synthetic envelope input. `cost(k)` is the serialised bytes of a tile holding k
-- entries, so each case below is a known tile cost model.
local function syntheticModel(label, model, cost, over)
  local KS = { 1, 1, 2, 3, 8, 64, 512, 1024 }
  local samples = {}
  for i, k in ipairs(KS) do
    samples[i] = { k = k, cost = cost(k), tags = { farEdge = true, uniform = (i % 2 == 0), checker = (i % 3 == 0),
      several = (i % 4 == 0), maxId = (i == #KS) } }
  end
  local held = {}
  for i = 1, 10 do
    local tiles, perTile = 1 + (i % 4), 1 + (i * 37) % 900
    local c = 0
    for _ = 1, tiles do c = c + cost(perTile) end
    held[i] = { entries = tiles * perTile, tiles = tiles, cost = c + 100 }
  end
  local m = { label = label, model = model, samples = samples, held = held, budget = 1000, tiles = 100,
    slack = 512, dense = 1000000,
    needTags = { "farEdge", "uniform", "checker", "several", "maxId" } }
  for k, v in pairs(over or {}) do m[k] = v end
  return m
end

local function linearCost(h, b) return function(k) return h + b * k end end
local function flatCost(h) return function() return h end end

T.ok("2M-P2B-F4 CONTROL the serialised-byte envelope auditor passes a bound built from the "
  .. "MAXIMUM tile cost and refuses, by name: a bound taken from an AVERAGE that understates the "
  .. "dearest tile, a held-out layout that serialises above the fitted envelope, a missing "
  .. "coverage tag, no held-out layouts or too few, a worst case above the dense control, a "
  .. "linear model with no lone-entry sample, and a missing, NaN, non-numeric or non-positive "
  .. "figure. The Phase 1 measured per-entry costs are refused at the default budgets, and a "
  .. "packed encoding with plausible costs is not, so the bound is satisfiable and is not a "
  .. "standing red",
  chk(function()
    local function envelope(name, m, expect)
      return { name = name, expect = expect, run = function() return auditEnvelope(m) end }
    end
    local lin = linearCost(20, 6)
    local flat = flatCost(900)
    local function plus(m, key, value) m[key] = value; return m end
    local cases = {
      envelope("linear maximum fit", syntheticModel("lin", "linear", lin), nil),
      envelope("tile maximum fit", syntheticModel("tile", "tile", flat, { budget = 1000, tiles = 50 }), nil),
      envelope("average bound understates a tile",
        syntheticModel("avg", "linear", lin, { h = 2, b = 6 }), "the bound understates measured sample"),
      envelope("held-out above the envelope",
        (function()
          local m = syntheticModel("held", "linear", lin)
          m.held[4].cost = 10000000
          return m
        end)(), "above the measured envelope"),
      envelope("missing coverage tag",
        plus(syntheticModel("cov", "linear", lin), "needTags", { "farEdge", "maxId", "twoIdBoundary" }), "coverage: no sample tagged twoIdBoundary"),
      envelope("no held-out layouts", plus(syntheticModel("nh", "linear", lin), "held", {}), "no held-out layouts"),
      envelope("too few held-out layouts",
        (function()
          local m = syntheticModel("few", "linear", lin)
          while #m.held > 7 do table.remove(m.held) end
          return m
        end)(), "no held-out layouts (7, need at least 8)"),
      envelope("over the dense control",
        syntheticModel("dense", "linear", lin, { budget = 300000, tiles = 100 }), "exceeds the dense control"),
      envelope("no lone sample",
        (function()
          local m = syntheticModel("lone", "linear", lin)
          local keep = {}
          for _, s in ipairs(m.samples) do if s.k > 1 then keep[#keep + 1] = s end end
          m.samples = keep
          return m
        end)(), "no lone-entry sample"),
      envelope("NaN budget", syntheticModel("nan", "linear", lin, { budget = 0 / 0 }), "not a positive number"),
      envelope("missing tile count", syntheticModel("miss", "linear", lin, { tiles = false }), "tiles is false"),
      envelope("string budget", syntheticModel("str", "linear", lin, { budget = "1000" }), "budget is 1000, not a positive number"),
      envelope("zero dense control", syntheticModel("zero", "linear", lin, { dense = 0 }), "dense is 0"),
      envelope("unknown model", syntheticModel("mdl", "quadratic", lin), "not tile or linear"),
      envelope("negative slack", syntheticModel("slack", "linear", lin, { slack = -1 }), "slack is -1"),
      envelope("zero cost sample",
        (function()
          local m = syntheticModel("zc", "linear", lin)
          m.samples[3].cost = 0
          return m
        end)(), "has cost 0"),
      envelope("fractional entry count",
        (function()
          local m = syntheticModel("fk", "linear", lin)
          m.samples[2].k = 1.5
          return m
        end)(), "not a positive integer"),
      envelope("supplied figures not numbers",
        syntheticModel("sup", "linear", lin, { h = "2", b = 6 }), "supplied h"),
      envelope("no samples", plus(syntheticModel("ns", "linear", lin), "samples", {}), "no measured samples"),
      envelope("Phase 1 value costs at the default budget",
        syntheticModel("p1v", "linear", linearCost(29.862 - 22.573, 22.573),
          { budget = 4000000, tiles = 16384, dense = DENSE_8192 }), "exceeds the dense control"),
      envelope("Phase 1 owner costs at the default budget",
        syntheticModel("p1o", "linear", linearCost(13.207 - 5.918, 5.918),
          { budget = 16777216, tiles = 16384, dense = DENSE_8192 }), "exceeds the dense control"),
      envelope("packed values at the default budget",
        syntheticModel("pkv", "linear", linearCost(12, 4),
          { budget = 4000000, tiles = 16384, dense = DENSE_8192 }), nil),
      envelope("packed membership at the 8x size",
        syntheticModel("pko", "tile", flatCost(1100),
          { budget = 16777216, tiles = 16384, dense = DENSE_8192 }), nil),
    }
    return noProblems(auditAuditors(cases))
  end))

T.ok("2M-P2B-F5 CONTROL the bundle auditors pass a registry that refuses a TORN bundle whole "
  .. "and by name (MEMBERSHIP_BINDING), and refuse by name a torn bundle that is accepted, one "
  .. "that installs a layer before refusing, one that moves the sidecar before refusing, and one "
  .. "refused for another reason. The torn bundle here has one layer saved at an older sidecar "
  .. "generation than the rest, which is the shape an interrupted save leaves",
  chk(function()
    local function bundleOf(mgOfSecond)
      return {
        membership = buildRecord({ layer = "SIDE", mg = FAKE_MG }),
        layers = {
          A = fakeLayerRecord("A", FAKE_MG),
          B = fakeLayerRecord("B", mgOfSecond),
          C = fakeLayerRecord("C", FAKE_MG),
        },
      }
    end
    local torn = bundleOf(FAKE_MG - 1)
    local want = { reason = "MEMBERSHIP_BINDING", reopens = false }
    local function tornCase(name, kind, expect)
      return refusalCase(name, kind, torn, want, expect)
    end
    local control = fakeScenario("good")
    local ok, why = control.load(bundleOf(FAKE_MG))
    if ok ~= true then error("the control fake refused a consistent bundle: " .. tostring(why), 0) end
    if #control.records() ~= 3 then error("the control fake did not install three layer records", 0) end
    return noProblems(auditAuditors({
      tornCase("good torn refusal", "good", nil),
      tornCase("torn bundle accepted", "acceptsTorn", "ACCEPTED"),
      tornCase("layer installed before the refusal", "partialBundle", "MUTATED"),
      tornCase("sidecar moved before the refusal", "sidecarMoves", "MUTATED"),
      tornCase("refused for another reason", "bundleWrongReason", "does not name"),
    }))
  end))
-- =========================================================================================
-- A. The aggregate serialised-budget invariant over EVERY byte-changing operation
-- =========================================================================================
-- The aggregate budget is 4 bytes per 2 m cell of the map, a PROVISIONAL serialised-bundle hard
-- ceiling (not a heap, save-time, join-byte or release claim). It counts the exact bytes a save
-- would write: the sidecar record and the twenty layer records, each with the rollback copy it
-- carries. The invariant is stated over every operation that can change those bytes, because
-- sampling the writes that were easy to test left the others unguarded: ordinary value and
-- membership writes, the two budget setters (a wider number is a longer header in every member),
-- an invalidation (a version or generation digit in all twenty-one members), opening a
-- generation (the whole previous bundle is kept), an import, and the three loads that replace
-- state (a bundle, a single record, a recovery).
--
-- THE REFUSAL RULE, PROPOSED: an incremental operation is refused when its result is over the
-- budget AND larger than the state it started from; a load is refused when the bundle it would
-- install is over the budget. A refusal changes NOTHING and leaves a HISTORICAL receipt. Whether
-- the bundle is CURRENTLY over is a separate, derived fact (the exact bytes against the budget),
-- so a successful revalidation or a raised budget clears it and a receipt never does.
--
-- This bar is ONE chunk with the store module, so it adds ONE top-level local, X. The helpers
-- below are fields of it and the groups after it keep every other name inside a function.
local X = {}
X.WHY = "AGGREGATE_BUDGET_EXCEEDED"

function X.fresh(opts)
  local api, _, reg = newReg(2048, nil, opts)
  return api, reg
end

function X.bytes(api, reg) return need(api, "bundleBytes")(reg) end

function X.ser(api, reg) return need(api, "serialiseBundle")(reg) end

-- A bundle at COMMITTED generation 1: eight owned cells and one value per layer, then the commit.
function X.committed(opts, extra)
  local api, reg = X.fresh(opts)
  populate(api, reg, 8, true)
  if extra ~= nil then extra(api, reg) end
  if need(api, "commitBundle")(reg) ~= true then error("fixture: the first commit was refused", 0) end
  return api, reg
end

-- Generation 1 committed, generation 2 opened and written (one invalidation, so the sidecar's
-- version AND generation move and every layer's binding differs from its rollback copy's), then
-- generation 2 committed. Returns the three bundles that matter. `bulk` adds distant membership
-- so generation 2 is clearly larger than generation 1.
function X.generations(opts, bulk)
  local api, reg = X.committed(opts)
  local keys = carrierKeys()
  local g1 = X.ser(api, reg)
  if need(api, "beginBundle")(reg) ~= true then error("fixture: beginBundle refused", 0) end
  local first = reg.stores[keys[1]]
  if need(api, "invalidateMembership")(first, "plough") ~= true then error("fixture: the invalidation was refused", 0) end
  for i = 0, 5 do
    if api.setMembership(first, 40 + i, 7, 1 + (i % 3)) ~= true then error("fixture: membership " .. i .. " refused", 0) end
  end
  if api.set(first, 40, 7, valueIn(keys[1], 0.61), 1) ~= true then error("fixture: the first value was refused", 0) end
  local last = keys[#keys]
  if api.set(reg.stores[last], 41, 7, valueIn(last, 0.37), 2) ~= true then error("fixture: the second value was refused", 0) end
  if bulk then
    for _, at in ipairs({ { 900, 900 }, { 100, 900 }, { 900, 100 } }) do
      if api.setMembership(first, at[1], at[2], 1) ~= true then error("fixture: bulk membership refused", 0) end
    end
  end
  local g2open = X.ser(api, reg)
  if need(api, "commitBundle")(reg) ~= true then error("fixture: the second commit was refused", 0) end
  return { api = api, reg = reg, keys = keys, g1 = g1, g2open = g2open, g2 = X.ser(api, reg) }
end

-- Replace the NESTED previous of a record with fn(previous), then reseal the outer record round it.
function X.rewritePrev(rec, fn)
  local parts, why = splitRecord(rec)
  if not parts then error("fixture: " .. tostring(why), 0) end
  if parts.prev == "" then error("fixture: the record has no nested previous to rewrite", 0) end
  local newPrev = fn(parts.prev)
  local prefix = parts.prefix:gsub("|p=%d+|", "|p=" .. #newPrev .. "|", 1)
  return reseal({ prefix = prefix, body = parts.body, prev = newPrev })
end

function X.dropPrev(rec)
  local parts, why = splitRecord(rec)
  if not parts then error("fixture: " .. tostring(why), 0) end
  local prefix = parts.prefix:gsub("|p=%d+|", "|p=0|", 1)
  return reseal({ prefix = prefix, body = parts.body, prev = "" })
end

-- A copy of the bundle with ONE slot ("membership" or a layer key) replaced by fn(old record).
function X.mutate(bundle, slot, fn)
  local out = copyBundle(bundle)
  if slot == "membership" then out.membership = fn(bundle.membership)
  else out.layers[slot] = fn(bundle.layers[slot]) end
  return out
end

function X.total(bundle)
  local n = #bundle.membership
  for _, k in ipairs(carrierKeys()) do n = n + #bundle.layers[k] end
  return n
end

-- The bytes of rollback copy a bundle carries, and the decimal digits its twenty-one p= fields take.
function X.previousTotal(bundle)
  local n = #(splitRecord(bundle.membership).prev)
  for _, k in ipairs(carrierKeys()) do n = n + #(splitRecord(bundle.layers[k]).prev) end
  return n
end

function X.pDigits(bundle)
  local n = #tostring(#(splitRecord(bundle.membership).prev))
  for _, k in ipairs(carrierKeys()) do n = n + #tostring(#(splitRecord(bundle.layers[k]).prev)) end
  return n
end

-- A refused step is anything but `true`. When it names a reason the reason must be the budget's.
function X.refusedBy(ok, why, named)
  if ok == true then return "was ACCEPTED" end
  if named and why ~= X.WHY then return "refused with " .. tostring(why) .. ", not " .. X.WHY end
  if why ~= nil and why ~= X.WHY then return "refused with " .. tostring(why) .. ", not " .. X.WHY end
  return nil
end

-- Make the guard take its MEASURED path with an exact reading: an accepted no-op budget write.
function X.prime(api, reg, label)
  local s = reg.stores[firstLayer()]
  local before = X.bytes(api, reg)
  if need(api, "setEntryBudget")(s, need(api, "entryBudget")(s)) ~= true then error(label .. ": the no-op budget write was refused", 0) end
  if X.bytes(api, reg) ~= before then error(label .. ": the no-op budget write changed the bytes", 0) end
end

-- THE EDGE HARNESS for an operation that changes the bytes. spec.build(api, reg) prepares a
-- registry, spec.step(api, reg) is the operation and returns ok, why. Three registries are built the
-- same way: one with the default budget learns the exact size A after the step; one with a budget of
-- exactly A must ACCEPT the step and measure A; one with a budget of A - 1 must REFUSE it whole
-- (every byte of every record identical, the per-layer flag unset, a historical receipt that names
-- the budget, the bundle NOT currently over) and must ACCEPT the same step once the budget is
-- raised to A, so the refusal was the budget and not a broken step. spec.grow pins the exact
-- growth when it is known from arithmetic; spec.verify(api, reg, ctx, report) adds checks.
function X.edge(problems, label, spec)
  local function make()
    local api, reg = X.fresh(spec.opts)
    if spec.build ~= nil then spec.build(api, reg) end
    return api, reg
  end
  local function bad(msg) problems[#problems + 1] = label .. ": " .. msg end
  local apiA, regA = make()
  local ctx = { pre = X.ser(apiA, regA), before = X.bytes(apiA, regA) }
  local okA, whyA = spec.step(apiA, regA)
  if okA ~= true then bad("the unbounded step was refused: " .. tostring(whyA)); return end
  ctx.post, ctx.after = X.ser(apiA, regA), X.bytes(apiA, regA)
  local want = ctx.after
  local grown = want - ctx.before
  if grown < 1 then error(label .. ": the step grew the bundle by " .. grown .. " bytes, so the case would be vacuous", 0) end
  if spec.grow ~= nil and grown ~= spec.grow then bad("the step grew the bundle by " .. grown .. " bytes, not the " .. spec.grow .. " the headers need") end
  if spec.verify ~= nil then spec.verify(apiA, regA, ctx, bad) end

  local apiB, regB = make()
  if need(apiB, "setAggregateBudget")(regB, want) ~= true then error(label .. ": the budget was refused", 0) end
  X.prime(apiB, regB, label)
  local okB, whyB = spec.step(apiB, regB)
  if okB ~= true then bad("a step that takes the bundle to EXACTLY the budget was refused (" .. tostring(whyB) .. "), so the bound is not inclusive") end
  if X.bytes(apiB, regB) ~= want then bad("the exact-fit bundle measures " .. tostring(X.bytes(apiB, regB)) .. ", not " .. want) end
  if need(apiB, "isOverAggregateBudget")(regB) ~= false then bad("the exact-fit bundle is reported currently over") end

  local apiC, regC = make()
  local beforeC = X.bytes(apiC, regC)
  if apiC.setAggregateBudget(regC, want - 1) ~= true then error(label .. ": the budget was refused", 0) end
  X.prime(apiC, regC, label)
  local frozen = spec.valueRevisionLayer and budgetRegState(apiC, regC) or regState(apiC, regC)
  local revisions, frozenText = budgetRevisions(regC), bundleText(apiC, regC)
  local okC, whyC = spec.step(apiC, regC)
  local why = X.refusedBy(okC, whyC, spec.named)
  if why ~= nil then bad("a step one byte over the budget " .. why) end
  checkBudgetRevisions(regC, revisions, spec.valueRevisionLayer, 1, problems, label)
  local current = spec.valueRevisionLayer and budgetRegState(apiC, regC) or regState(apiC, regC)
  if current ~= frozen or bundleText(apiC, regC) ~= frozenText or X.bytes(apiC, regC) ~= beforeC then
    bad("the step one byte over the budget CHANGED the registry")
  end
  local fault = need(apiC, "aggregateBudgetFault")(regC)
  if type(fault) ~= "table" or fault.reason ~= X.WHY then bad("the refusal left no historical receipt naming " .. X.WHY) end
  if apiC.isOverAggregateBudget(regC) ~= false then bad("the refusal that changed nothing left the bundle currently over") end
  if need(apiC, "isOverBudget")(regC.stores[firstLayer()]) ~= false then bad("the refusal set a per-layer over-budget flag") end
  if apiC.setAggregateBudget(regC, want) ~= true then error(label .. ": the budget could not be raised", 0) end
  local okD, whyD = spec.step(apiC, regC)
  if okD ~= true or X.bytes(apiC, regC) ~= want then bad("the same step after the budget was raised to " .. want .. " answered " .. tostring(okD) .. " " .. tostring(whyD)) end
  return grown
end

-- THE STRICT LOAD EDGE. spec.target() builds the registry the load goes into, spec.run(api, reg)
-- runs the load and returns accepted (boolean), why, and spec.exact is the size the INSTALLED
-- bundle measures, from arithmetic over the INPUT. At exactly that budget the load is accepted and
-- the registry measures it; one byte under it the load is refused whole with the budget's name,
-- every byte unchanged, a receipt kept, and not currently over.
function X.loadEdge(problems, label, spec)
  local function bad(msg) problems[#problems + 1] = label .. ": " .. msg end
  local api, reg = spec.target()
  if need(api, "setAggregateBudget")(reg, spec.exact) ~= true then error(label .. ": the budget was refused", 0) end
  local acc, why = spec.run(api, reg)
  if acc ~= true then bad("a load that installs EXACTLY the budget was refused: " .. tostring(why)) end
  if X.bytes(api, reg) ~= spec.exact then bad("the installed bundle measures " .. tostring(X.bytes(api, reg)) .. ", not the " .. spec.exact .. " bytes its input implies") end
  if api.isOverAggregateBudget(reg) ~= false then bad("the exact-fit load left the registry currently over") end
  if spec.after ~= nil then spec.after(api, reg, bad) end

  local api2, reg2 = spec.target()
  local before2 = X.bytes(api2, reg2)
  if need(api2, "setAggregateBudget")(reg2, spec.exact - 1) ~= true then error(label .. ": the budget was refused", 0) end
  local frozen, frozenText = regState(api2, reg2), bundleText(api2, reg2)
  local acc2, why2 = spec.run(api2, reg2)
  if acc2 == true then bad("a load one byte over the budget was ACCEPTED") end
  if why2 ~= X.WHY then bad("a load one byte over the budget answered " .. tostring(why2) .. ", not " .. X.WHY) end
  if regState(api2, reg2) ~= frozen or bundleText(api2, reg2) ~= frozenText or X.bytes(api2, reg2) ~= before2 then
    bad("the load one byte over the budget changed the registry (it must be all or none)")
  end
  local fault = need(api2, "aggregateBudgetFault")(reg2)
  if type(fault) ~= "table" or fault.reason ~= X.WHY then bad("the refused load left no historical receipt naming " .. X.WHY) end
  if api2.isOverAggregateBudget(reg2) ~= false then bad("the refused load left the registry currently over") end
  if api2.setAggregateBudget(reg2, spec.exact) ~= true then error(label .. ": the budget could not be raised", 0) end
  local acc3, why3 = spec.run(api2, reg2)
  if acc3 ~= true or X.bytes(api2, reg2) ~= spec.exact then bad("the same load after the budget was raised answered " .. tostring(acc3) .. " " .. tostring(why3)) end
end

T.ok("2M-P2B-A1 NAMED (PROPOSED, NEEDS A RULING): an INVALIDATION that carries the sidecar version "
  .. "or the membership generation across a digit boundary is guarded at the exact edge. Nine is "
  .. "one digit and ten is two, in all twenty-one members (the sidecar and every layer record), so "
  .. "the step that takes the version from 9 to 10 grows the bundle by exactly 21 bytes and the "
  .. "step that takes the generation from 9 to 10 grows it by exactly 21 again. At a budget of "
  .. "exactly the grown size the step is accepted and at one byte less it is refused whole with the "
  .. "budget's name and a receipt, the version and generation untouched, and it succeeds once the "
  .. "budget is raised. The registry-wide invalidation is the same transition",
  chk(function()
    local problems = {}
    local function inval(api, reg, cause) return need(api, "invalidateMembership")(reg.stores[firstLayer()], cause) end
    local function run(api, reg, n)
      for i = 1, n do
        if inval(api, reg, i % 2 == 1 and "geometry" or "plough") ~= true then error("fixture: invalidation " .. i .. " refused", 0) end
      end
    end
    X.edge(problems, "the version 9 to 10", {
      build = function(api, reg) run(api, reg, 8) end,
      step = function(api, reg) return inval(api, reg, "geometry") end,
      named = true, grow = 21,
      verify = function(api, reg, ctx, bad)
        local store = reg.stores[firstLayer()]
        if api.membershipVersion(store) ~= 10 or api.membershipGeneration(store) ~= 9 then
          bad("version/generation are " .. tostring(api.membershipVersion(store)) .. "/" .. tostring(api.membershipGeneration(store)) .. ", not 10/9")
        end
      end,
    })
    X.edge(problems, "the membership generation 9 to 10", {
      build = function(api, reg) run(api, reg, 9) end,
      step = function(api, reg) return inval(api, reg, "plough") end,
      named = true, grow = 21,
      verify = function(api, reg, ctx, bad)
        local store = reg.stores[firstLayer()]
        if api.membershipVersion(store) ~= 11 or api.membershipGeneration(store) ~= 10 then
          bad("version/generation are " .. tostring(api.membershipVersion(store)) .. "/" .. tostring(api.membershipGeneration(store)) .. ", not 11/10")
        end
      end,
    })
    X.edge(problems, "the registry-wide invalidation", {
      build = function(api, reg) run(api, reg, 8) end,
      step = function(api, reg) return need(api, "invalidateMembershipAll")(reg, "geometry") end,
      named = true, grow = 21,
    })
    X.edge(problems, "the version AND the generation 9 to 10 in the same step", {
      build = function(api, reg)
        local store = reg.stores[firstLayer()]
        if api.setMembership(store, 3, 5, 1) ~= true then error("fixture: membership refused", 0) end
        if api.setMembership(store, 3, 5, 2) ~= true then error("fixture: re-assignment refused", 0) end
        run(api, reg, 7)
      end,
      step = function(api, reg) return inval(api, reg, "geometry") end,
      named = true, grow = 42,
      verify = function(api, reg, ctx, bad)
        local store = reg.stores[firstLayer()]
        if api.membershipVersion(store) ~= 10 or api.membershipGeneration(store) ~= 10 then
          bad("version/generation are " .. tostring(api.membershipVersion(store)) .. "/" .. tostring(api.membershipGeneration(store)) .. ", not 10/10")
        end
      end,
    })
    return noProblems(problems)
  end))

T.ok("2M-P2B-A2 NAMED (PROPOSED, NEEDS A RULING): the BUDGET SETTERS are byte-changing operations "
  .. "too, because a wider number is a longer header. Raising one layer's entry budget from "
  .. "9,999,999 to 10,000,000 lengthens exactly one record by one byte, and raising the membership "
  .. "capacity across the same boundary lengthens all twenty-one headers by one byte each (21). "
  .. "At the exact size the setter is accepted, one byte under it is refused whole (the old number "
  .. "kept, a receipt, nothing else touched), and it succeeds once the budget is raised. A setter "
  .. "that SHORTENS a header is accepted at exactly the budget and shrinks the bundle",
  chk(function()
    local problems = {}
    local keys = carrierKeys()
    X.edge(problems, "one layer's entry budget across a digit", {
      build = function(api, reg)
        if api.setEntryBudget(reg.stores[keys[2]], 9999999) ~= true then error("fixture: the 7 digit entry budget was refused", 0) end
      end,
      step = function(api, reg) return api.setEntryBudget(reg.stores[keys[2]], 10000000) end,
      grow = 1,
      verify = function(api, reg, ctx, bad)
        if api.entryBudget(reg.stores[keys[2]]) ~= 10000000 then bad("the entry budget is " .. tostring(api.entryBudget(reg.stores[keys[2]])) .. ", not 10000000") end
        if api.entryBudget(reg.stores[keys[3]]) ~= DEFAULT_ENTRY_BUDGET then bad("a sibling's entry budget moved") end
      end,
    })
    X.edge(problems, "the membership capacity across a digit", {
      build = function(api, reg)
        if api.setOwnerBudget(reg, 9999999) ~= true then error("fixture: the 7 digit capacity was refused", 0) end
      end,
      step = function(api, reg) return api.setOwnerBudget(reg, 10000000) end,
      grow = 21,
      verify = function(api, reg, ctx, bad)
        if api.ownerBudget(reg) ~= 10000000 or api.ownerBudget(reg.stores[keys[7]]) ~= 10000000 then bad("the capacity is not 10000000 on the registry and on a store") end
      end,
    })
    do
      local api, reg = X.fresh()
      populate(api, reg, 8, true)
      local frozenText = bundleText(api, reg)
      local big = X.bytes(api, reg)
      if api.setAggregateBudget(reg, big) ~= true then error("the budget was refused", 0) end
      X.prime(api, reg, "a shrinking setter")
      if api.setEntryBudget(reg.stores[keys[2]], 100) ~= true or api.setOwnerBudget(reg, 100) ~= true then
        problems[#problems + 1] = "a setter that SHORTENS a header was refused at the exact budget"
      end
      if X.bytes(api, reg) >= big then problems[#problems + 1] = "the setters that shorten a header did not shrink the bundle (" .. X.bytes(api, reg) .. " against " .. big .. ")" end
      if bundleText(api, reg) == frozenText then problems[#problems + 1] = "the shortening setters changed nothing" end
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-A3 NAMED (PROPOSED, NEEDS A RULING): the ORDINARY writes are guarded where a header "
  .. "digit moves and not only where a tile opens. Every membership write advances the membership "
  .. "generation, which is a field of all twenty-one records, so the write that takes it from 9 to "
  .. "10 grows the bundle by exactly 21 bytes with no tile opened; the write that takes the owned "
  .. "tile count from 9 to 10 adds that tile (the contract's tile byte formula) and one byte for "
  .. "the count's digit; a write that RE-ASSIGNS an owned cell moves BOTH the version and the "
  .. "generation, so at 9 and 9 it grows the bundle by 42 bytes; and the tenth value tile in one "
  .. "layer adds the tile and one byte for the tile count. Each is accepted at exactly its size, "
  .. "refused whole one byte under it, and succeeds once the budget is raised",
  chk(function()
    local problems = {}
    local keys = carrierKeys()
    local layer = keys[4]
    local function owned(api, reg, tiles, extra)
      for i = 0, tiles - 1 do
        if api.setMembership(reg.stores[layer], 32 * i, 5, 1) ~= true then error("fixture: membership " .. i .. " refused", 0) end
      end
      for i = 1, extra do
        if api.setMembership(reg.stores[layer], i, 5, 1) ~= true then error("fixture: extra membership " .. i .. " refused", 0) end
      end
    end
    X.edge(problems, "the membership generation 9 to 10 by a new cell", {
      build = function(api, reg) populate(api, reg, 9, false) end,
      step = function(api, reg) return api.setMembership(reg.stores[keys[3]], 9, 5, 2) end,
      grow = 21,
      verify = function(api, reg, ctx, bad)
        if api.membershipGeneration(reg) ~= 10 or api.membershipVersion(reg) ~= 1 then
          bad("version/generation are " .. tostring(api.membershipVersion(reg)) .. "/" .. tostring(api.membershipGeneration(reg)) .. ", not 1/10")
        end
        if api.countOwned(reg) ~= 10 then bad("the sidecar owns " .. tostring(api.countOwned(reg)) .. " cells, not 10") end
      end,
    })
    X.edge(problems, "the tenth owned tile", {
      build = function(api, reg) owned(api, reg, 9, 3) end,
      step = function(api, reg) return api.setMembership(reg.stores[layer], 32 * 9, 5, 1) end,
      grow = need(realApi(), "tileBytes")("membership", 9, 0, 0, 8) + 1,
      verify = function(api, reg, ctx, bad)
        if api.membershipGeneration(reg) ~= 13 then bad("the generation is " .. tostring(api.membershipGeneration(reg)) .. ", not 13, so a digit besides the tile count moved") end
      end,
    })
    X.edge(problems, "a re-assigned cell at version 9 and generation 9", {
      build = function(api, reg)
        for i = 0, 8 do
          if api.setMembership(reg.stores[layer], 0, 5, 1 + (i % 2)) ~= true then error("fixture: membership " .. i .. " refused", 0) end
        end
      end,
      step = function(api, reg) return api.setMembership(reg.stores[layer], 0, 5, 3) end,
      grow = 42,
      verify = function(api, reg, ctx, bad)
        if api.membershipGeneration(reg) ~= 10 or api.membershipVersion(reg) ~= 10 then
          bad("version/generation are " .. tostring(api.membershipVersion(reg)) .. "/" .. tostring(api.membershipGeneration(reg)) .. ", not 10/10")
        end
        if api.membershipOf(reg.stores[layer], 0, 5) ~= 3 then bad("the cell was not re-assigned") end
      end,
    })
    X.edge(problems, "the tenth value tile", {
      valueRevisionLayer = layer,
      build = function(api, reg)
        owned(api, reg, 10, 3)
        for i = 0, 8 do
          if api.set(reg.stores[layer], 32 * i, 5, valueIn(layer, 0.4), 1) ~= true then error("fixture: value " .. i .. " refused", 0) end
        end
      end,
      step = function(api, reg) return api.set(reg.stores[layer], 32 * 9, 5, valueIn(layer, 0.4), 1) end,
      grow = need(realApi(), "tileBytes")("value", 9, 0, 1, 8) + 1,
      verify = function(api, reg, ctx, bad)
        if api.get(reg.stores[layer], 32 * 9, 5) ~= valueIn(layer, 0.4) then bad("the value is not there") end
      end,
    })
    return noProblems(problems)
  end))

T.ok("2M-P2B-A4 NAMED (PROPOSED, NEEDS A RULING): OPENING A GENERATION is guarded, and the bytes it "
  .. "adds are the rollback copy of the WHOLE bundle. The first beginBundle keeps every member's "
  .. "committed record as its previous, so the bundle grows by exactly the size it had (the "
  .. "previous lengths measured in the saved bytes add up to the old total) plus the extra digits "
  .. "of the twenty-one p= fields. A SECOND begin replaces the earlier rollback copy with the "
  .. "newer one, so the growth is the difference of the two (previous-generation growth), again "
  .. "plus those digits. At exactly the grown size the begin is accepted; one byte under it, it is "
  .. "refused whole with the budget's name, every member still committed at the old generation with "
  .. "its old rollback copy, a receipt kept, and it succeeds once the budget is raised",
  chk(function()
    local problems = {}
    local function exactGrowth(ctx, bad)
      local kept, old = X.previousTotal(ctx.post), X.previousTotal(ctx.pre)
      local digits = X.pDigits(ctx.post) - X.pDigits(ctx.pre)
      if ctx.after - ctx.before ~= (kept - old) + digits then
        bad("the bundle grew by " .. (ctx.after - ctx.before) .. " bytes, not the " .. (kept - old) .. " of changed rollback copy plus " .. digits .. " p= digits")
      end
      return kept, old
    end
    X.edge(problems, "the first begin", {
      build = function(api, reg)
        populate(api, reg, 8, true)
        if need(api, "commitBundle")(reg) ~= true then error("fixture: the first commit was refused", 0) end
      end,
      step = function(api, reg) return need(api, "beginBundle")(reg) end,
      named = true,
      verify = function(api, reg, ctx, bad)
        local kept, old = exactGrowth(ctx, bad)
        if old ~= 0 then bad("the first generation already carried " .. old .. " bytes of rollback copy") end
        if kept ~= ctx.before then bad("the rollback copy is " .. kept .. " bytes, not the " .. ctx.before .. " the committed bundle measured") end
      end,
    })
    X.edge(problems, "the second begin", {
      build = function(api, reg)
        populate(api, reg, 8, true)
        if api.commitBundle(reg) ~= true or api.beginBundle(reg) ~= true then error("fixture: generation 2 did not open", 0) end
        for _, at in ipairs({ { 900, 900 }, { 100, 900 }, { 900, 100 } }) do
          if api.setMembership(reg.stores[firstLayer()], at[1], at[2], 1) ~= true then error("fixture: bulk membership refused", 0) end
        end
        if api.commitBundle(reg) ~= true then error("fixture: the second commit was refused", 0) end
      end,
      step = function(api, reg) return need(api, "beginBundle")(reg) end,
      named = true,
      verify = function(api, reg, ctx, bad)
        local kept, old = exactGrowth(ctx, bad)
        if old <= 0 then bad("the committed generation 2 carried no rollback copy") end
        if kept <= old then bad("the second rollback copy is not larger than the first, so the case does not exercise growth of the copy") end
      end,
    })
    return noProblems(problems)
  end))

T.ok("2M-P2B-A5 NAMED (PROPOSED, NEEDS A RULING): every LOAD that replaces state is preflighted "
  .. "against the aggregate budget BEFORE anything changes, from the exact bytes it would install "
  .. "and not from a stale reading. A candidate bundle of exactly the budget is accepted whole and "
  .. "one byte over is refused whole (the sidecar and all twenty layer records untouched, so there "
  .. "is no partial install), a single layer record the same, a recovery of a committed bundle the "
  .. "same, and a ROLLED-BACK recovery is judged on the bundle it restores and not on the larger "
  .. "torn bundle it was read from. Each refusal names the budget, leaves a receipt and is not "
  .. "currently over; each load succeeds after the budget is raised",
  chk(function()
    local problems = {}
    local keys = carrierKeys()
    local layer = keys[5]

    do
      local src = X.generations(nil, true)
      X.loadEdge(problems, "loadBundle", {
        target = function() return X.fresh() end,
        run = function(api, reg)
          local ok, why = need(api, "loadBundle")(reg, src.g2)
          return ok == true, why
        end,
        exact = X.total(src.g2),
        after = function(api, reg, bad)
          if not bundleEquals(X.ser(api, reg), src.g2) then bad("the loaded registry does not serialise back to the bundle it was loaded from") end
        end,
      })
      X.loadEdge(problems, "recoverBundle (current)", {
        target = function() return X.fresh() end,
        run = function(api, reg)
          local ok, why = need(api, "recoverBundle")(reg, src.g2)
          if ok == true and why ~= "CURRENT" then return false, "mode " .. tostring(why) end
          return ok == true, why
        end,
        exact = X.total(src.g2),
      })
      local torn, restored = X.total(src.g2open), X.total(src.g1)
      if torn <= restored then error("the torn bundle is not larger than the one it restores, so the case does not separate them", 0) end
      X.loadEdge(problems, "recoverBundle (rolled back)", {
        target = function() return X.fresh() end,
        run = function(api, reg)
          local ok, why = need(api, "recoverBundle")(reg, src.g2open)
          if ok == true and why ~= "ROLLED_BACK" then return false, "mode " .. tostring(why) end
          return ok == true, why
        end,
        exact = restored,
        after = function(api, reg, bad)
          if torn <= api.aggregateBudget(reg) then bad("the torn bundle fits the budget, so the case does not separate it from the restored one") end
        end,
      })
    end

    do
      -- Both registries own the same 32 cells (so they share the sidecar's version and generation,
      -- which is what a single-record load binds to); only the SOURCE has values in the second tile.
      local function build(withExtra)
        local api, reg = X.fresh()
        for i = 0, 15 do
          if api.setMembership(reg.stores[keys[1]], i, 5, 1 + (i % 4)) ~= true then error("fixture: membership refused", 0) end
          if api.setMembership(reg.stores[keys[1]], 640 + i, 640, 3) ~= true then error("fixture: membership refused", 0) end
        end
        for i = 0, 15 do
          if api.set(reg.stores[layer], i, 5, valueIn(layer, 0.4), 1 + (i % 4)) ~= true then error("fixture: value refused", 0) end
          if withExtra and api.set(reg.stores[layer], 640 + i, 640, valueIn(layer, 0.45), 3) ~= true then error("fixture: value refused", 0) end
        end
        if api.commitBundle(reg) ~= true then error("fixture: the commit was refused", 0) end
        return api, reg
      end
      local apiS, regS = build(true)
      local blob = need(apiS, "serialise")(regS.stores[layer])
      local apiT, regT = build(false)
      local old = #apiT.serialise(regT.stores[layer])
      if #blob <= old then error("the incoming record is not larger than the one it replaces", 0) end
      X.loadEdge(problems, "loadRecord", {
        target = function() return build(false) end,
        run = function(api, reg)
          local got, why = need(api, "loadRecord")(reg, layer, blob)
          return got ~= nil, why
        end,
        exact = X.bytes(apiT, regT) - old + #blob,
        after = function(api, reg, bad)
          if api.serialise(reg.stores[layer]) ~= blob then bad("the installed record is not the bytes that were loaded") end
        end,
      })
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-A6 NAMED (PROPOSED, NEEDS A RULING): a HISTORICAL refusal and a CURRENTLY over-budget "
  .. "state are different facts. Lowering the budget one byte under the bundle's size is accepted "
  .. "and makes the bundle currently over, with revalidateAggregate refusing by name and changing "
  .. "nothing; while it is over, an operation that GROWS the bundle (a new sidecar tile, a new "
  .. "value tile) is refused whole and leaves a receipt, but a byte-neutral overwrite and the "
  .. "commit of an open generation are accepted and a SHRINKING operation is accepted, because "
  .. "they are the way back under. A successful revalidation clears the current state and the "
  .. "receipt remains; a raised budget clears it the same way and the receipt still remains. A "
  .. "receipt is never what says the bundle is over", chk(function()
    local problems = {}
    local api, reg = X.fresh()
    local keys = carrierKeys()
    local store = reg.stores[keys[1]]
    populate(api, reg, 8, true)
    if api.setMembership(store, 500, 500, 3) ~= true then error("fixture: the second sidecar tile was refused", 0) end
    local over, reval, fault = need(api, "isOverAggregateBudget"), need(api, "revalidateAggregate"), need(api, "aggregateBudgetFault")
    local b0 = X.bytes(api, reg)
    if over(reg) ~= false or reval(reg) ~= true then problems[#problems + 1] = "a fresh bundle is not within its budget" end
    if fault(reg) ~= nil then problems[#problems + 1] = "a fresh registry already carries a refusal receipt" end
    if need(api, "setAggregateBudget")(reg, b0 - 1) ~= true then error("the budget one byte under the size was refused", 0) end
    if over(reg) ~= true then problems[#problems + 1] = "the bundle one byte over its lowered budget is not currently over" end
    local frozen, frozenText = regState(api, reg), bundleText(api, reg)
    local ok, why = reval(reg)
    if ok == true or why ~= X.WHY then problems[#problems + 1] = "revalidateAggregate answered " .. tostring(ok) .. " " .. tostring(why) .. " while over" end
    if regState(api, reg) ~= frozen or bundleText(api, reg) ~= frozenText then problems[#problems + 1] = "revalidateAggregate changed the registry" end
    if over(reg) ~= true then problems[#problems + 1] = "revalidateAggregate cleared a state it did not fix" end
    if fault(reg) ~= nil then problems[#problems + 1] = "a revalidation that refused wrote a receipt of a refused operation" end

    local growth = {
      { "a new sidecar tile", function() return api.setMembership(reg.stores[keys[5]], 900, 900, 5) end },
      { "a new value tile", function() return api.set(store, 500, 500, valueIn(keys[1], 0.4), 3) end },
    }
    for _, r in ipairs(growth) do
      local atBefore = X.bytes(api, reg)
      local got = r[2]()
      if got == true then problems[#problems + 1] = r[1] .. " was ACCEPTED while the bundle was over its budget" end
      if X.bytes(api, reg) ~= atBefore then problems[#problems + 1] = r[1] .. " changed the bytes" end
    end
    if bundleText(api, reg) ~= frozenText then problems[#problems + 1] = "the refused growth changed the saved bytes" end
    local f = fault(reg)
    if type(f) ~= "table" or f.reason ~= X.WHY then problems[#problems + 1] = "the refused growth left no receipt naming " .. X.WHY end
    if over(reg) ~= true then problems[#problems + 1] = "the bundle stopped being over after refusals that changed nothing" end

    local beforeSame = X.bytes(api, reg)
    if api.setMembership(store, 3, 5, 1 + (3 % 4)) ~= true then problems[#problems + 1] = "re-asserting an owned cell was refused while over" end
    if api.set(store, 0, 5, valueIn(keys[1], 0.77), 1) ~= true then problems[#problems + 1] = "overwriting a value was refused while over" end
    if X.bytes(api, reg) ~= beforeSame then problems[#problems + 1] = "the byte-neutral overwrites changed the size (" .. beforeSame .. " to " .. X.bytes(api, reg) .. ")" end
    if need(api, "commitBundle")(reg) ~= true then problems[#problems + 1] = "committing the open generation (byte-neutral) was refused while over" end
    if X.bytes(api, reg) ~= beforeSame then problems[#problems + 1] = "the commit changed the size" end
    if over(reg) ~= true then problems[#problems + 1] = "the byte-neutral operations cleared an over state they did not fix" end

    local receipt = deepDump(fault(reg))
    local beforeShrink = X.bytes(api, reg)
    if need(api, "invalidateMembership")(store, "plough") ~= true then problems[#problems + 1] = "an invalidation that SHRINKS the sidecar was refused while over" end
    if X.bytes(api, reg) >= beforeShrink then problems[#problems + 1] = "the invalidation did not shrink the bundle, so the case does not separate shrinking" end
    if over(reg) ~= false then problems[#problems + 1] = "after the shrink the bundle is still currently over (" .. X.bytes(api, reg) .. " against " .. api.aggregateBudget(reg) .. ")" end
    if reval(reg) ~= true then problems[#problems + 1] = "revalidation refused a bundle that fits" end
    if deepDump(fault(reg)) ~= receipt then problems[#problems + 1] = "the receipt changed when the bundle came back under" end

    if api.setAggregateBudget(reg, X.bytes(api, reg) - 1) ~= true or over(reg) ~= true then problems[#problems + 1] = "the budget could not be lowered under the shrunk bundle" end
    local before2 = bundleText(api, reg)
    if api.setAggregateBudget(reg, X.bytes(api, reg) + 1) ~= true or over(reg) ~= false or reval(reg) ~= true then
      problems[#problems + 1] = "a raised budget did not clear the current over state"
    end
    if bundleText(api, reg) ~= before2 then problems[#problems + 1] = "raising the budget changed saved bytes" end
    if deepDump(fault(reg)) ~= receipt then problems[#problems + 1] = "raising the budget cleared or changed the historical receipt" end
    for _, badBudget in ipairs({ -1, 1.5, "100", 0 / 0, math.huge, true }) do
      local got, whyBad = api.setAggregateBudget(reg, badBudget)
      if got == true or type(whyBad) ~= "string" or whyBad == "" then problems[#problems + 1] = "budget " .. tostring(badBudget) .. " was not refused by name" end
    end
    if over(reg) ~= false or deepDump(fault(reg)) ~= receipt then problems[#problems + 1] = "a refused budget value changed the over state or the receipt" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-A7 NAMED (PROPOSED, NEEDS A RULING): the guard's allowance is CUMULATIVE. A budget is "
  .. "checked against what many small writes add up to and not against each write alone, so a long "
  .. "run of fresh value writes that individually fit still stops at the write that crosses the "
  .. "budget. A twin registry with no budget pressure records the exact size after each of forty "
  .. "fresh values in an already-open value tile. A registry whose budget is one byte under the size "
  .. "after the thirtieth accepts writes one to twenty-nine (each measuring exactly the twin's "
  .. "size), refuses the thirtieth WHOLE (the bytes still the twin's twenty-ninth, a historical "
  .. "receipt naming the budget, the bundle not currently over) and accepts it once the budget is "
  .. "raised to exactly the twin's thirtieth. A registry at exactly that budget accepts thirty and "
  .. "refuses the thirty-first the same way. A guard that forgot what the earlier writes added would "
  .. "accept all forty",
  chk(function()
    local problems = {}
    local layer = firstLayer()
    local N, K = 40, 30
    local function build()
      local api, reg = X.fresh()
      populate(api, reg, 8, true)
      for i = 0, N - 1 do
        if api.setMembership(reg.stores[layer], i, 6, 1) ~= true then error("fixture: membership " .. i .. " refused", 0) end
      end
      return api, reg
    end
    local function write(api, reg, i) return api.set(reg.stores[layer], i, 6, valueIn(layer, 0.4), 1) end
    local tApi, tReg = build()
    local sizes = { [0] = X.bytes(tApi, tReg) }
    for i = 1, N do
      if write(tApi, tReg, i - 1) ~= true then error("fixture: the twin value write " .. i .. " was refused", 0) end
      sizes[i] = X.bytes(tApi, tReg)
      if sizes[i] <= sizes[i - 1] then error("fixture: value write " .. i .. " did not grow the bundle", 0) end
    end
    local function run(label, budget, accepted)
      local api, reg = build()
      if X.bytes(api, reg) ~= sizes[0] then error("fixture: the twin does not start where this registry does", 0) end
      if need(api, "setAggregateBudget")(reg, budget) ~= true then error(label .. ": the budget was refused", 0) end
      for i = 1, accepted do
        local ok = write(api, reg, i - 1)
        if ok ~= true then problems[#problems + 1] = label .. ": value write " .. i .. " of " .. accepted .. " was refused (" .. tostring(ok) .. ") with the budget not yet reached"; return api, reg end
        if X.bytes(api, reg) ~= sizes[i] then problems[#problems + 1] = label .. ": after write " .. i .. " the bundle measures " .. X.bytes(api, reg) .. ", not the twin's " .. sizes[i] end
      end
      local frozen, frozenText = budgetRegState(api, reg), bundleText(api, reg)
      local revisions = budgetRevisions(reg)
      local ok = write(api, reg, accepted)
      if ok == true then problems[#problems + 1] = label .. ": write " .. (accepted + 1) .. " was ACCEPTED past a budget of " .. budget .. " (the bundle now measures " .. X.bytes(api, reg) .. ")" end
      checkBudgetRevisions(reg, revisions, layer, 1, problems, label)
      if budgetRegState(api, reg) ~= frozen or bundleText(api, reg) ~= frozenText or X.bytes(api, reg) ~= sizes[accepted] then
        problems[#problems + 1] = label .. ": the refused write changed the registry"
      end
      local fault = need(api, "aggregateBudgetFault")(reg)
      if type(fault) ~= "table" or fault.reason ~= X.WHY then problems[#problems + 1] = label .. ": the refused write left no receipt naming " .. X.WHY end
      if api.isOverAggregateBudget(reg) ~= false then problems[#problems + 1] = label .. ": the refusal left the bundle currently over" end
      return api, reg
    end
    local api1, reg1 = run("one byte under the thirtieth size", sizes[K] - 1, K - 1)
    if need(api1, "setAggregateBudget")(reg1, sizes[K]) ~= true then error("the budget could not be raised", 0) end
    if write(api1, reg1, K - 1) ~= true or X.bytes(api1, reg1) ~= sizes[K] then
      problems[#problems + 1] = "the thirtieth write after the budget was raised to " .. sizes[K] .. " answered otherwise or measured " .. X.bytes(api1, reg1)
    end
    run("exactly the thirtieth size", sizes[K], K)
    return noProblems(problems)
  end))

T.ok("2M-P2B-A8 NAMED (PROPOSED, NEEDS A RULING): the historical receipt keeps the FIRST refusal. A "
  .. "second refusal, from a different operation and under a different budget, is refused whole "
  .. "like the first and leaves the receipt byte for byte as it was: the budget in force at the "
  .. "first refusal and the size that refusal would have produced. A later refusal is not allowed "
  .. "to rewrite when or why the first one happened",
  chk(function()
    local problems = {}
    local api, reg = X.fresh()
    local keys = carrierKeys()
    local store = reg.stores[keys[1]]
    populate(api, reg, 8, true)
    if api.setMembership(store, 500, 500, 3) ~= true then error("fixture: the second sidecar tile was refused", 0) end
    local b0 = X.bytes(api, reg)
    if need(api, "setAggregateBudget")(reg, b0) ~= true then error("the budget was refused", 0) end
    local fault = need(api, "aggregateBudgetFault")
    if fault(reg) ~= nil then error("fixture: a fresh registry carries a receipt", 0) end
    local ok1 = api.setMembership(reg.stores[keys[5]], 900, 900, 5)
    if ok1 == true then problems[#problems + 1] = "a new sidecar tile was ACCEPTED at a budget equal to the bundle" end
    local first = fault(reg)
    if type(first) ~= "table" or first.reason ~= X.WHY then
      problems[#problems + 1] = "the first refusal left no receipt naming " .. X.WHY
      return noProblems(problems)
    end
    if first.budget ~= b0 then problems[#problems + 1] = "the receipt records a budget of " .. tostring(first.budget) .. ", not the " .. b0 .. " in force" end
    if type(first.at) ~= "number" or first.at <= b0 then problems[#problems + 1] = "the receipt's size " .. tostring(first.at) .. " is not the over-budget size the refusal prevented" end
    local dumped = deepDump(first)
    if need(api, "setAggregateBudget")(reg, b0 + 5) ~= true then error("the budget could not be raised", 0) end
    local frozen = bundleText(api, reg)
    local ok2 = api.set(store, 500, 500, valueIn(keys[1], 0.4), 3)
    if ok2 == true then problems[#problems + 1] = "a new value tile was ACCEPTED five bytes over a budget equal to the bundle" end
    if bundleText(api, reg) ~= frozen or X.bytes(api, reg) ~= b0 then problems[#problems + 1] = "the second refusal changed the registry" end
    local second = fault(reg)
    if type(second) ~= "table" then problems[#problems + 1] = "the second refusal removed the receipt"
    elseif deepDump(second) ~= dumped then
      problems[#problems + 1] = "the second refusal rewrote the receipt from " .. dumped .. " to " .. deepDump(second)
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-A9 NAMED (PROPOSED, NEEDS A RULING): while the bundle is currently over a lowered "
  .. "budget, an operation that changes NO byte is accepted even though it is not a no-op, because "
  .. "it is neither growth nor a way out and refusing it would only strand the player, and one "
  .. "that grows the bundle is still refused whole. A new cell in a sidecar tile that is already "
  .. "owned moves the membership generation without a digit boundary, so it is a real write that "
  .. "leaves the size exactly where it was (the generation moves, the cell reads back, no receipt "
  .. "is written, the bundle stays over). Importing again the coarse cells a layer already holds, "
  .. "with the same values, is the same case for an import (it applies and adds nothing); an "
  .. "import of a NEW coarse cell grows the bundle, is refused whole and names the budget, and "
  .. "neither import changes a stored baseline. Raising the budget is how the player gets back",
  chk(function()
    local problems = {}
    local over = need(realApi(), "isOverAggregateBudget")
    do
      local api, reg = X.fresh()
      local keys = carrierKeys()
      local store = reg.stores[keys[1]]
      populate(api, reg, 3, true)
      if api.setMembership(store, 500, 500, 3) ~= true then error("fixture: the second sidecar tile was refused", 0) end
      local b0 = X.bytes(api, reg)
      local mg0 = need(api, "membershipGeneration")(reg)
      if need(api, "setAggregateBudget")(reg, b0 - 1) ~= true then error("the budget one byte under the size was refused", 0) end
      if over(reg) ~= true then error("fixture: the lowered budget did not make the bundle over", 0) end
      if api.membershipOf(store, 3, 5) ~= nil then error("fixture: the cell was already owned", 0) end
      local ok = api.setMembership(reg.stores[keys[2]], 3, 5, 2)
      if ok ~= true then problems[#problems + 1] = "a new cell in an owned sidecar tile was refused while over (" .. tostring(ok) .. "), though it adds no bytes" end
      if api.membershipOf(store, 3, 5) ~= 2 then problems[#problems + 1] = "the cell did not take the owner it was given" end
      if need(api, "membershipGeneration")(reg) ~= mg0 + 1 then problems[#problems + 1] = "the generation is " .. tostring(api.membershipGeneration(reg)) .. ", not " .. (mg0 + 1) .. ", so the write was a no-op and the case proves nothing" end
      if X.bytes(api, reg) ~= b0 then problems[#problems + 1] = "the write changed the bundle from " .. b0 .. " to " .. X.bytes(api, reg) .. ", so it is not the byte-neutral case" end
      if need(api, "aggregateBudgetFault")(reg) ~= nil then problems[#problems + 1] = "an accepted write left a refusal receipt" end
      if over(reg) ~= true then problems[#problems + 1] = "the byte-neutral write cleared an over state it did not fix" end
    end
    do
      local layer = firstLayer()
      local api, reg = X.fresh()
      local store = reg.stores[layer]
      seedImportMembership(api, store, 4)
      local expect = function(i) return valueIn(layer, i / 7) end
      local first = openImport(api, store, layer, 3, expect)
      local applied = need(api, "commitImport")(store, first)
      if type(applied) ~= "number" or applied < 1 then error("fixture: the first import answered " .. tostring(applied), 0) end
      local baselines = need(api, "countBaselines")(store)
      local b0 = X.bytes(api, reg)
      if need(api, "setAggregateBudget")(reg, b0 - 1) ~= true then error("the budget was refused", 0) end
      if over(reg) ~= true then error("fixture: the lowered budget did not make the bundle over", 0) end
      local text0 = bundleText(api, reg)
      local again = openImport(api, store, layer, 3, expect)
      local got, why = need(api, "commitImport")(store, again)
      if got ~= applied then problems[#problems + 1] = "importing the same coarse cells again answered " .. tostring(got) .. " " .. tostring(why) .. " while over, not the " .. applied .. " cells it covers" end
      if X.bytes(api, reg) ~= b0 or bundleText(api, reg) ~= text0 or need(api, "countBaselines")(store) ~= baselines then
        problems[#problems + 1] = "the repeated import changed the bundle or the baselines"
      end
      if need(api, "aggregateBudgetFault")(reg) ~= nil then problems[#problems + 1] = "the accepted repeated import left a refusal receipt" end
      local grow = openImport(api, store, layer, 4, expect)
      local gGot, gWhy = need(api, "commitImport")(store, grow)
      if gGot ~= nil then problems[#problems + 1] = "an import of a new coarse cell was ACCEPTED while over (" .. tostring(gGot) .. ")" end
      if gWhy ~= X.WHY then problems[#problems + 1] = "the growing import was refused with " .. tostring(gWhy) .. ", not " .. X.WHY end
      if X.bytes(api, reg) ~= b0 or bundleText(api, reg) ~= text0 or need(api, "countBaselines")(store) ~= baselines then
        problems[#problems + 1] = "the refused growing import changed the bundle or the baselines"
      end
      local f = need(api, "aggregateBudgetFault")(reg)
      if type(f) ~= "table" or f.reason ~= X.WHY then problems[#problems + 1] = "the refused growing import left no receipt naming " .. X.WHY end
      if over(reg) ~= true then problems[#problems + 1] = "the refused import cleared or changed the over state" end
      if need(api, "setAggregateBudget")(reg, b0 + 4096) ~= true then error("the budget could not be raised", 0) end
      local retry = openImport(api, store, layer, 4, expect)
      if need(api, "commitImport")(store, retry) == nil or need(api, "countBaselines")(store) ~= baselines + 1 then
        problems[#problems + 1] = "the growing import was not accepted once the budget was raised"
      end
    end
    return noProblems(problems)
  end))
-- =========================================================================================
-- T. The bundle TRANSACTION: one sidecar and twenty layer records, begun, committed and
--    recovered as ONE unit
-- =========================================================================================
-- A save writes twenty-one files and can be interrupted part way, so what a load finds is a
-- MIX of generations. Every member therefore carries the complete COMMITTED record it replaced
-- as a rollback copy, and the only recovery is a recovery of the WHOLE bundle: the previous
-- committed bundle must be complete and consistent with itself before anything is installed, and
-- a registry is changed by an operation that is valid in every part or not at all. A single
-- layer is never rolled back on its own, because a layer rolled back beside siblings that were
-- not is a layer bound to a membership the rest of the world no longer has.
--
-- The names below that are marked PROPOSED are this gate's proposal. The rows pin behaviour; the
-- spellings are open to a ruling.

-- A registry holding the bundle the row is NOT loading, so a load that quietly installed part
-- of the input would show as a difference.
function X.other()
  local api, reg = X.fresh()
  populate(api, reg, 3, true)
  return api, reg
end

-- The same two generations as X.generations, but generation 2 changes ONE VALUE and no
-- membership, so every record keeps its binding (mv, mg) and only the generation differs.
function X.valueGens()
  local api, reg = X.committed()
  local keys = carrierKeys()
  local g1 = X.ser(api, reg)
  if need(api, "beginBundle")(reg) ~= true then error("fixture: beginBundle refused", 0) end
  if api.set(reg.stores[keys[1]], 3, 5, valueIn(keys[1], 0.77), 4) ~= true then error("fixture: the value write was refused", 0) end
  local g2open = X.ser(api, reg)
  if need(api, "commitBundle")(reg) ~= true then error("fixture: the second commit was refused", 0) end
  return { api = api, reg = reg, keys = keys, g1 = g1, g2open = g2open, g2 = X.ser(api, reg) }
end

-- Audit ONE refused whole-bundle operation. spec.make() returns a fresh target (api, reg);
-- spec.run(api, reg) runs the operation. The answer must be exactly nil and a reason (a trailing
-- colon in spec.want means a prefix), the registry's every byte and field must be as it was, a
-- second identical call must answer the same, and migration must be reopened only when the row
-- says it is (spec.reopens true) and left closed otherwise (false).
function X.refuse(problems, label, spec)
  local api, reg = spec.make()
  local function bad(msg) problems[#problems + 1] = label .. ": " .. msg end
  local frozen = regState(api, reg)
  local frozenText = bundleText(api, reg)
  local ok, why = spec.run(api, reg)
  if ok == true then bad("was ACCEPTED"); return end
  if ok ~= nil then bad("refused with " .. tostring(ok) .. " as the first answer, not nil") end
  if type(why) ~= "string" or why == "" then
    bad("refused without a reason")
  elseif spec.want ~= nil then
    local wants = type(spec.want) == "table" and spec.want or { spec.want }
    local hit = false
    for _, want in ipairs(wants) do
      if (want:sub(-1) == ":") and why:sub(1, #want) == want or why == want then hit = true end
    end
    if not hit then bad("refused with " .. why .. ", not " .. table.concat(wants, " or ")) end
  end
  if regState(api, reg) ~= frozen then bad("CHANGED a store, the sidecar or the permission revision") end
  local m = need(api, "migrationState")(reg)
  if spec.reopens == true then
    if m.reopened ~= true then bad("did not reopen migration") end
    if need(api, "holdState")(reg).migration ~= true then bad("did not hold the player's attention on the reopened migration") end
  else
    if bundleText(api, reg) ~= frozenText then bad("CHANGED the bytes of a record") end
    if m.reopened ~= false or next(m.discovered) ~= nil then bad("reopened migration") end
  end
  local ok2, why2 = spec.run(api, reg)
  if ok2 ~= nil or why2 ~= why then bad("a second identical call answered " .. tostring(ok2) .. " " .. tostring(why2)) end
end

-- Is every record of the bundle at generation g, committed or not as asked, with the stated
-- rollback copy?
function X.members(bundle)
  local out = { { "membership", bundle.membership } }
  for _, k in ipairs(carrierKeys()) do out[#out + 1] = { k, bundle.layers[k] } end
  return out
end

T.ok("2M-P2B-T1 NAMED (PROPOSED, NEEDS A RULING): a bundle is begun, written and committed as ONE "
  .. "transaction over twenty-one members. A fresh registry is generation 1 and not yet committed, "
  .. "so it cannot be begun; its first commit seals it; a second commit is refused by name. Begin "
  .. "moves EVERY member to generation 2 uncommitted, each carrying the complete committed "
  .. "generation-1 record it replaced as its rollback copy, byte for byte and without a rollback "
  .. "copy of its own (a copy never nests). Begin on an open generation is refused by name. Commit "
  .. "is byte-neutral and KEEPS the rollback copy, and the bundle's exact byte count is the sum of "
  .. "the twenty-one records", chk(function()
    local problems = {}
    local api, reg = X.fresh()
    local begin, commit = need(api, "beginBundle"), need(api, "commitBundle")
    local ok0, why0 = begin(reg)
    if ok0 ~= nil or why0 ~= "CURRENT_NOT_COMMITTED" then problems[#problems + 1] = "begin on a fresh uncommitted bundle answered " .. tostring(ok0) .. " " .. tostring(why0) .. ", not CURRENT_NOT_COMMITTED" end
    populate(api, reg, 8, true)
    local fresh = X.ser(api, reg)
    for _, m in ipairs(X.members(fresh)) do
      if headerField(m[2], "gen") ~= "1" or headerField(m[2], "cm") ~= "0" then problems[#problems + 1] = m[1] .. " is not generation 1, uncommitted, before the first commit" end
    end
    if commit(reg) ~= true then error("the first commit was refused", 0) end
    local ok1, why1 = commit(reg)
    if ok1 ~= nil or why1 ~= "ALREADY_COMMITTED" then problems[#problems + 1] = "a second commit answered " .. tostring(ok1) .. " " .. tostring(why1) .. ", not ALREADY_COMMITTED" end
    local g1 = X.ser(api, reg)
    for _, m in ipairs(X.members(g1)) do
      if headerField(m[2], "gen") ~= "1" or headerField(m[2], "cm") ~= "1" then problems[#problems + 1] = m[1] .. " is not generation 1 committed after the first commit" end
      if splitRecord(m[2]).prev ~= "" then problems[#problems + 1] = m[1] .. " carries a rollback copy before any generation was begun" end
    end
    if X.bytes(api, reg) ~= X.total(g1) then problems[#problems + 1] = "bundleBytes is not the sum of the twenty-one records" end
    local keys = carrierKeys()
    if begin(reg) ~= true then error("begin was refused on a committed bundle", 0) end
    local open = X.ser(api, reg)
    for _, m in ipairs(X.members(open)) do
      if headerField(m[2], "gen") ~= "2" or headerField(m[2], "cm") ~= "0" then problems[#problems + 1] = m[1] .. " is not generation 2 uncommitted after begin" end
    end
    if splitRecord(open.membership).prev ~= g1.membership then problems[#problems + 1] = "the sidecar's rollback copy is not the committed generation-1 record" end
    for _, k in ipairs(keys) do
      if splitRecord(open.layers[k]).prev ~= g1.layers[k] then problems[#problems + 1] = k .. "'s rollback copy is not the committed generation-1 record" end
    end
    local ok2, why2 = begin(reg)
    if ok2 ~= nil or why2 ~= "CURRENT_NOT_COMMITTED" then problems[#problems + 1] = "begin on an open generation answered " .. tostring(ok2) .. " " .. tostring(why2) .. ", not CURRENT_NOT_COMMITTED" end
    if X.ser(api, reg).membership ~= open.membership then problems[#problems + 1] = "a refused begin changed the sidecar" end
    if X.bytes(api, reg) ~= X.total(open) then problems[#problems + 1] = "bundleBytes is not the sum of the open bundle's records" end
    if api.set(reg.stores[keys[2]], 2, 5, valueIn(keys[2], 0.66), 3) ~= true then error("the write inside the open generation was refused", 0) end
    local before = X.bytes(api, reg)
    if commit(reg) ~= true then error("the second commit was refused", 0) end
    if X.bytes(api, reg) ~= before then problems[#problems + 1] = "commit changed the byte count (" .. before .. " to " .. X.bytes(api, reg) .. "), so it is not byte-neutral" end
    local g2 = X.ser(api, reg)
    for _, m in ipairs(X.members(g2)) do
      if headerField(m[2], "gen") ~= "2" or headerField(m[2], "cm") ~= "1" then problems[#problems + 1] = m[1] .. " is not generation 2 committed after the second commit" end
    end
    if splitRecord(g2.membership).prev ~= g1.membership then problems[#problems + 1] = "commit dropped or changed the sidecar's rollback copy" end
    for _, k in ipairs(keys) do
      if splitRecord(g2.layers[k]).prev ~= g1.layers[k] then problems[#problems + 1] = "commit dropped or changed " .. k .. "'s rollback copy" end
    end
    if g2.layers[keys[2]] == g1.layers[keys[2]] then problems[#problems + 1] = "the committed generation does not carry the write" end
    if begin(reg) ~= true then error("begin was refused for generation 3", 0) end
    local g3open = X.ser(api, reg)
    for _, m in ipairs(X.members(g3open)) do
      if headerField(m[2], "gen") ~= "3" then problems[#problems + 1] = m[1] .. " is not generation 3" end
      local parts = splitRecord(m[2])
      if parts.prev == "" then problems[#problems + 1] = m[1] .. " has no rollback copy at generation 3" end
      local inner = splitRecord(parts.prev)
      if inner == nil or inner.prev ~= "" then problems[#problems + 1] = m[1] .. "'s rollback copy nests another rollback copy, so the chain is not bounded at one generation" end
    end
    if splitRecord(g3open.membership).prev ~= X.dropPrev(g2.membership) then problems[#problems + 1] = "generation 3's sidecar rollback copy is not generation 2 without its own copy" end
    for _, k in ipairs(keys) do
      if splitRecord(g3open.layers[k]).prev ~= X.dropPrev(g2.layers[k]) then problems[#problems + 1] = k .. "'s generation-3 rollback copy is not generation 2 without its own copy" end
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T2 NAMED (PROPOSED, NEEDS A RULING): a save INTERRUPTED before the commit recovers the "
  .. "previous committed bundle WHOLE. A bundle at generation 2 uncommitted, handed to a registry "
  .. "that holds something else, is recovered as `true, ROLLED_BACK`: every one of the twenty layer "
  .. "records and, once the rollback hold is acknowledged, the sidecar record are byte for byte the "
  .. "committed generation-1 bundle, with its membership and its values, and none of generation 2's. "
  .. "Until it is acknowledged the rollback is a HOLD the player can see, persisted in the sidecar "
  .. "record. The recovered bundle shares ONE live sidecar and can begin its next generation",
  chk(function()
    local problems = {}
    local G = X.generations(nil, false)
    local api, reg = X.other()
    local ok, mode = need(api, "recoverBundle")(reg, G.g2open)
    if ok ~= true or mode ~= "ROLLED_BACK" then error("the interrupted save was not rolled back: " .. tostring(ok) .. " " .. tostring(mode), 0) end
    local held = need(api, "holdState")(reg)
    if held.held ~= true or held.rollback ~= true or held.migration ~= false then problems[#problems + 1] = "the rollback is not a hold the player can see" end
    if headerField(need(api, "serialiseMembership")(reg), "hd") ~= "2" then problems[#problems + 1] = "the hold is not persisted in the sidecar record" end
    local after = X.ser(api, reg)
    for _, k in ipairs(G.keys) do
      if after.layers[k] ~= G.g1.layers[k] then problems[#problems + 1] = k .. " is not the committed generation-1 record" end
    end
    for _, k in ipairs(G.keys) do
      if not rawequal(sidecarOf(api, reg.stores[k]), sidecarOf(api, reg)) then problems[#problems + 1] = k .. " does not share the one live sidecar" end
    end
    if api.membershipOf(reg.stores[G.keys[1]], 40, 7) ~= nil then problems[#problems + 1] = "a generation-2 cell survived the rollback" end
    if api.membershipOf(reg.stores[G.keys[1]], 0, 5) ~= 1 then problems[#problems + 1] = "a generation-1 cell is missing after the rollback" end
    if api.get(reg.stores[G.keys[1]], 40, 7) ~= nil then problems[#problems + 1] = "a generation-2 value survived the rollback" end
    local api3, reg3 = X.fresh()
    if need(api3, "loadBundle")(reg3, G.g1) ~= true then error("generation 1 does not load", 0) end
    if valueDump(api, reg, 8) ~= valueDump(api3, reg3, 8) then problems[#problems + 1] = "the recovered values are not generation 1's values" end
    if need(api, "acknowledgeHold")(reg, "rollback") ~= true then problems[#problems + 1] = "the rollback hold could not be acknowledged" end
    if need(api, "holdState")(reg).held ~= false then problems[#problems + 1] = "the hold remains after it was acknowledged" end
    if X.ser(api, reg).membership ~= G.g1.membership then problems[#problems + 1] = "after the hold is acknowledged the sidecar is not the committed generation-1 record" end
    local again, why = need(api, "acknowledgeHold")(reg, "rollback")
    if again ~= nil or why ~= "NO_HOLD" then problems[#problems + 1] = "acknowledging a hold that is not there answered " .. tostring(again) .. " " .. tostring(why) end
    if need(api, "beginBundle")(reg) ~= true then problems[#problems + 1] = "the recovered bundle cannot begin its next generation" end
    if need(api, "commitBundle")(reg) ~= true then problems[#problems + 1] = "the recovered bundle cannot commit its next generation" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T3 NAMED (PROPOSED, NEEDS A RULING): a bundle that is committed at its newest generation "
  .. "in EVERY member is recovered as `true, CURRENT`, whether it is generation 2 with a rollback "
  .. "copy or a first generation without one, with no rollback hold, and it re-serialises to the "
  .. "same bytes. The same committed bundle is also what a strict load accepts", chk(function()
    local problems = {}
    local G = X.generations(nil, false)
    for _, case in ipairs({ { "generation 2", G.g2 }, { "generation 1", G.g1 } }) do
      local api, reg = X.other()
      local ok, mode = need(api, "recoverBundle")(reg, case[2])
      if ok ~= true or mode ~= "CURRENT" then problems[#problems + 1] = case[1] .. " was recovered as " .. tostring(ok) .. " " .. tostring(mode) .. ", not true CURRENT" end
      if need(api, "holdState")(reg).held ~= false then problems[#problems + 1] = case[1] .. " set a hold although nothing was rolled back" end
      if not bundleEquals(X.ser(api, reg), case[2]) then problems[#problems + 1] = case[1] .. " does not re-serialise to the same bytes" end
      local api2, reg2 = X.other()
      if need(api2, "loadBundle")(reg2, case[2]) ~= true then problems[#problems + 1] = case[1] .. " was refused by a strict load" end
      if not bundleEquals(X.ser(api2, reg2), case[2]) then problems[#problems + 1] = case[1] .. " does not re-serialise to the same bytes after a strict load" end
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T5 NAMED (PROPOSED, NEEDS A RULING): misuse is refused by name and changes nothing. "
  .. "No registry is NO_REGISTRY and no bundle is NO_BUNDLE for BOTH loads. A FIRST save that was "
  .. "interrupted, before anything was ever committed, has no committed generation to fall back to "
  .. "and is refused as NO_COMMITTED_GENERATION by a recovery, while the very same uncommitted "
  .. "first-generation bundle is a valid strict load. A fresh registry's own bundle always loads "
  .. "back", chk(function()
    local problems = {}
    local api = realApi()
    for _, op in ipairs({ "loadBundle", "recoverBundle" }) do
      local a, b = need(api, op)(nil, { membership = "", layers = {} })
      if a ~= nil or b ~= "NO_REGISTRY" then problems[#problems + 1] = op .. " with no registry answered " .. tostring(a) .. " " .. tostring(b) .. ", not NO_REGISTRY" end
      local _, reg = X.fresh()
      for _, bad in ipairs({ "x", 7, false }) do
        local c, d = need(api, op)(reg, bad)
        if c ~= nil or d ~= "NO_BUNDLE" then problems[#problems + 1] = op .. " with " .. type(bad) .. " answered " .. tostring(c) .. " " .. tostring(d) .. ", not NO_BUNDLE" end
      end
      local c, d = need(api, op)(reg, nil)
      if c ~= nil or d ~= "NO_BUNDLE" then problems[#problems + 1] = op .. " with no bundle answered " .. tostring(c) .. " " .. tostring(d) .. ", not NO_BUNDLE" end
    end
    local apiF, regF = X.fresh()
    populate(apiF, regF, 8, true)
    local first = X.ser(apiF, regF)
    X.refuse(problems, "an interrupted FIRST save recovered", {
      make = X.other, run = function(a, r) return need(a, "recoverBundle")(r, first) end, want = "NO_COMMITTED_GENERATION", reopens = false })
    local apiL, regL = X.other()
    if need(apiL, "loadBundle")(regL, first) ~= true then problems[#problems + 1] = "an uncommitted first-generation bundle was refused by a strict load" end
    if not bundleEquals(X.ser(apiL, regL), first) then problems[#problems + 1] = "an uncommitted first-generation bundle does not round-trip" end
    local apiE, regE = X.fresh()
    local apiN, regN = X.other()
    if need(apiN, "loadBundle")(regN, X.ser(apiE, regE)) ~= true then problems[#problems + 1] = "a fresh registry's own empty bundle does not load back" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T7 NAMED (PROPOSED, NEEDS A RULING): there is NO per-layer rollback. Recovering one "
  .. "registry-bound layer on its own is refused as BUNDLE_ROLLBACK_ONLY, and a single layer record "
  .. "of another generation is refused as LAYER_GENERATION_MISMATCH, both leaving every byte as it "
  .. "was. A single record that IS a member of the live generation, byte for byte, is accepted "
  .. "and changes nothing", chk(function()
    local problems = {}
    local V = X.valueGens()
    local keys = V.keys
    local k = keys[3]
    X.refuse(problems, "recoverCommitted on one layer of an open generation", {
      make = function()
        local api, reg = X.fresh()
        if need(api, "loadBundle")(reg, V.g2open) ~= true then error("the open generation does not load", 0) end
        return api, reg
      end,
      run = function(api, reg) return need(api, "recoverCommitted")(reg.geom, V.g2open.layers[k]) end,
      want = "BUNDLE_ROLLBACK_ONLY", reopens = false })
    X.refuse(problems, "a generation-1 layer loaded into a generation-2 registry", {
      make = function()
        local api, reg = X.fresh()
        if need(api, "loadBundle")(reg, V.g2) ~= true then error("generation 2 does not load", 0) end
        return api, reg
      end,
      run = function(api, reg) return need(api, "loadRecord")(reg, k, V.g1.layers[k]) end,
      want = "LAYER_GENERATION_MISMATCH", reopens = false })
    X.refuse(problems, "a generation-2 layer loaded into a generation-1 registry", {
      make = function()
        local api, reg = X.fresh()
        if need(api, "loadBundle")(reg, V.g1) ~= true then error("generation 1 does not load", 0) end
        return api, reg
      end,
      run = function(api, reg) return need(api, "loadRecord")(reg, k, V.g2.layers[k]) end,
      want = "LAYER_GENERATION_MISMATCH", reopens = false })
    local api, reg = X.fresh()
    if need(api, "loadBundle")(reg, V.g2) ~= true then error("generation 2 does not load", 0) end
    local frozen = regState(api, reg)
    local got = need(api, "loadRecord")(reg, k, V.g2.layers[k])
    if got == nil then problems[#problems + 1] = "a layer record that is a member of the live generation was refused" end
    if regState(api, reg) ~= frozen then problems[#problems + 1] = "loading the live generation's own layer record changed something" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T8 NAMED (PROPOSED, NEEDS A RULING): a strict load refuses a bundle whose members do not "
  .. "agree on the generation or on whether it is committed, as BUNDLE_INCOHERENT, even when every "
  .. "record is individually valid and bound to the same membership. A layer from generation 1 in a "
  .. "generation-2 bundle, a generation-1 sidecar over generation-2 layers, and a committed layer "
  .. "in an open generation are each refused whole", chk(function()
    local problems = {}
    local V = X.valueGens()
    local k = V.keys[5]
    local function fresh() return X.other() end
    local cases = {
      { "an older layer in a newer bundle", X.mutate(V.g2, k, function() return V.g1.layers[k] end) },
      { "an older sidecar over newer layers", X.mutate(V.g2, "membership", function() return V.g1.membership end) },
      { "a committed layer in an open generation", X.mutate(V.g2open, k, function() return V.g2.layers[k] end) },
      { "an open layer in a committed generation", X.mutate(V.g2, k, function() return V.g2open.layers[k] end) },
      { "an open sidecar over committed layers", X.mutate(V.g2, "membership", function() return V.g2open.membership end) },
    }
    for _, c in ipairs(cases) do
      X.refuse(problems, c[1], { make = fresh, run = function(api, reg) return need(api, "loadBundle")(reg, c[2]) end, want = "BUNDLE_INCOHERENT", reopens = false })
    end
    local api, reg = fresh()
    if need(api, "loadBundle")(reg, V.g2) ~= true then problems[#problems + 1] = "the coherent generation-2 control was refused" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T9 NAMED (PROPOSED, NEEDS A RULING): NOTHING THE STORE ACCEPTS CAN LOCK IT OUT OF ITS OWN "
  .. "SAVE. After any single-record load, accepted or refused, the registry's own serialised bundle "
  .. "still loads back whole into a fresh registry and re-serialises to the same bytes. A record "
  .. "joins only as a member of the live generation, with a rollback copy exactly when the live "
  .. "bundle has one, so a layer with the wrong generation, no rollback copy where one is due, a "
  .. "torn one, or one bound to another membership is refused by name", chk(function()
    local problems = {}
    local G = X.generations(nil, false)
    local k = G.keys[4]
    local function roundTrips(label, api, reg)
      local b = X.ser(api, reg)
      local api2, reg2 = X.other()
      local ok, why = need(api2, "loadBundle")(reg2, b)
      if ok ~= true then problems[#problems + 1] = label .. ": the registry's own bundle no longer loads (" .. tostring(why) .. ")"; return end
      if not bundleEquals(X.ser(api2, reg2), b) then problems[#problems + 1] = label .. ": the registry's own bundle does not re-serialise to the same bytes" end
    end
    local blobs = {
      { "its own record", function(r) return r end, "ACCEPT" },
      { "the same record with no rollback copy", X.dropPrev, "PREVIOUS_BUNDLE_INCOMPLETE" },
      { "the same record with a torn rollback copy", function(r) return X.rewritePrev(r, function(p) return p:sub(1, -8) end) end, "PREVIOUS_INVALID:" },
      { "the same record with a rollback copy bound elsewhere", function(r) return X.rewritePrev(r, function(p) return withField(p, "mg", tonumber(headerField(p, "mg")) + 4) end) end, "MEMBERSHIP_BINDING" },
      { "the same record with an uncommitted rollback copy", function(r) return X.rewritePrev(r, function(p) return withField(p, "cm", 0) end) end, "PREVIOUS_NOT_COMMITTED" },
      { "the same record with a rollback copy a generation too old", function(r) return X.rewritePrev(r, function(p) return withField(p, "gen", 7) end) end, "PREVIOUS_GENERATION_MISMATCH" },
    }
    local targets = {
      { "generation 2 committed", function() local api, reg = X.fresh(); need(api, "loadBundle")(reg, G.g2); return api, reg end, G.g2 },
      { "generation 2 open", function() local api, reg = X.fresh(); need(api, "loadBundle")(reg, G.g2open); return api, reg end, G.g2open },
    }
    for _, t in ipairs(targets) do
      for _, b in ipairs(blobs) do
        local api, reg = t[2]()
        local blob = b[2](t[3].layers[k])
        local got, why = need(api, "loadRecord")(reg, k, blob)
        local label = t[1] .. " given " .. b[1]
        if b[3] == "ACCEPT" then
          if got == nil then problems[#problems + 1] = label .. " was refused: " .. tostring(why) end
        else
          local hit = (b[3]:sub(-1) == ":") and type(why) == "string" and why:sub(1, #b[3]) == b[3] or why == b[3]
          if got ~= nil or not hit then problems[#problems + 1] = label .. " answered " .. tostring(got) .. " " .. tostring(why) .. ", not " .. b[3] end
        end
        roundTrips(label, api, reg)
      end
    end
    local V = X.valueGens()
    local api1, reg1 = X.fresh()
    if need(api1, "loadBundle")(reg1, V.g1) ~= true then error("generation 1 does not load", 0) end
    local got1 = need(api1, "loadRecord")(reg1, k, V.g1.layers[k])
    if got1 == nil then problems[#problems + 1] = "a generation-1 layer was refused by a generation-1 registry" end
    roundTrips("generation 1 given its own record", api1, reg1)
    local got2, why2 = need(api1, "loadRecord")(reg1, k, X.dropPrev(V.g2.layers[k]))
    if got2 ~= nil or why2 ~= "LAYER_GENERATION_MISMATCH" then problems[#problems + 1] = "a generation-2 layer was answered " .. tostring(got2) .. " " .. tostring(why2) .. " by a generation-1 registry" end
    roundTrips("generation 1 after a refusal", api1, reg1)
    return noProblems(problems)
  end))

-- The rollback copy is validated COMPLETELY, as a bundle, before anything is installed. Three
-- operations read it: a recovery of the interrupted generation (it is what is installed), a
-- recovery of a committed generation (it is what the next interruption would roll back to), and a
-- strict load. Every one refuses the WHOLE operation for a bad member in ANY of the
-- twenty-one slots and leaves the live registry, its permission revision and its migration state
-- exactly as they were.
function X.tornOps(G)
  return {
    { "a recovery of the interrupted generation", G.g2open, "rollback", function(api, reg, b) return need(api, "recoverBundle")(reg, b) end },
    { "a recovery of the committed generation", G.g2, "current", function(api, reg, b) return need(api, "recoverBundle")(reg, b) end },
    { "a strict load of the committed generation", G.g2, "load", function(api, reg, b) return need(api, "loadBundle")(reg, b) end },
  }
end

function X.slotNames(keys)
  local out = { "membership" }
  for _, k in ipairs(keys) do out[#out + 1] = k end
  return out
end

-- The slots a row samples: the sidecar, the first layer, one in the middle and the last. A late
-- slot is the one a loop that stops at the first problem would never reach.
function X.sampleSlots(keys)
  return { "membership", keys[1], keys[math.floor(#keys / 2)], keys[#keys] }
end

T.ok("2M-P2B-T4 NAMED (PROPOSED, NEEDS A RULING): the previous bundle is validated COMPLETE before "
  .. "anything is installed. In the sidecar, the first, a middle and the last layer, a rollback copy "
  .. "that is torn, truncated, bound to another membership version or generation, a generation "
  .. "that is not exactly one behind, uncommitted, written in the Phase 1 text flavour, sealed for "
  .. "another geometry, another layer's record, or a record that itself nests another is "
  .. "refused by name by a recovery of the interrupted generation, a recovery of the committed "
  .. "generation and a strict load, each WHOLE, with every store, the sidecar, the permission "
  .. "revision and the migration state exactly as they were. The unmutated bundle is the "
  .. "control each one must be seen to accept", chk(function()
    local problems = {}
    local G = X.generations(nil, false)
    local keys = G.keys
    local otherGeom = fingerprintOf(buildRecord({ terrain = 8192, layer = keys[1] }))
    local function geomOf(p)
      local parts = splitRecord(p)
      local prefix = parts.prefix:gsub("^(g%d+)|[^|]*|", "%1|" .. otherGeom .. "|", 1)
      return reseal({ prefix = prefix, body = parts.body, prev = parts.prev })
    end
    local function bump(name) return function(p) return withField(p, name, tonumber(headerField(p, name)) + 1) end end
    local function sidecarSlot(slot) return slot == "membership" end
    -- { label, fn(previous, slot) -> new previous, reason(slot) }
    local mutations = {
      { "a torn rollback copy", function(p) return p:sub(1, -2) .. (p:sub(-1) == "A" and "B" or "A") end, function() return "PREVIOUS_INVALID:CHECKSUM" end },
      { "a truncated rollback copy", function(p) return p:sub(1, -6) end, function() return "PREVIOUS_INVALID:LENGTH_MISMATCH" end },
      { "a rollback copy with trailing bytes", function(p) return p .. "xyz" end, function() return "PREVIOUS_INVALID:LENGTH_MISMATCH" end },
      { "a rollback copy bound to another membership generation", bump("mg"), function() return "MEMBERSHIP_BINDING" end },
      { "a rollback copy bound to another membership version", bump("mv"), function() return "MEMBERSHIP_BINDING" end },
      { "a rollback copy that is not one generation behind", function(p) return withField(p, "gen", 5) end, function() return "PREVIOUS_GENERATION_MISMATCH" end },
      { "an uncommitted rollback copy", function(p) return withField(p, "cm", 0) end, function() return "PREVIOUS_NOT_COMMITTED" end },
      { "a rollback copy genuinely written in the Phase 1 text flavour",
        function(p, slot)
          if sidecarSlot(slot) then return withoutField(withoutField(p, "enc"), "mg") end
          return buildRecord({ layer = slot, shape = "standalone", gen = 1, cm = 1, mv = tonumber(headerField(p, "mv")) })
        end,
        function() return "PREVIOUS_INVALID:RECORD_FLAVOUR" end },
      { "a rollback copy whose header says text over a packed body (a body is never sniffed)",
        function(p) return withoutField(withoutField(p, "enc"), "mg") end,
        function() return "PREVIOUS_INVALID:" end },
      { "a rollback copy sealed for another geometry", geomOf, function() return "PREVIOUS_INVALID:GEOMETRY_MISMATCH" end },
      { "a rollback copy that is another slot's record",
        function(p, slot)
          if sidecarSlot(slot) then return X.dropPrev(G.g1.layers[keys[2]]) end
          return X.dropPrev(G.g1.layers[slot == keys[2] and keys[3] or keys[2]])
        end,
        function(slot) return sidecarSlot(slot) and "PREVIOUS_INVALID:MEMBERSHIP_NOT_SIDECAR" or "PREVIOUS_INVALID:LAYER_MISMATCH" end },
      { "a rollback copy that nests a rollback copy of its own",
        function(p, slot) return (sidecarSlot(slot) and G.g2.membership) or G.g2.layers[slot] end,
        function() return "PREVIOUS_INVALID:NESTED_PREVIOUS" end },
    }
    for _, op in ipairs(X.tornOps(G)) do
      local api0, reg0 = X.other()
      local ok0, mode0 = op[4](api0, reg0, op[2])
      if ok0 ~= true then problems[#problems + 1] = op[1] .. ": the UNMUTATED bundle was refused (" .. tostring(mode0) .. "), so the matrix proves nothing" end
      for _, slot in ipairs(X.sampleSlots(keys)) do
        for _, m in ipairs(mutations) do
          local bundle = X.mutate(op[2], slot, function(rec) return X.rewritePrev(rec, function(p) return m[2](p, slot) end) end)
          local before = (slot == "membership") and op[2].membership or op[2].layers[slot]
          local after = (slot == "membership") and bundle.membership or bundle.layers[slot]
          if after == before then problems[#problems + 1] = op[1] .. ", " .. m[1] .. " in " .. slot .. ": the mutation did not change the record" end
          X.refuse(problems, op[1] .. ", " .. m[1] .. " in " .. slot, {
            make = X.other, run = function(api, reg) return op[4](api, reg, bundle) end, want = m[3](slot), reopens = false })
        end
      end
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T4B NAMED (PROPOSED, NEEDS A RULING): a MISSING rollback copy, a missing member and an "
  .. "extra slot are refused whole in every slot. A member with no rollback copy at generation 2 is "
  .. "NO_COMMITTED_GENERATION to a recovery of the interrupted generation (there is nothing to "
  .. "fall back to) and PREVIOUS_BUNDLE_INCOMPLETE to the others; a bundle short of a member is "
  .. "BUNDLE_INCOMPLETE and one with a slot that is no layer is NOT_A_CARRIER_SLOT", chk(function()
    local problems = {}
    local G = X.generations(nil, false)
    for _, op in ipairs(X.tornOps(G)) do
      for _, slot in ipairs(X.slotNames(G.keys)) do
        local bundle = X.mutate(op[2], slot, X.dropPrev)
        X.refuse(problems, op[1] .. ", no rollback copy in " .. slot, {
          make = X.other, run = function(api, reg) return op[4](api, reg, bundle) end,
          want = (op[3] == "rollback") and "NO_COMMITTED_GENERATION" or "PREVIOUS_BUNDLE_INCOMPLETE", reopens = false })
      end
      for _, k in ipairs(X.sampleSlots(G.keys)) do
        if k ~= "membership" then
          local short = copyBundle(op[2])
          short.layers[k] = nil
          X.refuse(problems, op[1] .. ", member " .. k .. " missing", {
            make = X.other, run = function(api, reg) return op[4](api, reg, short) end, want = "BUNDLE_INCOMPLETE", reopens = false })
        end
      end
      local extra = copyBundle(op[2])
      extra.layers["99:not_a_layer"] = op[2].layers[G.keys[1]]
      X.refuse(problems, op[1] .. ", a slot that is no layer", {
        make = X.other, run = function(api, reg) return op[4](api, reg, extra) end, want = "NOT_A_CARRIER_SLOT", reopens = false })
      local blank = copyBundle(op[2])
      blank.membership = nil
      X.refuse(problems, op[1] .. ", no sidecar", {
        make = X.other, run = function(api, reg) return op[4](api, reg, blank) end, want = { "NO_MEMBERSHIP", "BUNDLE_INCOMPLETE", "NO_BUNDLE" }, reopens = false })
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T4C NAMED (PROPOSED, NEEDS A RULING): g3 is discovered in EVERY record of the bundle, "
  .. "current AND nested rollback copy, in every one of the twenty-one slots and not only the "
  .. "first, BEFORE anything is installed or migration reopened. A g3 record anywhere is refused "
  .. "whole as RECORD_VERSION:g3 (current) or PREVIOUS_INVALID:RECORD_VERSION:g3 (nested), "
  .. "reopens migration with the player-visible hold, and still does when an EARLIER slot is "
  .. "already torn, so a bad early slot cannot hide a legacy record behind it. No store is "
  .. "left holding a g3 record", chk(function()
    local problems = {}
    local G = X.generations(nil, false)
    local slots = X.slotNames(G.keys)
    for _, op in ipairs(X.tornOps(G)) do
      for i, slot in ipairs(slots) do
        local nested = X.mutate(op[2], slot, function(rec) return nestedToVersion(rec, "g3") end)
        X.refuse(problems, op[1] .. ", a g3 rollback copy in " .. slot, {
          make = X.other, run = function(api, reg) return op[4](api, reg, nested) end, want = "PREVIOUS_INVALID:RECORD_VERSION:g3", reopens = true })
        local current = X.mutate(op[2], slot, function(rec) return toVersion(rec, "g3") end)
        X.refuse(problems, op[1] .. ", a g3 record in " .. slot, {
          make = X.other, run = function(api, reg) return op[4](api, reg, current) end, want = "RECORD_VERSION:g3", reopens = true })
      end
      local last = slots[#slots]
      local both = X.mutate(op[2], "membership", function(rec) return X.rewritePrev(rec, function(p) return p:sub(1, -6) end) end)
      both = X.mutate(both, last, function(rec) return nestedToVersion(rec, "g3") end)
      X.refuse(problems, op[1] .. ", a g3 rollback copy in the last slot behind a torn rollback copy in the first", {
        make = X.other, run = function(api, reg) return op[4](api, reg, both) end, want = "PREVIOUS_INVALID:", reopens = true })
      local torn = X.mutate(op[2], "membership", function(rec) return rec:sub(1, -6) end)
      torn = X.mutate(torn, last, function(rec) return toVersion(rec, "g3") end)
      X.refuse(problems, op[1] .. ", a g3 record in the last slot behind a torn sidecar", {
        make = X.other, run = function(api, reg) return op[4](api, reg, torn) end, want = { "RECORD_VERSION:g3", "LENGTH_MISMATCH" }, reopens = true })
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-T6 NAMED (PROPOSED, NEEDS A RULING): a save interrupted ANYWHERE among its twenty-one "
  .. "files leaves a MIX of generations, and a recovery of the whole bundle rolls it back to the "
  .. "previous committed generation, byte for byte (the twenty layer records and, once the hold is "
  .. "acknowledged, the sidecar), however the mix falls: the sidecar new and the layers old, the "
  .. "sidecar old and the layers new, half and half, a committed generation mixed with the open "
  .. "one, or with the old one. A strict load of the very same mixtures is refused whole by name. A "
  .. "member two generations behind has no rollback to join and is refused whole (the chain is one "
  .. "generation deep; whether a deeper chain is wanted is an OPEN QUESTION)", chk(function()
    local problems = {}
    local G = X.generations(nil, false)
    local keys = G.keys
    local function mix(sidecar, from)
      local b = { membership = sidecar, layers = {} }
      for i, k in ipairs(keys) do b.layers[k] = from(i, k).layers[k] end
      return b
    end
    local function half(a, b) return function(i) if i <= #keys / 2 then return a end return b end end
    local function all(a) return function() return a end end
    local g1, o, c = G.g1, G.g2open, G.g2
    local cases = {
      { "the sidecar new and the layers old", mix(o.membership, all(g1)) },
      { "the sidecar old and the layers new", mix(g1.membership, all(o)) },
      { "the sidecar new and half the layers new", mix(o.membership, half(o, g1)) },
      { "the sidecar old and half the layers new", mix(g1.membership, half(g1, o)) },
      { "the sidecar new and the layers committed", mix(o.membership, all(c)) },
      { "the sidecar committed and the layers open", mix(c.membership, all(o)) },
      { "the sidecar committed and half the layers committed, half open", mix(c.membership, half(c, o)) },
      { "the sidecar committed and half the layers committed, half old", mix(c.membership, half(c, g1)) },
      { "the sidecar old and half the layers committed", mix(g1.membership, half(g1, c)) },
      { "every layer new and one old", mix(o.membership, function(i, k) if i == #keys then return g1 end return o end) },
      { "every layer old and the LAST one new", mix(g1.membership, function(i) if i == #keys then return o end return g1 end) },
    }
    for _, case in ipairs(cases) do
      local api, reg = X.other()
      local ok, mode = need(api, "recoverBundle")(reg, case[2])
      if ok ~= true or mode ~= "ROLLED_BACK" then
        problems[#problems + 1] = case[1] .. ": a recovery answered " .. tostring(ok) .. " " .. tostring(mode) .. ", not true ROLLED_BACK"
      else
        local back = X.ser(api, reg)
        for _, k in ipairs(keys) do
          if back.layers[k] ~= g1.layers[k] then problems[#problems + 1] = case[1] .. ": " .. k .. " is not the committed generation-1 record"; break end
        end
        if need(api, "holdState")(reg).rollback ~= true then problems[#problems + 1] = case[1] .. ": the rollback is not a hold" end
        need(api, "acknowledgeHold")(reg, "rollback")
        if X.ser(api, reg).membership ~= g1.membership then problems[#problems + 1] = case[1] .. ": the sidecar is not the committed generation-1 record" end
      end
      X.refuse(problems, case[1] .. " by a strict load", {
        make = X.other, run = function(a, r) return need(a, "loadBundle")(r, case[2]) end,
        want = { "BUNDLE_INCOHERENT", "MEMBERSHIP_BINDING" }, reopens = false })
    end
    if not G.api.beginBundle(G.reg) then error("fixture: generation 3 could not begin", 0) end
    if G.api.set(G.reg.stores[keys[2]], 41, 7, valueIn(keys[2], 0.58), 2) ~= true then error("fixture: the generation-3 write was refused", 0) end
    local g3open = X.ser(G.api, G.reg)
    if G.api.commitBundle(G.reg) ~= true then error("fixture: generation 3 did not commit", 0) end
    local g3 = X.ser(G.api, G.reg)
    local chain = mix(g3open.membership, function(i, k) if i == 7 then return g1 end return g3open end)
    X.refuse(problems, "a generation-1 member inside a generation-3 save", {
      make = X.other, run = function(a, r) return need(a, "recoverBundle")(r, chain) end, want = "PREVIOUS_GENERATION_MISMATCH", reopens = false })
    local api2, reg2 = X.other()
    local ok2, mode2 = need(api2, "recoverBundle")(reg2, mix(g3open.membership, function(i) if i == 7 then return G.g2 end return g3open end))
    if ok2 ~= true or mode2 ~= "ROLLED_BACK" then problems[#problems + 1] = "a generation-2 member inside a generation-3 save was answered " .. tostring(ok2) .. " " .. tostring(mode2) .. ", not true ROLLED_BACK" end
    local api3, reg3 = X.other()
    local ok3, mode3 = need(api3, "recoverBundle")(reg3, g3)
    if ok3 ~= true or mode3 ~= "CURRENT" then problems[#problems + 1] = "the committed generation 3 was answered " .. tostring(ok3) .. " " .. tostring(mode3) .. ", not true CURRENT" end
    return noProblems(problems)
  end))
-- =========================================================================================
-- E. The self-describing record ENCODING, the Lua 5.1 compatible packer, and the exact tile cost
-- =========================================================================================
-- A record SAYS what it is. The header of a registry-bound record declares its own encoding
-- (`enc=packed`) next to its own binding (`mg=`), the nested previous generation declares and is
-- validated on its own header and cannot borrow its parent's, and NOTHING is ever decided by
-- looking at the body. The Phase 1 standalone record is a different, still supported, flavour: it
-- declares neither field and carries text cells. No text record is silently turned into a packed
-- one: a registry's current and previous records must BOTH be packed and bound, and a text record
-- offered to a registry is refused by name. If a later slice wants a conversion, it is one
-- explicit boundary with its own rows, not an accident of loading.
--
-- PROPOSED, NEEDS A RULING: the field spellings and the reason names below (RECORD_FLAVOUR,
-- REGISTRY_RECORD_SECTIONS, MEMBERSHIP_BINDING). The rows pin behaviour; a different spelling
-- changes it here in one place.
--
-- This bar is one chunk with the store module and the main chunk allows 200 locals, so these
-- rows add NO top-level local: helpers are fields of X, everything else is inside the row.
X.B64REF = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

-- parse() as a pure answer: a raise is a problem of its own, never a crash of the row.
function X.parsed(api, geom, blob, layer)
  local okc, s, why = pcall(need(api, "parse"), geom, blob, layer)
  if not okc then return nil, "RAISED:" .. tostring(s) end
  return s, why
end

T.ok("2M-P2B-E1 NAMED (PROPOSED, NEEDS A RULING): a record's header says what flavour it is and "
  .. "the grammar is closed. A registry-bound record declares `enc=packed` AND `mg=` and parses. "
  .. "The Phase 1 standalone record declares neither and parses as text. A packed record with no "
  .. "binding is refused as MEMBERSHIP_BINDING and a binding with no declared encoding is refused "
  .. "as RECORD_FLAVOUR, as is every other spelling of the encoding (text, empty, upper case, a "
  .. "trailing space, a longer word, a number). A registry record that carries an owner or a "
  .. "farmland section is refused as REGISTRY_RECORD_SECTIONS, because membership is the ONE "
  .. "shared sidecar. Each refusal reaches a registry as a whole-record refusal that changes "
  .. "nothing and does not reopen migration",
  chk(function()
    local problems = {}
    local api = realApi()
    local geom = need(api, "resolveGeometry")(2048)
    local layer = firstLayer()
    local function expect(label, blob, want)
      local s, why = X.parsed(api, geom, blob, layer)
      if want == true then
        if type(s) ~= "table" then problems[#problems + 1] = label .. " was refused: " .. tostring(why) end
      else
        if s ~= nil then problems[#problems + 1] = label .. " was ACCEPTED" end
        if why ~= want then problems[#problems + 1] = label .. " was refused with " .. tostring(why) .. ", not " .. want end
      end
    end
    expect("a registry packed record", buildRecord({ layer = layer }), true)
    expect("a Phase 1 standalone text record", buildRecord({ layer = layer, shape = "standalone", rm = 0 }), true)
    expect("a standalone record that requires membership", buildRecord({ layer = layer, shape = "standalone" }), true)
    expect("a packed record with no binding", buildRecord({ layer = layer, shape = "encNoMg" }), "MEMBERSHIP_BINDING")
    expect("a binding with no declared encoding", buildRecord({ layer = layer, shape = "mgNoEnc" }), "RECORD_FLAVOUR")
    for _, spelling in ipairs({ "text", "", "PACKED", "Packed", "packed ", " packed", "packed2", "base64", "1" }) do
      expect("enc=[" .. spelling .. "]", buildRecord({ layer = layer, enc = spelling }), "RECORD_FLAVOUR")
    end
    expect("a registry record with an owner section", buildRecord({ layer = layer, o = 1 }), "REGISTRY_RECORD_SECTIONS")
    expect("a registry record with a farmland section", buildRecord({ layer = layer, f = 1 }), "REGISTRY_RECORD_SECTIONS")
    local want = {
      { "a binding with no declared encoding", buildRecord({ layer = layer, shape = "mgNoEnc" }), "RECORD_FLAVOUR" },
      { "enc=text", buildRecord({ layer = layer, enc = "text" }), "RECORD_FLAVOUR" },
      { "enc=PACKED", buildRecord({ layer = layer, enc = "PACKED" }), "RECORD_FLAVOUR" },
      { "a packed record with no binding", buildRecord({ layer = layer, shape = "encNoMg" }), "MEMBERSHIP_BINDING" },
      { "a registry record with an owner section", buildRecord({ layer = layer, o = 1 }), "REGISTRY_RECORD_SECTIONS" },
    }
    for _, w in ipairs(want) do
      local sc = realScenario(layer, false)
      for _, p in ipairs(auditRefusal(sc, w[2], { reason = w[3], reopens = false, notG3 = true })) do
        problems[#problems + 1] = w[1] .. " through the registry: " .. p
      end
    end
    local sc = realScenario(layer, true)
    local rec = g4Fixture(layer, false)
    if headerField(rec, "enc") ~= "packed" or headerField(rec, "mg") == nil then problems[#problems + 1] = "the genuine registry record does not declare enc=packed with a binding" end
    local got, why = sc.load(rec)
    if not rawequal(got, sc.reg.stores[layer]) then problems[#problems + 1] = "the genuine registry packed record was not installed in its own slot: " .. tostring(why) end
    return noProblems(problems)
  end))

T.ok("2M-P2B-E2 NAMED (PROPOSED, NEEDS A RULING): the HEADER is the only authority for the "
  .. "encoding, and the body is never sniffed. A genuine packed body behind a header that declares "
  .. "no encoding (so it is read as text) is refused by the body, and a genuine text body behind a "
  .. "header that declares enc=packed is refused by the body, each as a refusal from the tile "
  .. "grammar and never as an acceptance by guessing the other one. The same text body behind a "
  .. "text header is accepted and the same packed body behind a packed header is accepted, so each "
  .. "refusal is the header's doing. Through a registry each refusal is whole, changes nothing and "
  .. "does not reopen migration",
  chk(function()
    local problems = {}
    local api, reg = X.fresh()
    local geom = reg.geom
    local layer = firstLayer()
    local store = reg.stores[layer]
    local value = valueIn(layer, 0.37)
    if need(api, "setMembership")(store, 3, 2, 7) ~= true then error("fixture: membership refused", 0) end
    if need(api, "set")(store, 3, 2, value, 7) ~= true then error("fixture: the value was refused", 0) end
    local packedRec = need(api, "serialise")(store)
    local pp = splitRecord(packedRec)
    if not pp or #pp.body ~= #"T0,0:" + 13 + 1 or pp.body:sub(1, 5) ~= "T0,0:" or pp.body:sub(-1) ~= ";" then
      error("fixture: the registry record is not a one-entry packed tile (" .. tostring(pp and pp.body) .. ")", 0)
    end
    local textBody = "T0,0:67=" .. string.format("%.17g", value) .. ",;"
    local packedUnderText = withoutField(withoutField(packedRec, "enc"), "mg")
    local textUnderPacked = buildRecord({ layer = layer, t = 1, body = textBody })
    local textUnderText = buildRecord({ layer = layer, shape = "standalone", rm = 0, t = 1, body = textBody })
    local s0 = X.parsed(api, geom, textUnderText, layer)
    if type(s0) ~= "table" or api.get(s0, 3, 2) ~= value then problems[#problems + 1] = "the text body behind a text header was not accepted as the value written" end
    local s1 = X.parsed(api, geom, packedRec, layer)
    if type(s1) ~= "table" or api.get(s1, 3, 2) ~= value then problems[#problems + 1] = "the packed body behind a packed header was not accepted as the value written" end
    local function refusedByBody(label, blob)
      local s, why = X.parsed(api, geom, blob, layer)
      if s ~= nil then problems[#problems + 1] = label .. " was ACCEPTED (the body was sniffed)" end
      if type(why) ~= "string" or why == "" or why == "RECORD_FLAVOUR" or why:sub(1, 6) == "RAISED" then
        problems[#problems + 1] = label .. " was refused with " .. tostring(why) .. ", not by the tile grammar"
      end
      local sc = realScenario(layer, false)
      local before = sc.snapshot()
      local got, lwhy = sc.load(blob)
      if got ~= nil or type(lwhy) ~= "string" or lwhy == "" then problems[#problems + 1] = label .. " was not refused by the registry: " .. tostring(got) .. " " .. tostring(lwhy) end
      if sc.snapshot() ~= before then problems[#problems + 1] = label .. " changed the registry" end
      local m = sc.state()
      if m.reopened ~= false or next(m.discovered) ~= nil then problems[#problems + 1] = label .. " reopened migration" end
    end
    refusedByBody("a packed body behind a text header", packedUnderText)
    refusedByBody("a text body behind a packed header", textUnderPacked)
    return noProblems(problems)
  end))

T.ok("2M-P2B-E3 NAMED: the Phase 1 STANDALONE text record is PRESERVED byte for byte. A fresh "
  .. "standalone store serialises to exactly the header the gate builds by hand, with `rm=0` and "
  .. "neither `enc` nor `mg`. A store with one cell and one value serialises to the pinned text "
  .. "grammar (`T0,0:67=<%.17g>,;` and then `O0,0:67=7,;`), its checksum is the gate's own FNV "
  .. "oracle over the same bytes, it parses back, and the parsed store serialises to the SAME "
  .. "bytes. A committed generation followed by a begun one keeps a text previous with no "
  .. "encoding or binding field, and recovering an interrupted generation hands back the committed "
  .. "text record unchanged. The registry never rewrites a standalone record, and refuses one by "
  .. "name",
  chk(function()
    local problems = {}
    local api = realApi()
    local geom = need(api, "resolveGeometry")(2048)
    local layer = firstLayer()
    local st = need(api, "newStore")(geom, layer)
    local empty = need(api, "serialise")(st)
    local hand = buildRecord({ layer = layer, shape = "standalone", rm = 0 })
    if empty ~= hand then problems[#problems + 1] = "a fresh standalone store is not the hand-built Phase 1 record" end
    if headerField(empty, "enc") ~= nil or headerField(empty, "mg") ~= nil or headerField(empty, "rm") ~= "0" then
      problems[#problems + 1] = "the standalone record declares an encoding or a binding, or does not carry rm=0"
    end
    local value = valueIn(layer, 0.37)
    if need(api, "setMembership")(st, 3, 2, 7) ~= true then error("fixture: the standalone membership write was refused", 0) end
    if need(api, "set")(st, 3, 2, value, 7) ~= true then error("fixture: the standalone value write was refused", 0) end
    local rec = api.serialise(st)
    local parts = splitRecord(rec)
    local wantBody = "T0,0:67=" .. string.format("%.17g", value) .. ",;O0,0:67=7,;"
    if not parts or parts.body ~= wantBody then problems[#problems + 1] = "the text body is " .. tostring(parts and parts.body) .. ", not " .. wantBody end
    if parts and parts.sum ~= oracleSum(parts.prefix .. parts.body .. parts.prev) then problems[#problems + 1] = "the checksum is not the pinned FNV over the record bytes" end
    if headerField(rec, "enc") ~= nil or headerField(rec, "mg") ~= nil then problems[#problems + 1] = "the populated standalone record declares an encoding or a binding" end
    local back = X.parsed(api, geom, rec, layer)
    if type(back) ~= "table" then
      problems[#problems + 1] = "the standalone record did not parse back"
    else
      if api.serialise(back) ~= rec then problems[#problems + 1] = "the parsed standalone store does not serialise to the same bytes" end
      if api.get(back, 3, 2) ~= value or api.membershipOf(back, 3, 2) ~= 7 then problems[#problems + 1] = "the parsed standalone store lost its value or its membership" end
    end
    local one = api.commitGeneration(api.newStore(geom, layer))
    local c1 = api.serialise(one)
    local two = need(api, "beginGeneration")(one)
    local open = api.serialise(two)
    local op = splitRecord(open)
    if not op or op.prev ~= c1 then problems[#problems + 1] = "the standalone previous is not the committed text record byte for byte" end
    if headerField(open, "enc") ~= nil or headerField(open, "mg") ~= nil or (op and (headerField(op.prev, "enc") ~= nil or headerField(op.prev, "mg") ~= nil)) then
      problems[#problems + 1] = "the standalone current or previous gained an encoding or a binding field"
    end
    local rolled, state = need(api, "recoverCommitted")(geom, open)
    if state ~= "ROLLED_BACK" or type(rolled) ~= "table" or api.serialise(rolled) ~= c1 then
      problems[#problems + 1] = "recovering the interrupted standalone generation answered " .. tostring(state) .. " and not the committed text record"
    end
    local sc = realScenario(layer, false)
    local before = sc.snapshot()
    local got, why = sc.load(empty)
    if got ~= nil or type(why) ~= "string" or why == "" then problems[#problems + 1] = "a Phase 1 standalone record was not refused by name by a registry: " .. tostring(got) .. " " .. tostring(why) end
    if sc.snapshot() ~= before then problems[#problems + 1] = "the standalone record offered to a registry changed it" end
    return noProblems(problems)
  end))

T.ok("2M-P2B-E4 NAMED (PROPOSED, NEEDS A RULING): a NESTED previous generation declares and is "
  .. "validated on its OWN header and cannot borrow its parent's. Inside a genuine committed "
  .. "generation-2 bundle, a previous with no declared encoding, a previous that declares text, "
  .. "one that declares a different spelling, a genuine standalone text previous, a previous with no binding, a "
  .. "previous for another geometry, a previous for another layer and a previous bound to a "
  .. "membership that never existed each refuse the WHOLE bundle by name (PREVIOUS_INVALID with "
  .. "that header's own reason, or MEMBERSHIP_BINDING) and the same layer record is refused when "
  .. "loaded alone. The unmodified bundle and record load, so each refusal is the one header "
  .. "field. A refusal changes nothing and does not reopen migration",
  chk(function()
    local problems = {}
    local V = X.valueGens()
    local api, keys = V.api, V.keys
    local slot = keys[2]
    local other = keys[3]
    local rec = V.g2.layers[slot]
    local function inner(fn) return X.rewritePrev(rec, fn) end
    local function reheader(prev, pattern, repl)
      local parts = splitRecord(prev)
      local prefix, n = parts.prefix:gsub(pattern, repl, 1)
      if n ~= 1 then error("fixture: the previous has no " .. pattern, 0) end
      return reseal({ prefix = prefix, body = parts.body, prev = parts.prev })
    end
    local cases = {
      { "no declared encoding", function(p) return withoutField(p, "enc") end, "PREVIOUS_INVALID:RECORD_FLAVOUR" },
      { "enc=text", function(p) return withField(p, "enc", "text") end, "PREVIOUS_INVALID:RECORD_FLAVOUR" },
      { "enc=PACKED", function(p) return withField(p, "enc", "PACKED") end, "PREVIOUS_INVALID:RECORD_FLAVOUR" },
      { "a standalone text previous", function(p)
          return buildRecord({ layer = slot, shape = "standalone", rm = 1, gen = tonumber(headerField(p, "gen")),
            cm = tonumber(headerField(p, "cm")), mv = tonumber(headerField(p, "mv")) })
        end, "PREVIOUS_INVALID:RECORD_FLAVOUR" },
      { "no binding", function(p) return withoutField(p, "mg") end, "PREVIOUS_INVALID:MEMBERSHIP_BINDING" },
      { "another geometry", function(p)
          return reheader(reheader(p, "terrain=2048", "terrain=4096"), "dim=1024", "dim=2048")
        end, "PREVIOUS_INVALID:GEOMETRY_MISMATCH" },
      { "another layer", function(p)
          return reheader(p, "|ly=%d+:[^|]*|", "|ly=" .. #other .. ":" .. other .. "|")
        end, "PREVIOUS_INVALID:LAYER_MISMATCH" },
      { "a membership that never existed", function(p) return withField(p, "mg", 987654) end, "MEMBERSHIP_BINDING" },
    }
    for _, c in ipairs(cases) do
      local bad = inner(c[2])
      if bad == rec then error("fixture: the case " .. c[1] .. " did not change the record", 0) end
      local bundle = X.mutate(V.g2, slot, function() return bad end)
      X.refuse(problems, c[1] .. " in a bundle", {
        make = X.other,
        run = function(a, r) return need(a, "loadBundle")(r, bundle) end,
        want = c[3],
      })
      X.refuse(problems, c[1] .. " alone", {
        make = function()
          local a, r = X.fresh()
          if need(a, "loadBundle")(r, V.g2) ~= true then error("fixture: the control bundle was refused", 0) end
          return a, r
        end,
        run = function(a, r) return need(a, "loadRecord")(r, slot, bad) end,
        want = c[3],
      })
    end
    local a, r = X.fresh()
    if need(a, "loadBundle")(r, V.g2) ~= true then problems[#problems + 1] = "the unmodified generation-2 bundle was refused" end
    if need(a, "loadRecord")(r, slot, rec) == nil then problems[#problems + 1] = "the unmodified layer record was refused alone" end
    if headerField(splitRecord(rec).prev, "enc") ~= "packed" or headerField(splitRecord(rec).prev, "mg") == nil then
      problems[#problems + 1] = "the genuine nested previous does not itself declare enc=packed and carry mg"
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-E5 NAMED (PROPOSED, NEEDS A RULING): there is NO implicit text-to-packed "
  .. "conversion. The registry's current and previous records must BOTH be packed and bound: every "
  .. "record a registry serialises declares enc=packed and mg=, and so does every nested previous "
  .. "(the sidecar's too). A text record offered to a registry, whether the Phase 1 record with "
  .. "rm=0 or a text record that requires membership, is refused by name and changes nothing, and a "
  .. "bundle with ONE layer swapped for a text record is refused whole. Recovery in a registry "
  .. "never produces a text record. A later conversion would be one explicit boundary of its own",
  chk(function()
    local problems = {}
    local V = X.valueGens()
    local api, reg = V.api, V.reg
    local keys = V.keys
    local function packed(label, rec)
      if headerField(rec, "enc") ~= "packed" or headerField(rec, "mg") == nil then problems[#problems + 1] = label .. " does not declare enc=packed with a binding" end
    end
    for _, m in ipairs(X.members(V.g2)) do
      packed(m[1], m[2])
      local parts = splitRecord(m[2])
      if parts.prev == "" then problems[#problems + 1] = m[1] .. " carries no previous" else packed(m[1] .. "'s previous", parts.prev) end
    end
    local layer = keys[1]
    local text = buildRecord({ layer = layer, shape = "standalone", rm = 1 })
    local phase1 = buildRecord({ layer = layer, shape = "standalone", rm = 0 })
    for _, c in ipairs({ { "a Phase 1 text record (rm=0)", phase1 }, { "a text record that requires membership", text } }) do
      X.refuse(problems, c[1], {
        make = function() return X.other() end,
        run = function(a, r) return need(a, "loadRecord")(r, layer, c[2]) end,
        want = { "MEMBERSHIP_NOT_REQUIRED", "MEMBERSHIP_BINDING", "RECORD_FLAVOUR" },
      })
      X.refuse(problems, c[1] .. " in a bundle", {
        make = function() return X.other() end,
        run = function(a, r)
          local bundle = X.mutate(V.g2, layer, function() return c[2] end)
          return need(a, "loadBundle")(r, bundle)
        end,
        want = { "MEMBERSHIP_NOT_REQUIRED", "MEMBERSHIP_BINDING", "RECORD_FLAVOUR" },
      })
    end
    for _, c in ipairs({ { "the interrupted bundle", V.g2open, "ROLLED_BACK" }, { "the committed bundle", V.g2, "CURRENT" } }) do
      local a, r = X.fresh()
      local ok, mode = need(a, "recoverBundle")(r, c[2])
      if ok ~= true or mode ~= c[3] then problems[#problems + 1] = "recovering " .. c[1] .. " answered " .. tostring(ok) .. " " .. tostring(mode) .. ", not " .. c[3] end
      for _, m in ipairs(X.members(X.ser(a, r))) do packed("after recovering " .. c[1] .. ", " .. m[1], m[2]) end
    end
    return noProblems(problems)
  end))

-- =========================================================================================
-- E7. The Lua 5.1 compatible PACKER, proved against an independent reference
-- =========================================================================================
-- A green store must not depend on string.pack or string.unpack, which exist in this test
-- engine and not in the game's Lua 5.1. The store ships its own packer made of string.char,
-- string.byte and arithmetic, and the rows below test THAT code through its public surface
-- (encodeDouble, decodeDouble, the sidecar's membership packing and the record bytes) against
-- a reference that lives in this file. The reference uses the engine's real pack library
-- (REAL_PACK_LIB, captured before the stubs) for the eight-byte binary64 and a bar-side
-- bit-by-bit builder for the membership stream, so the bar and the store cannot share a bug.
--
-- "LAYER WIDTH" is read as the width of one layer VALUE: every layer carries one IEEE binary64
-- per authored cell, uniformly, and a declared MEMBERSHIP width is the one parameter the map
-- supplies. PROPOSED, NEEDS A RULING if a per-layer value width was meant.

function X.hex(bytes)
  return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

function X.unhex(h)
  return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
end

-- RFC 4648 base64 with no padding, written from the alphabet and nothing else.
function X.refB64(bytes)
  local A, out = X.B64REF, {}
  local i = 1
  while i <= #bytes do
    local b1, b2, b3 = bytes:byte(i, i + 2)
    local v = b1 * 65536 + (b2 or 0) * 256 + (b3 or 0)
    local d = { math.floor(v / 262144), math.floor(v / 4096) % 64, math.floor(v / 64) % 64, v % 64 }
    local take = b3 and 4 or (b2 and 3 or 2)
    local text = ""
    for j = 1, take do text = text .. A:sub(d[j] + 1, d[j] + 1) end
    out[#out + 1] = text
    i = i + 3
  end
  return table.concat(out)
end

-- The membership tile stream: lk 0..1023 in order, each id w bits wide, most significant bit
-- first, six bits to a digit, trailing zero padding. ids maps lk to id (a number up to 2^53 - 1).
function X.refPackIds(ids, w)
  local bits = {}
  for lk, id in pairs(ids) do
    local rem = id + 0.0
    for i = 0, w - 1 do
      local weight = 2 ^ (w - 1 - i)
      if rem >= weight then
        bits[lk * w + i] = 1
        rem = rem - weight
      end
    end
    if rem ~= 0 then error("fixture: id " .. tostring(id) .. " does not fit " .. w .. " bits", 0) end
  end
  local A, out = X.B64REF, {}
  for d = 0, math.ceil(1024 * w / 6) - 1 do
    local v = 0
    for j = 0, 5 do v = v * 2 + (bits[d * 6 + j] or 0) end
    out[#out + 1] = A:sub(v + 1, v + 1)
  end
  return table.concat(out)
end

-- Replace the body of a record (and, for the sidecar, its tile count), resealing so the record
-- is refused for its BODY and not for a stale length or checksum.
function X.withBody(rec, body, o)
  local parts, why = splitRecord(rec)
  if not parts then error("fixture: " .. tostring(why), 0) end
  local prefix = (parts.prefix:gsub("|len=%d+|", "|len=" .. #body .. "|", 1))
  if o ~= nil then prefix = (prefix:gsub("|o=%d+|", "|o=" .. o .. "|", 1)) end
  return reseal({ prefix = prefix, body = body, prev = parts.prev })
end

-- One packed value entry: two key digits (lk = hi * 64 + lo) and the eleven digits of the eight bytes.
function X.refEntryBytes(lk, bytes)
  local A = X.B64REF
  local hi, lo = math.floor(lk / 64), lk % 64
  return A:sub(hi + 1, hi + 1) .. A:sub(lo + 1, lo + 1) .. X.refB64(bytes)
end

function X.refValueEntry(lk, value)
  return X.refEntryBytes(lk, REAL_PACK_LIB.pack("<d", value))
end

-- The bit pattern of a number as the engine's own pack sees it, so -0.0 and NaN-free values compare exactly.
function X.bitsOf(v) return X.hex(REAL_PACK_LIB.pack("<d", v)) end

-- Audit an encoder / decoder pair. Returns the list of problems, so the same audit runs on a
-- fake pair in group F.
function X.auditDouble(enc, dec, samples)
  local problems = {}
  local function bad(m) problems[#problems + 1] = m end
  local negZero = 0.0
  negZero = -negZero
  if 1 / negZero ~= -math.huge then error("fixture: negative zero was not made", 0) end
  local known = {
    { "1.0", 1.0, "000000000000f03f" },
    { "the integer 1", 1, "000000000000f03f" },
    { "-2.0", -2.0, "00000000000000c0" },
    { "0.5", 0.5, "000000000000e03f" },
    { "0.1", 0.1, "9a9999999999b93f" },
    { "0.0", 0.0, "0000000000000000" },
    { "the integer 0", 0, "0000000000000000" },
    { "-0.0", negZero, "0000000000000080" },
    { "the smallest subnormal", 2 ^ -1074, "0100000000000000" },
    { "twice the smallest subnormal", 2 ^ -1073, "0200000000000000" },
    { "the largest subnormal", (2 ^ 52 - 1) * 2 ^ -1074, "ffffffffffff0f00" },
    { "the smallest normal", 2 ^ -1022, "0000000000001000" },
    { "the largest finite", (2 ^ 53 - 1) * 2 ^ 971, "ffffffffffffef7f" },
    { "minus the largest finite", -((2 ^ 53 - 1) * 2 ^ 971), "ffffffffffffefff" },
    { "one third", 1 / 3, "555555555555d53f" },
    { "pi", 3.141592653589793, "182d4454fb210940" },
    { "-pi", -3.141592653589793, "182d4454fb2109c0" },
    { "1e-300", 1e-300, "59f3f8c21f6ea501" },
    { "123456789.123456789", 123456789.123456789, "756b7e54346f9d41" },
  }
  local function roundTrip(label, x, wantHex)
    local b, why = enc(x)
    if type(b) ~= "string" then bad(label .. ": the encoder refused it: " .. tostring(why)); return end
    if #b ~= 8 then bad(label .. ": encoded to " .. #b .. " bytes, not 8"); return end
    if wantHex ~= nil and X.hex(b) ~= wantHex then bad(label .. ": encoded " .. X.hex(b) .. ", not " .. wantHex) end
    local b2 = enc(x)
    if b2 ~= b then bad(label .. ": two encodings of one number differ") end
    local back, dwhy = dec(b)
    if type(back) ~= "number" then bad(label .. ": the decoder refused its own bytes: " .. tostring(dwhy)); return end
    if X.bitsOf(back) ~= X.bitsOf(x) then bad(label .. ": decoded to " .. X.bitsOf(back) .. ", not " .. X.bitsOf(x)) end
  end
  for _, k in ipairs(known) do
    roundTrip(k[1], k[2], k[3])
    local v, why = dec(X.unhex(k[3]))
    if type(v) ~= "number" then
      bad(k[1] .. ": decoding " .. k[3] .. " was refused: " .. tostring(why))
    elseif X.bitsOf(v) ~= X.bitsOf(k[2]) then
      bad(k[1] .. ": decoding " .. k[3] .. " gave " .. X.bitsOf(v))
    end
  end
  local nx = lcg(20261129)
  for i = 1, (samples or 600) do
    local e = -1074 + nx() % 2097
    local x = (1 + fracFrom(nx)) * 2 ^ e
    if nx() % 2 == 0 then x = -x end
    local want = X.bitsOf(x)
    local b = enc(x)
    if type(b) ~= "string" or X.hex(b) ~= want then
      bad("sample " .. i .. " (exponent " .. e .. "): encoded " .. tostring(type(b) == "string" and X.hex(b) or b) .. ", not " .. want)
      if #problems > 12 then break end
    else
      local back = dec(b)
      if type(back) ~= "number" or X.bitsOf(back) ~= want then
        bad("sample " .. i .. " (exponent " .. e .. "): did not decode back to its own bits")
        if #problems > 12 then break end
      end
    end
  end
  for _, edge in ipairs({ { "2^1023", 2 ^ 1023 }, { "-2^1023", -(2 ^ 1023) }, { "1 + 2^-52", 1 + 2 ^ -52 }, { "2 - 2^-52", 2 - 2 ^ -52 }, { "2^-1022 - 2^-1074", 2 ^ -1022 - 2 ^ -1074 } }) do
    roundTrip(edge[1], edge[2], X.bitsOf(edge[2]))
  end
  local nan = 0 / 0
  local function refused(label, got, why, want)
    if got ~= nil then bad(label .. ": was ACCEPTED") end
    if why ~= want then bad(label .. ": refused with " .. tostring(why) .. ", not " .. want) end
  end
  local g1, w1 = enc(nan)
  refused("NaN", g1, w1, "DOUBLE_NAN")
  local g2, w2 = enc(math.huge)
  refused("+infinity", g2, w2, "DOUBLE_INFINITE")
  local g3, w3 = enc(-math.huge)
  refused("-infinity", g3, w3, "DOUBLE_INFINITE")
  for _, bad_in in ipairs({ { "nil", nil }, { "the string 1", "1" }, { "a table", {} }, { "true", true } }) do
    local g, w = enc(bad_in[2])
    refused("encoding " .. bad_in[1], g, w, "DOUBLE_NOT_A_NUMBER")
  end
  for _, len in ipairs({ 0, 7, 9, 1048576 }) do
    local g, w = dec(string.rep("a", len))
    refused("decoding " .. len .. " bytes", g, w, "DOUBLE_LENGTH")
  end
  for _, bad_in in ipairs({ { "nil", nil }, { "a number", 5 }, { "a table", {} } }) do
    local g, w = dec(bad_in[2])
    refused("decoding " .. bad_in[1], g, w, "DOUBLE_NOT_A_STRING")
  end
  for _, pat in ipairs({ "000000000000f87f", "000000000000f07f", "000000000000f0ff", "010000000000f07f", "ffffffffffffffff" }) do
    local g, w = dec(X.unhex(pat))
    refused("decoding the non-finite pattern " .. pat, g, w, "DOUBLE_NOT_FINITE")
  end
  return problems
end

T.ok("2M-P2B-E7 NAMED (PROPOSED, NEEDS A RULING): the store's own eight-byte binary64 packer, made "
  .. "of string.char, string.byte and arithmetic, is BIT-EXACT against the engine's real pack. It "
  .. "reproduces nineteen known answers (zero, negative zero, the integers 0 and 1, the smallest "
  .. "and the largest subnormal, the smallest normal, the largest finite number and its negative, "
  .. "one third, pi), 600 numbers across the whole exponent range, and the mantissa and exponent "
  .. "edges, decodes the same bytes back to the same bits, and is deterministic. A NaN and the "
  .. "two infinities are REFUSED by name on the way in and on the way out (DOUBLE_NAN, "
  .. "DOUBLE_INFINITE, DOUBLE_NOT_FINITE) and so are a non-number, a non-string and a byte string "
  .. "of any other length, up to one mebibyte. The packer made no call to the Lua 5.3 pack "
  .. "functions", chk(function()
    local api = realApi()
    local attempts = #PACK_ATTEMPTS
    local problems = X.auditDouble(need(api, "encodeDouble"), need(api, "decodeDouble"))
    if #PACK_ATTEMPTS ~= attempts then problems[#problems + 1] = "the packer called string.pack, string.unpack or string.packsize" end
    return noProblems(problems)
  end))

-- Ids a width must carry: the smallest, a power of two and its neighbours, the largest and a
-- middle value, deduplicated. 2^w is NOT one of them and is refused.
function X.widthIds(w)
  local maxId = 2 ^ w - 1
  local list, seen = {}, {}
  local function add(v)
    if v >= 1 and v <= maxId and not seen[v] then
      seen[v] = true
      list[#list + 1] = v
    end
  end
  add(1)
  add(2)
  add(2 ^ (w - 1))
  add(2 ^ (w - 1) + 1)
  add(maxId - 1)
  add(maxId)
  add(math.floor(maxId / 3))
  return list, maxId
end

function X.auditWidth(w, problems)
  local keys = carrierKeys()
  local function bad(m) problems[#problems + 1] = "width " .. w .. ": " .. m end
  local ids, maxId = X.widthIds(w)
  local opts = { membershipChannels = w }

  local api, reg = X.fresh(opts)
  local store = reg.stores[keys[1]]
  local byLk, cells = {}, {}
  for i, id in ipairs(ids) do
    local ok, why = api.setMembership(store, i, 2, id)
    if ok ~= true then bad("id " .. tostring(id) .. " was refused: " .. tostring(why)) end
    byLk[2 * 32 + i] = id
    cells[#cells + 1] = { i, 2, id }
  end
  for _, c in ipairs(cells) do
    local got = api.membershipOf(store, c[1], c[2])
    if type(got) ~= "number" or got ~= c[3] then bad("cell " .. c[1] .. "," .. c[2] .. " reads " .. tostring(got) .. ", not " .. tostring(c[3])) end
  end
  local lastGot = api.membershipOf(reg.stores[keys[#keys]], cells[#cells][1], cells[#cells][2])
  if lastGot ~= cells[#cells][3] then bad("the last layer's store does not read the shared id") end
  local sideA = api.serialiseMembership(reg)
  local partsA = splitRecord(sideA)
  local bodyA = "O0,0:" .. X.refPackIds(byLk, w) .. ";"
  if partsA == nil or partsA.body ~= bodyA then bad("the sidecar body is not the reference stream") end
  if headerField(sideA, "ch") ~= tostring(w) or headerField(sideA, "o") ~= "1" then bad("the sidecar header does not say ch=" .. w .. " and one tile") end
  if partsA ~= nil and #partsA.body ~= api.tileBytes("membership", 0, 0, nil, w) then bad("the body length is not tileBytes") end
  local refused, rwhy = api.setMembership(store, 9, 9, 2 ^ w)
  if refused ~= false or rwhy ~= "FIELD_ID_RANGE" then bad("the id 2^w answered " .. tostring(refused) .. " " .. tostring(rwhy) .. ", not false FIELD_ID_RANGE") end
  if api.serialiseMembership(reg) ~= sideA then bad("a refused out-of-range id changed the sidecar") end

  local bundle = X.ser(api, reg)
  local api2, reg2 = X.fresh(opts)
  if api2.loadBundle(reg2, bundle) ~= true then
    bad("the saved bundle did not load back into a registry of the same width")
  else
    for _, c in ipairs(cells) do
      local got = api2.membershipOf(reg2.stores[keys[2]], c[1], c[2])
      if got ~= c[3] then bad("after a reload cell " .. c[1] .. "," .. c[2] .. " reads " .. tostring(got) .. ", not " .. tostring(c[3])) end
    end
    if api2.serialiseMembership(reg2) ~= bundle.membership then bad("a reload does not re-serialise to the same bytes") end
  end

  local api3, reg3 = X.fresh(opts)
  local emptyBundle = X.ser(api3, reg3)
  local hand = { membership = X.withBody(emptyBundle.membership, bodyA, 1), layers = emptyBundle.layers }
  local api4, reg4 = X.fresh(opts)
  if api4.loadBundle(reg4, hand) ~= true then
    bad("a hand-built sidecar from the reference stream was refused")
  else
    for _, c in ipairs(cells) do
      local got = api4.membershipOf(reg4.stores[keys[1]], c[1], c[2])
      if got ~= c[3] then bad("the hand-built sidecar reads cell " .. c[1] .. "," .. c[2] .. " as " .. tostring(got) .. ", not " .. tostring(c[3])) end
    end
  end

  local apiB, regB = X.fresh(opts)
  local storeB = regB.stores[keys[1]]
  if apiB.setMembership(storeB, 992, 992, 1) ~= true or apiB.setMembership(storeB, 1023, 1023, maxId) ~= true then
    bad("the far-corner ids were refused")
  end
  local sideB = apiB.serialiseMembership(regB)
  local partsB = splitRecord(sideB)
  local bodyB = "O31,31:" .. X.refPackIds({ [0] = 1, [1023] = maxId }, w) .. ";"
  if partsB == nil or partsB.body ~= bodyB then bad("the far-corner sidecar body is not the reference stream") end
  if partsB ~= nil and #partsB.body ~= apiB.tileBytes("membership", 31, 31, nil, w) then bad("the far-corner body length is not tileBytes") end
  local bundleB = X.ser(apiB, regB)
  local apiB2, regB2 = X.fresh(opts)
  if apiB2.loadBundle(regB2, bundleB) ~= true then
    bad("the far-corner bundle did not load")
  elseif apiB2.membershipOf(regB2.stores[keys[1]], 1023, 1023) ~= maxId or apiB2.membershipOf(regB2.stores[keys[1]], 992, 992) ~= 1 then
    bad("the far-corner ids did not survive a reload")
  end

  if w == 1 or w == 7 or w == 8 or w == 9 or w == 24 or w == 25 or w == 52 or w == 53 then
    local otherW = (w == 8) and 9 or 8
    X.refuse(problems, "width " .. w .. " record into a width " .. otherW .. " registry", {
      make = function() return X.fresh({ membershipChannels = otherW }) end,
      run = function(a, r) return a.loadBundle(r, bundle) end,
      want = "MEMBERSHIP_WIDTH", reopens = false })
  end
end

T.ok("2M-P2B-E7B NAMED (PROPOSED, NEEDS A RULING): the membership packer is LOSSLESS at EVERY "
  .. "map-declared width from 1 bit to 53, with no arbitrary ceiling below the 53 bits a Lua "
  .. "number holds exactly. At each width the smallest id, a power of two and its neighbours, the "
  .. "largest id and a middle id are written at known cells; the sidecar body is byte for byte the "
  .. "bar's own bit-by-bit stream (most significant bit first, six bits a digit, zero padding), a "
  .. "tile at the far corner (cell 1023,1023, the last digit of the stream) is the same, the body "
  .. "length is the store's exact tileBytes, 2^w is refused as FIELD_ID_RANGE, the record round "
  .. "trips through a bundle load, a HAND-BUILT sidecar loads and reads back every id (so the "
  .. "parse direction is tested on its own), and a registry of a different width refuses the "
  .. "record whole as MEMBERSHIP_WIDTH", chk(function()
    local problems = {}
    local api0 = realApi()
    if api0.MEMBERSHIP_MAX_CHANNELS ~= 53 then
      problems[#problems + 1] = "MEMBERSHIP_MAX_CHANNELS is " .. tostring(api0.MEMBERSHIP_MAX_CHANNELS) .. ", not the 53 bits a Lua number holds exactly"
    end
    for w = 1, 53 do
      X.auditWidth(w, problems)
    end
    return noProblems(problems)
  end))

T.ok("2M-P2B-E7C NAMED (PROPOSED, NEEDS A RULING): MALFORMED and TRUNCATED packed input is refused "
  .. "BY NAME and whole. A sidecar tile that is short, long, unterminated, empty, made of a "
  .. "non-alphabet byte, carrying a non-zero padding bit, carrying no id at all, mislabelled, "
  .. "off the grid, miscounted, or declaring a width the registry does not have is refused as "
  .. "the registry's whole refusal, changing nothing and not reopening migration. A packed value "
  .. "tile that is truncated, over-long, unterminated, non-alphabet, non-canonical in its last "
  .. "digit, a NaN or an infinity, out of range in its key, out of order or duplicated, or off "
  .. "the grid is refused by its own tile reason, and a body is never read as the other flavour",
  chk(function()
    local problems = {}
    local api0, reg0 = X.fresh()
    local keys = carrierKeys()
    if api0.setMembership(reg0.stores[keys[1]], 3, 2, 7) ~= true then error("fixture: the membership write was refused", 0) end
    local good = X.ser(api0, reg0)
    local parts = splitRecord(good.membership)
    local digits = parts.body:match("^O0,0:([A-Za-z0-9+/]+);$")
    if digits == nil or #digits ~= 1366 then error("fixture: the sidecar body is not one 1366 digit tile", 0) end
    if X.withBody(good.membership, parts.body, 1) ~= good.membership then error("fixture: withBody is not the identity on a genuine record", 0) end
    local okc, apiC, regC = pcall(function() local a, r = X.other(); return a, r end)
    if not okc then error("fixture: " .. tostring(apiC), 0) end
    if apiC.loadBundle(regC, good) ~= true then error("fixture: the genuine sidecar did not load", 0) end
    local last = X.B64REF:find(digits:sub(-1), 1, true) - 1
    local padded = X.B64REF:sub(math.floor(last / 16) * 16 + 16, math.floor(last / 16) * 16 + 16)
    local function side(label, body, o, want)
      local bundle = X.mutate(good, "membership", function(rec) return X.withBody(rec, body, o) end)
      X.refuse(problems, "sidecar " .. label, {
        make = X.other, run = function(api, reg) return api.loadBundle(reg, bundle) end,
        want = want, reopens = false })
    end
    local tile = "O0,0:" .. digits .. ";"
    side("one digit short", "O0,0:" .. digits:sub(1, -2) .. ";", 1, "MALFORMED_MEMBERSHIP_TILE")
    side("one digit long", "O0,0:" .. digits .. "A;", 1, "MALFORMED_MEMBERSHIP_TILE")
    side("half the digits", "O0,0:" .. digits:sub(1, 683) .. ";", 1, "MALFORMED_MEMBERSHIP_TILE")
    side("unterminated", "O0,0:" .. digits, 1, "MALFORMED_MEMBERSHIP_TILE")
    side("a label and nothing else", "O0,0:", 1, "MALFORMED_MEMBERSHIP_TILE")
    side("an empty body that declares a tile", "", 1, "MALFORMED_MEMBERSHIP_TILE")
    for _, c in ipairs({ "-", "=", " ", "_", ".", "!", "~", "\0", "\255" }) do
      side("a non-alphabet byte (" .. string.format("%d", c:byte()) .. ") in the first digit", "O0,0:" .. c .. digits:sub(2) .. ";", 1, "MALFORMED_MEMBERSHIP_TILE")
      side("a non-alphabet byte (" .. string.format("%d", c:byte()) .. ") in the last digit", "O0,0:" .. digits:sub(1, -2) .. c .. ";", 1, "MALFORMED_MEMBERSHIP_TILE")
    end
    side("a non-zero padding bit", "O0,0:" .. digits:sub(1, -2) .. padded .. ";", 1, "MALFORMED_MEMBERSHIP_TILE")
    side("a tile with no id in it", "O0,0:" .. string.rep("A", 1366) .. ";", 1, "EMPTY_TILE")
    side("a tile label with a leading zero", "O00,0:" .. digits .. ";", 1, "NONCANONICAL_TILE_NUMBER")
    side("a tile off the grid to the east", "O32,0:" .. digits .. ";", 1, "CELL_OFF_GRID")
    side("a tile off the grid to the south", "O0,32:" .. digits .. ";", 1, "CELL_OFF_GRID")
    side("a count that promises a second tile", tile, 2, "MALFORMED_MEMBERSHIP_TILE")
    side("a count of nine hundred million", tile, 999999999, "MALFORMED_MEMBERSHIP_TILE")
    side("a count of none with a body", tile, 0, "TRAILING_BODY_BYTES")
    side("trailing bytes after the last tile", tile .. "x", 1, "TRAILING_BODY_BYTES")
    for _, ch in ipairs({ "0", "54", "1000", "2147483648", "4294967296", "7", "9" }) do
      local bundle = X.mutate(good, "membership", function(rec) return withField(rec, "ch", ch) end)
      X.refuse(problems, "sidecar header ch=" .. ch .. " on a width 8 registry", {
        make = X.other, run = function(api, reg) return api.loadBundle(reg, bundle) end,
        want = "MEMBERSHIP_WIDTH", reopens = false })
    end

    local api = realApi()
    local geom = need(api, "resolveGeometry")(2048)
    local layer = firstLayer()
    local e3 = X.refValueEntry(3, 0.5)
    local e5 = X.refValueEntry(5, 0.25)
    local tail = X.B64REF:find(e3:sub(-1), 1, true) - 1
    if tail % 4 ~= 0 then error("fixture: the canonical last digit carries padding bits", 0) end
    local nonCanonical = e3:sub(1, -2) .. X.B64REF:sub(tail + 2, tail + 2)
    local function value(label, body, t, want, shape)
      local blob = buildRecord({ layer = layer, t = t or 1, body = body, shape = shape, rm = (shape == "standalone") and 0 or nil })
      local s, why = X.parsed(api, geom, blob, layer)
      if want == true then
        if type(s) ~= "table" then problems[#problems + 1] = "value tile " .. label .. " was refused: " .. tostring(why) end
        return
      end
      if s ~= nil then problems[#problems + 1] = "value tile " .. label .. " was ACCEPTED" end
      if why ~= want then problems[#problems + 1] = "value tile " .. label .. " was refused with " .. tostring(why) .. ", not " .. want end
    end
    value("the control entry", "T0,0:" .. e3 .. ";", 1, true)
    value("the control with two entries", "T0,0:" .. e3 .. e5 .. ";", 1, true)
    value("an entry one digit short", "T0,0:" .. e3:sub(1, -2) .. ";", 1, "MALFORMED_VALUE")
    value("an entry one digit long", "T0,0:" .. e3 .. "A;", 1, "MALFORMED_CELL")
    value("an unterminated tile", "T0,0:" .. e3, 1, "UNTERMINATED_TILE")
    value("a tile label and nothing else", "T0,0:", 1, "UNTERMINATED_TILE")
    value("a non-alphabet byte in the key", "T0,0:" .. "!" .. e3:sub(2) .. ";", 1, "MALFORMED_CELL")
    value("a non-alphabet byte in the value", "T0,0:" .. e3:sub(1, 5) .. "!" .. e3:sub(7) .. ";", 1, "MALFORMED_VALUE")
    value("a non-canonical last digit", "T0,0:" .. nonCanonical .. ";", 1, "MALFORMED_VALUE")
    value("a NaN", "T0,0:" .. X.refEntryBytes(3, X.unhex("000000000000f87f")) .. ";", 1, "MALFORMED_VALUE")
    value("an infinity", "T0,0:" .. X.refEntryBytes(3, X.unhex("000000000000f07f")) .. ";", 1, "MALFORMED_VALUE")
    value("a negative infinity", "T0,0:" .. X.refEntryBytes(3, X.unhex("000000000000f0ff")) .. ";", 1, "MALFORMED_VALUE")
    value("a key of 1024", "T0,0:" .. X.refEntryBytes(1024, X.unhex("000000000000f03f")) .. ";", 1, "CELL_KEY_RANGE")
    value("keys out of order", "T0,0:" .. e5 .. e3 .. ";", 1, "NONCANONICAL_CELL_ORDER")
    value("a duplicated key", "T0,0:" .. e3 .. e3 .. ";", 1, "NONCANONICAL_CELL_ORDER")
    value("a tile off the grid", "T32,0:" .. e3 .. ";", 1, "CELL_OFF_GRID")
    value("a tile label with a leading zero", "T00,0:" .. e3 .. ";", 1, "NONCANONICAL_TILE_NUMBER")
    value("a missing tile label", e3 .. ";", 1, "MALFORMED_TILE")
    value("tiles out of order", "T1,0:" .. e3 .. ";T0,0:" .. e3 .. ";", 2, "NONCANONICAL_TILE_ORDER")
    value("a TEXT body under a packed header", "T0,0:3=0.5,;", 1, "MALFORMED_CELL")
    value("a PACKED body under a standalone text header", "T0,0:" .. e3 .. ";", 1, "MALFORMED_CELL", "standalone")
    value("the text control under its own header", "T0,0:3=0.5,;", 1, true, "standalone")

    local function viaBundle(label, body, want)
      local api2, reg2 = X.fresh()
      local fresh = X.ser(api2, reg2)
      local damaged = X.mutate(fresh, keys[1], function() return buildRecord({ layer = keys[1], t = 1, body = body, mv = 1, mg = 0, gen = 1, cm = 0 }) end)
      X.refuse(problems, "layer record with " .. label, {
        make = X.fresh, run = function(a, r) return a.loadBundle(r, damaged) end,
        want = want, reopens = false })
    end
    viaBundle("a truncated entry", "T0,0:" .. e3:sub(1, -2) .. ";", { "MALFORMED_VALUE", keys[1] .. ":MALFORMED_VALUE", "LAYER_INVALID:MALFORMED_VALUE" })
    viaBundle("a NaN", "T0,0:" .. X.refEntryBytes(3, X.unhex("000000000000f87f")) .. ";", { "MALFORMED_VALUE", keys[1] .. ":MALFORMED_VALUE", "LAYER_INVALID:MALFORMED_VALUE" })
    return noProblems(problems)
  end))

T.ok("2M-P2B-E7D NAMED (PROPOSED, NEEDS A RULING): every one of the twenty layers writes its values as "
  .. "one eight-byte binary64 per cell, byte for byte the reference (the layer's own minimum and "
  .. "maximum, the middle, a third and a value just under the top), the record's checksum is the "
  .. "oracle's, and every value reads back bit for bit after a bundle load. The numeric "
  .. "extremes (zero, negative zero, the smallest subnormal, the smallest normal, plus and minus "
  .. "the largest finite, one third, pi, 1e-300) survive the store, not only the packer. A value "
  .. "at the FAR-EDGE cell of the standard, 8x and 16x map, with an id of the full width (8 and 53 "
  .. "bits), serialises to the exact tile the reference builds and loads back. The bytes do not "
  .. "depend on the ORDER of the writes, a repeated save is identical and a load then a save is "
  .. "the identity", chk(function()
    local problems = {}
    local keys = carrierKeys()
    local api, reg = X.fresh()
    local first = reg.stores[keys[1]]
    for gx = 3, 7 do
      if api.setMembership(first, gx, 2, 1) ~= true then error("fixture: membership refused", 0) end
    end
    local expected = {}
    for _, k in ipairs(keys) do
      local def
      for _, d in ipairs(defs) do if d.key == k then def = d end end
      local vals = { def.minVal, def.maxVal, valueIn(k, 0.5), valueIn(k, 1 / 3), valueIn(k, 0.999999) }
      local entries = {}
      for i, v in ipairs(vals) do
        if api.set(reg.stores[k], 2 + i, 2, v, 1) ~= true then error("fixture: the value write to " .. k .. " was refused", 0) end
        entries[#entries + 1] = X.refValueEntry(2 * 32 + 2 + i, v)
      end
      expected[k] = { vals = vals, body = "T0,0:" .. table.concat(entries) .. ";" }
    end
    local bundle = X.ser(api, reg)
    local api2, reg2 = X.fresh()
    if api2.loadBundle(reg2, bundle) ~= true then error("the layer bundle did not load", 0) end
    for _, k in ipairs(keys) do
      local rec = bundle.layers[k]
      local p = splitRecord(rec)
      if p == nil or p.body ~= expected[k].body then problems[#problems + 1] = k .. ": the record body is not the reference bytes" end
      if p ~= nil and p.sum ~= oracleSum(p.prefix .. p.body .. p.prev) then problems[#problems + 1] = k .. ": the checksum is not the oracle's" end
      if headerField(rec, "t") ~= "1" then problems[#problems + 1] = k .. ": the record does not say one tile" end
      for i, v in ipairs(expected[k].vals) do
        local got = api2.get(reg2.stores[k], 2 + i, 2)
        if type(got) ~= "number" or X.bitsOf(got) ~= X.bitsOf(v) then
          problems[#problems + 1] = k .. ": value " .. i .. " reads back as " .. tostring(got) .. ", not " .. tostring(v)
        end
      end
    end
    local again = X.ser(api2, reg2)
    if again.membership ~= bundle.membership then problems[#problems + 1] = "a load then a save changed the sidecar" end
    for _, k in ipairs(keys) do
      if again.layers[k] ~= bundle.layers[k] then problems[#problems + 1] = k .. ": a load then a save changed the record" end
    end

    -- the numeric extremes through the store
    local negZero = 0.0
    negZero = -negZero
    local extremes = {
      { "0.0", 0.0 }, { "-0.0", negZero }, { "2^-1074", 2 ^ -1074 }, { "2^-1022", 2 ^ -1022 },
      { "the largest finite", (2 ^ 53 - 1) * 2 ^ 971 }, { "minus the largest finite", -((2 ^ 53 - 1) * 2 ^ 971) },
      { "one third", 1 / 3 }, { "pi", math.pi }, { "-pi", -math.pi }, { "1e-300", 1e-300 },
      { "123456789.123456789", 123456789.123456789 },
    }
    local apiX, regX = X.fresh()
    local storeX = regX.stores[keys[1]]
    local entries = {}
    for i, e in ipairs(extremes) do
      if apiX.setMembership(storeX, i - 1, 0, 1) ~= true then error("fixture: membership refused", 0) end
    end
    for i, e in ipairs(extremes) do
      if apiX.set(storeX, i - 1, 0, e[2], 1) ~= true then error("fixture: the extreme " .. e[1] .. " was refused", 0) end
      entries[#entries + 1] = X.refValueEntry(i - 1, e[2])
    end
    local bundleX = X.ser(apiX, regX)
    local px = splitRecord(bundleX.layers[keys[1]])
    if px == nil or px.body ~= "T0,0:" .. table.concat(entries) .. ";" then problems[#problems + 1] = "the extremes' record body is not the reference bytes" end
    local apiY, regY = X.fresh()
    if apiY.loadBundle(regY, bundleX) ~= true then
      problems[#problems + 1] = "the extremes' bundle did not load"
    else
      for i, e in ipairs(extremes) do
        local got = apiY.get(regY.stores[keys[1]], i - 1, 0)
        if type(got) ~= "number" or X.bitsOf(got) ~= X.bitsOf(e[2]) then
          problems[#problems + 1] = "the extreme " .. e[1] .. " reads back as " .. tostring(got)
        end
      end
    end

    -- far-edge tiles, three map sizes, two widths
    for _, sz in ipairs(SIZES) do
      for _, w in ipairs({ 8, 53 }) do
        local label = sz.name .. " map, width " .. w
        local opts = { membershipChannels = w }
        local apiE, _, regE = newReg(sz.terrain, nil, opts)
        local edge = sz.dim - 1
        local t = sz.tileDim - 1
        local maxId = 2 ^ w - 1
        local storeE = regE.stores[keys[1]]
        if apiE.setMembership(storeE, edge, edge, maxId) ~= true then error("fixture: " .. label .. " membership refused", 0) end
        if apiE.set(storeE, edge, edge, math.pi, maxId) ~= true then error("fixture: " .. label .. " value refused", 0) end
        local bundleE = apiE.serialiseBundle(regE)
        local pv = splitRecord(bundleE.layers[keys[1]])
        local wantV = "T" .. t .. "," .. t .. ":" .. X.refValueEntry(1023, math.pi) .. ";"
        if pv == nil or pv.body ~= wantV then problems[#problems + 1] = label .. ": the far-edge value tile is not the reference" end
        if pv ~= nil and #pv.body ~= apiE.tileBytes("value", t, t, 1) then problems[#problems + 1] = label .. ": the far-edge value tile is not tileBytes long" end
        local pm = splitRecord(bundleE.membership)
        local wantM = "O" .. t .. "," .. t .. ":" .. X.refPackIds({ [1023] = maxId }, w) .. ";"
        if pm == nil or pm.body ~= wantM then problems[#problems + 1] = label .. ": the far-edge sidecar tile is not the reference" end
        local apiF, _, regF = newReg(sz.terrain, nil, opts)
        if apiF.loadBundle(regF, bundleE) ~= true then
          problems[#problems + 1] = label .. ": the far-edge bundle did not load"
        else
          if apiF.membershipOf(regF.stores[keys[1]], edge, edge) ~= maxId then problems[#problems + 1] = label .. ": the far-edge id did not survive" end
          local got = apiF.get(regF.stores[keys[1]], edge, edge)
          if type(got) ~= "number" or X.bitsOf(got) ~= X.bitsOf(math.pi) then problems[#problems + 1] = label .. ": the far-edge value did not survive" end
        end
      end
    end

    -- determinism: the order of the writes is not in the bytes
    local cellsList = { { 3, 2 }, { 40, 7 }, { 5, 70 }, { 700, 900 }, { 1023, 1023 }, { 0, 0 }, { 33, 33 } }
    local function build(order)
      local a, r = X.fresh()
      local s = r.stores[keys[1]]
      for _, i in ipairs(order) do
        if a.setMembership(s, cellsList[i][1], cellsList[i][2], 1 + (i % 5)) ~= true then error("fixture: membership refused", 0) end
      end
      for _, i in ipairs(order) do
        if a.set(r.stores[keys[(i % #keys) + 1]], cellsList[i][1], cellsList[i][2], valueIn(keys[(i % #keys) + 1], i / 9), 1 + (i % 5)) ~= true then error("fixture: value refused", 0) end
      end
      return X.ser(a, r)
    end
    local up = build({ 1, 2, 3, 4, 5, 6, 7 })
    local down = build({ 7, 6, 5, 4, 3, 2, 1 })
    local shuffled = build({ 4, 1, 7, 3, 6, 2, 5 })
    local function same(a, b)
      if a.membership ~= b.membership then return false end
      for _, k in ipairs(keys) do if a.layers[k] ~= b.layers[k] then return false end end
      return true
    end
    if not same(up, down) or not same(up, shuffled) then problems[#problems + 1] = "the bytes depend on the order the writes were made in" end
    local apiZ, regZ = X.fresh()
    if apiZ.loadBundle(regZ, up) ~= true then
      problems[#problems + 1] = "the ordered bundle did not load"
    elseif not same(X.ser(apiZ, regZ), up) or not same(X.ser(apiZ, regZ), X.ser(apiZ, regZ)) then
      problems[#problems + 1] = "a load then a save is not the identity, or a repeated save differs"
    end
    return noProblems(problems)
  end))

function X.auditTileBytes(tb, quick)
  local problems = {}
  local keys = carrierKeys()
  local sizeOf = {}
  for _, sz in ipairs(SIZES) do sizeOf[sz.name] = sz end
  local valueCases = {
    { "standard", 0, 0, { 1, 2, 3, 100, 1023, 1024 } },
    { "standard", 31, 31, { 1, 100, 1024 } },
    { "8x", 127, 127, { 1, 1024 } },
    { "16x", 255, 255, { 1, 1024 } },
    { "16x", 10, 200, { 3 } },
  }
  if quick then valueCases = { { "standard", 0, 0, { 1, 3 } } } end
  for _, vc in ipairs(valueCases) do
    local sz = sizeOf[vc[1]]
    for _, count in ipairs(vc[4]) do
      local a, _, r = newReg(sz.terrain)
      local s = r.stores[keys[1]]
      for lk = 0, count - 1 do
        local gx, gz = vc[2] * 32 + lk % 32, vc[3] * 32 + math.floor(lk / 32)
        if a.setMembership(s, gx, gz, 1) ~= true then error("fixture: membership refused at lk " .. lk, 0) end
      end
      for lk = 0, count - 1 do
        local gx, gz = vc[2] * 32 + lk % 32, vc[3] * 32 + math.floor(lk / 32)
        if a.set(s, gx, gz, valueIn(keys[1], 0.5), 1) ~= true then error("fixture: value refused at lk " .. lk, 0) end
      end
      local p = splitRecord(a.serialise(s))
      local want = tb("value", vc[2], vc[3], count)
      if p == nil or p.body == nil or type(want) ~= "number" or #p.body ~= want then
        problems[#problems + 1] = vc[1] .. " tile " .. vc[2] .. "," .. vc[3] .. " with " .. count .. " entries measures " .. tostring(p and #p.body) .. ", tileBytes says " .. tostring(want)
      end
    end
  end
  local membershipCells = { { "standard", 0, 0 }, { "standard", 31, 31 }, { "8x", 127, 127 }, { "16x", 255, 255 }, { "16x", 10, 200 } }
  local membershipWidths = { 1, 7, 8, 53 }
  if quick then membershipCells, membershipWidths = { { "standard", 0, 0 } }, { 8 } end
  for _, mc in ipairs(membershipCells) do
    local sz = sizeOf[mc[1]]
    for _, w in ipairs(membershipWidths) do
      local a, _, r = newReg(sz.terrain, nil, { membershipChannels = w })
      if a.setMembership(r.stores[keys[1]], mc[2] * 32, mc[3] * 32, 1) ~= true then error("fixture: membership refused", 0) end
      local p = splitRecord(a.serialiseMembership(r))
      local want = tb("membership", mc[2], mc[3], nil, w)
      if p == nil or type(want) ~= "number" or #p.body ~= want then
        problems[#problems + 1] = mc[1] .. " sidecar tile " .. mc[2] .. "," .. mc[3] .. " at width " .. w .. " measures " .. tostring(p and #p.body) .. ", tileBytes says " .. tostring(want)
      end
    end
  end
  local function refusedAs(label, want, ...)
    local got, why = tb(...)
    if got ~= nil or why ~= want then problems[#problems + 1] = label .. " answered " .. tostring(got) .. " " .. tostring(why) .. ", not nil " .. want end
  end
  refusedAs("a count of 0", "TILE_ARGS", "value", 0, 0, 0)
  refusedAs("a count of 1025", "TILE_ARGS", "value", 0, 0, 1025)
  refusedAs("a fractional count", "TILE_ARGS", "value", 0, 0, 1.5)
  refusedAs("no count", "TILE_ARGS", "value", 0, 0, nil)
  refusedAs("a fractional tile x", "TILE_ARGS", "value", 0.5, 0, 1)
  refusedAs("no tile x", "TILE_ARGS", "value", nil, 0, 1)
  refusedAs("an infinite tile x", "TILE_ARGS", "value", math.huge, 0, 1)
  refusedAs("a fractional tile z", "TILE_ARGS", "membership", 0, 0.5, nil, 8)
  refusedAs("a width of 0", "MEMBERSHIP_CHANNELS", "membership", 0, 0, nil, 0)
  refusedAs("a width of 54", "MEMBERSHIP_CHANNELS", "membership", 0, 0, nil, 54)
  refusedAs("a fractional width", "MEMBERSHIP_CHANNELS", "membership", 0, 0, nil, 8.5)
  refusedAs("no width", "MEMBERSHIP_CHANNELS", "membership", 0, 0, nil, nil)
  refusedAs("an unknown kind", "TILE_KIND", "other", 0, 0, 1, 8)
  refusedAs("no kind", "TILE_KIND", nil, 0, 0, 1, 8)
  return problems
end

T.ok("2M-P2B-E8 NAMED (PROPOSED, NEEDS A RULING): the store's tileBytes is the EXACT serialised body "
  .. "length of one tile, measured. A value tile of 1, 2, 3, 100, 1023 and 1024 entries at tile "
  .. "(0,0) and the far tile of the standard map, and at the far or an interior tile of the 8x and "
  .. "16x map, measures exactly what tileBytes says; a sidecar tile of width 1, 7, 8 and 53 does "
  .. "the same at five tile coordinates. Bad arguments are refused by name: a count of 0, 1025, "
  .. "a fraction or none, a tile coordinate that is a fraction, none or infinite, a width of 0, "
  .. "54, a fraction or none, and an unknown or missing kind", chk(function() return noProblems(X.auditTileBytes(need(realApi(), "tileBytes"))) end))

-- =========================================================================================
-- E7E. Every integer on the wire is canonical decimal INSIDE the exactly-representable range,
--      and input outside it is refused rather than raising
-- =========================================================================================
-- This row exists because of a crash this gate found. The canonicaliser used to ask
-- string.format("%d", n) to spell a parsed number back and compared that to the text. A sidecar
-- declaring ch=2147483648 is canonical decimal, so it reached that line, and this test engine
-- RAISES there ("number has no integer representation") because the value is outside its integer
-- range. A raise during a load is not a refusal: the player gets a Lua error instead of a
-- quarantined save. On real Lua 5.1 the same line does not raise at all, it spells the number
-- differently, so the two engines disagreed about the same bytes. The rule below is decided on
-- the TEXT and calls no formatter, so it behaves the same in both.
--
-- The bound is 2^53 - 1, the largest integer a double holds exactly, and it is not arbitrary:
-- above it two DIFFERENT integers share one spelling, which is the second-representation fault
-- the canonicaliser exists to refuse. The row proves the bound itself is still accepted, so the
-- refusal above it is the range and not an off-by-one.

T.ok("2M-P2B-E7E NAMED (PROPOSED, NEEDS A RULING): every integer on the wire is canonical decimal "
  .. "within the largest integer a double holds EXACTLY (2^53 - 1, published as MAX_EXACT_INT), "
  .. "and a number outside that range is REFUSED BY NAME and NEVER RAISES. A header number one "
  .. "past the bound, the next one after it (which spells the same double, and that collision is "
  .. "why the bound is there), and a four-hundred-digit number are each refused as "
  .. "NONCANONICAL_HEADER_NUMBER, whole, changing nothing and not reopening migration; the bound "
  .. "ITSELF is accepted as canonical and refused for its WIDTH instead, so the two faults stay "
  .. "separable; a leading zero is still non-canonical; a sign, a decimal point, an exponent and "
  .. "an empty field are refused by the grammar before canonicality; a negative tile coordinate "
  .. "of minus zero is refused as a non-canonical tile number. Not one of the twenty-three "
  .. "extreme inputs raises. The WRITE side agrees with the READ side: both budget setters accept "
  .. "the bound and refuse one past it, and a store holding the bound re-serialises to bytes its "
  .. "own reader accepts, so the store can never write a number it would itself refuse. That "
  .. "holds on the PHASE 1 STANDALONE path too, whose field id had no upper bound at all until a "
  .. "mutation battery found it: a wide id is written as canonical decimal and survives a round "
  .. "trip, exactly the bound is accepted, and one past it is refused without changing the record. "
  .. "The same holds for the field id written into every imported BASELINE and UNRESOLVED record, "
  .. "which comes from beginImport's own session and not from setMembership: the wide id and the "
  .. "bound itself round-trip exactly in a standalone store and in a registry bundle, two distinct "
  .. "ids one apart near the bound keep distinct baselines, an id past the bound is refused by "
  .. "beginImport without a raise, as a visible quarantine and without changing a byte, and the "
  .. "reader refuses an id one past the bound, two past it, four hundred digits long or with a "
  .. "leading zero in either record by name. 2^53 - 1 is the exact-integer SERIALISATION ceiling a "
  .. "double offers and is NOT evidence of the width of the engine's own farmland id: this row "
  .. "pins the wire format and its refusal, not any native range",
  chk(function()
    local problems = {}
    local api0 = realApi()
    local keys = carrierKeys()
    local bound = api0.MAX_EXACT_INT
    if bound ~= 9007199254740991 then
      problems[#problems + 1] = "MAX_EXACT_INT is " .. tostring(bound) .. ", not 9007199254740991"
    end
    if bound ~= 2 ^ 53 - 1 then
      problems[#problems + 1] = "MAX_EXACT_INT is not 2^53 - 1"
    end
    -- the collision the bound exists to refuse, stated as a fact about this engine's numbers
    if 2 ^ 53 ~= 2 ^ 53 + 1 then
      problems[#problems + 1] = "fixture: 2^53 and 2^53 + 1 are distinguishable here, so the bound needs a different justification"
    end

    local api, reg = X.fresh()
    if api.setMembership(reg.stores[keys[1]], 3, 2, 7) ~= true then error("fixture: the membership write was refused", 0) end
    local good = X.ser(api, reg)
    local huge = string.rep("9", 400)

    -- The invariant that matters most: a save file may be refused but must never crash the load.
    local extremes = {
      "9007199254740992", "9007199254740993", "9007199254740991", huge, "08", "0008",
      "2147483648", "4294967296", "18446744073709551616", "99999999999999999999",
      "+8", "8.0", "8e0", "-8", "0x8", "", " 8", "8 ", "1e309", "nan", "inf", "0.0", "00",
    }
    for _, txt in ipairs(extremes) do
      for _, field in ipairs({ "ch", "len" }) do
        local okBuild, bundle = pcall(function()
          return X.mutate(good, "membership", function(rec) return withField(rec, field, txt) end)
        end)
        if not okBuild then
          problems[#problems + 1] = "fixture: building " .. field .. "=" .. txt .. " failed: " .. tostring(bundle)
        else
          local a, r = X.other()
          local before = X.ser(a, r)
          local okCall, got, why = pcall(function()
            local x, y = a.loadBundle(r, bundle)
            return x, y
          end)
          if not okCall then
            problems[#problems + 1] = field .. "=" .. txt .. " RAISED instead of refusing: " .. tostring(got)
          elseif got == true then
            problems[#problems + 1] = field .. "=" .. txt .. " was ACCEPTED"
          elseif got ~= nil or type(why) ~= "string" or why == "" then
            problems[#problems + 1] = field .. "=" .. txt .. " refused as " .. tostring(got) .. " " .. tostring(why) .. ", not nil and a reason"
          elseif not bundleEquals(X.ser(a, r), before) then
            problems[#problems + 1] = field .. "=" .. txt .. " changed the registry while refusing"
          end
        end
      end
    end

    -- the named reasons, each on its own fault
    local function side(label, field, txt, want)
      local bundle = X.mutate(good, "membership", function(rec) return withField(rec, field, txt) end)
      X.refuse(problems, label, {
        make = X.other, run = function(a, r) return a.loadBundle(r, bundle) end,
        want = want, reopens = false })
    end
    side("a sidecar ch one past the exact-integer bound", "ch", "9007199254740992", "NONCANONICAL_HEADER_NUMBER")
    side("a sidecar ch two past the bound, which spells the same double", "ch", "9007199254740993", "NONCANONICAL_HEADER_NUMBER")
    side("a sidecar ch of four hundred digits", "ch", huge, "NONCANONICAL_HEADER_NUMBER")
    side("a sidecar ch with a leading zero", "ch", "08", "NONCANONICAL_HEADER_NUMBER")
    side("a sidecar len one past the bound", "len", "9007199254740992", "NONCANONICAL_HEADER_NUMBER")
    side("a sidecar ch of EXACTLY the bound, canonical but an impossible width", "ch", "9007199254740991", "MEMBERSHIP_WIDTH")
    for _, txt in ipairs({ "+8", "8.0", "8e0", "-8", "0x8", "" }) do
      side("a sidecar ch spelled " .. (txt == "" and "as nothing at all" or txt), "ch", txt, "MALFORMED_MEMBERSHIP_HEADER")
    end

    -- the sign branch, reachable only through a tile label
    do
      local parts = splitRecord(good.membership)
      local digits = parts.body:match("^O0,0:([A-Za-z0-9+/]+);$")
      if digits == nil then error("fixture: the sidecar body is not one tile", 0) end
      for _, label in ipairs({ "O-0,0:", "O0,-0:" }) do
        local bundle = X.mutate(good, "membership", function(rec)
          return X.withBody(rec, label .. digits .. ";", 1)
        end)
        X.refuse(problems, "a sidecar tile labelled " .. label, {
          make = X.other, run = function(a, r) return a.loadBundle(r, bundle) end,
          want = "NONCANONICAL_TILE_NUMBER", reopens = false })
      end
    end

    -- The writer itself. Spelled out as literals rather than built with string.format, because
    -- THIS ENGINE'S %d raises on every one of the wide values below, which is the whole reason
    -- the store has its own writer.
    local writeInt = need(api0, "writeInt")
    local spellings = {
      { 0, "0" }, { 1, "1" }, { 9, "9" }, { 10, "10" }, { 99, "99" }, { 100, "100" },
      { 1000, "1000" }, { 4000000, "4000000" },
      { 2147483647, "2147483647" }, { 2147483648, "2147483648" },
      { 4294967295, "4294967295" }, { 4294967296, "4294967296" },
      { 9007199254740990, "9007199254740990" }, { bound, "9007199254740991" },
      { -1, "-1" }, { -10, "-10" }, { -2147483648, "-2147483648" },
      { -9007199254740991, "-9007199254740991" },
    }
    for _, s in ipairs(spellings) do
      local ok, got = pcall(writeInt, s[1])
      if not ok then
        problems[#problems + 1] = "writeInt RAISED on " .. s[2] .. ": " .. tostring(got)
      elseif got ~= s[2] then
        problems[#problems + 1] = "writeInt wrote " .. tostring(got) .. ", not " .. s[2]
      end
    end
    -- and it agrees with the engine's own %d everywhere %d still works, so the hand-rolled
    -- writer is not quietly wrong in the ordinary range
    for _, n in ipairs({ 0, 1, 7, 42, 999, 123456, 2147483647 }) do
      local okFmt, want = pcall(string.format, "%d", n)
      if okFmt and writeInt(n) ~= want then
        problems[#problems + 1] = "writeInt and %d disagree on " .. want .. ": " .. tostring(writeInt(n))
      end
    end

    -- the write side: the store cannot write a number its own reader refuses
    for _, spec in ipairs({
      { "setEntryBudget", "entryBudget", function(a, r) return r.stores[keys[1]] end },
      { "setOwnerBudget", "ownerBudget", function(a, r) return r.stores[keys[1]] end },
    }) do
      local a, r = X.fresh()
      local target = spec[3](a, r)
      local set, read = need(a, spec[1]), need(a, spec[2])
      if set(target, bound) ~= true then
        problems[#problems + 1] = spec[1] .. " refused the bound itself"
      elseif read(target) ~= bound then
        problems[#problems + 1] = spec[1] .. " did not store the bound (" .. tostring(read(target)) .. ")"
      else
        local saved = X.ser(a, r)
        local a2, r2 = X.fresh()
        local ok2, why2 = need(a2, "loadBundle")(r2, saved)
        if ok2 ~= true then
          problems[#problems + 1] = "a bundle holding " .. spec[2] .. " at the bound was refused on reload: " .. tostring(why2)
        elseif read(spec[3](a2, r2)) ~= bound then
          problems[#problems + 1] = spec[2] .. " did not survive the reload at the bound"
        end
      end
      local frozen = X.ser(a, r)
      local over, overWhy = set(target, bound + 1)
      if over ~= false then
        problems[#problems + 1] = spec[1] .. " one past the bound answered " .. tostring(over) .. " " .. tostring(overWhy) .. ", not false"
      end
      if not bundleEquals(X.ser(a, r), frozen) then
        problems[#problems + 1] = spec[1] .. " one past the bound changed the bytes while refusing"
      end
    end

    -- THE PHASE 1 STANDALONE PATH, which had no upper bound on a field id at all. A mutation
    -- battery found this: the registry path is bounded by its declared membership width, but a
    -- standalone store took any positive integer and wrote it, so it could save an id its own
    -- reader refuses. The id is written by the same writer and must read back exactly.
    do
      local geom = need(api0, "resolveGeometry")(2048)
      local layer = firstLayer()
      local newStore = need(api0, "newStore")
      local wide = 4503599627370495
      local s = newStore(geom, layer)
      if api0.setMembership(s, 3, 2, wide) ~= true then
        problems[#problems + 1] = "a standalone store refused a field id of " .. writeInt(wide)
      else
        if api0.membershipOf(s, 3, 2) ~= wide then
          problems[#problems + 1] = "a standalone store reads the wide field id back as " .. tostring(api0.membershipOf(s, 3, 2))
        end
        local okS, blob = pcall(need(api0, "serialise"), s)
        if not okS then
          problems[#problems + 1] = "serialising a standalone store with a wide field id RAISED: " .. tostring(blob)
        else
          if not blob:find("=" .. writeInt(wide) .. ",", 1, true) then
            problems[#problems + 1] = "the standalone owners body does not spell the wide field id as canonical decimal"
          end
          local back, why = X.parsed(api0, geom, blob, layer)
          if type(back) ~= "table" then
            problems[#problems + 1] = "a standalone record holding a wide field id was refused on reload: " .. tostring(why)
          elseif api0.membershipOf(back, 3, 2) ~= wide then
            problems[#problems + 1] = "the wide field id did not survive a standalone round trip (" .. tostring(api0.membershipOf(back, 3, 2)) .. ")"
          end
        end
      end
      local s2 = newStore(geom, layer)
      local before = need(api0, "serialise")(s2)
      local tooBig, tbWhy = api0.setMembership(s2, 3, 2, bound + 1)
      if tooBig ~= false then
        problems[#problems + 1] = "a standalone field id one past the bound answered " .. tostring(tooBig) .. " " .. tostring(tbWhy) .. ", not false"
      end
      if api0.serialise(s2) ~= before then
        problems[#problems + 1] = "a refused standalone field id changed the record"
      end
      if api0.setMembership(s2, 3, 2, bound) ~= true then
        problems[#problems + 1] = "a standalone field id of EXACTLY the bound was refused, so the refusal above it is not the range"
      end
    end

    -- THE BASELINE AND UNRESOLVED RECORDS. An imported field id is written two more ways, into
    -- every baseline ("B") record and every unresolved ("U") record, and it comes from the import
    -- session's own id and not through setMembership, so the standalone bound above never reaches
    -- it: beginImport took any positive integer, the writer spelled it and the reader then refused
    -- the whole record on reload. 2^53 - 1 is the largest integer a DOUBLE holds exactly, which is
    -- all the wire can promise. It is a SERIALISATION ceiling and NOT evidence of the width of the
    -- engine's own farmland id, so these checks pin the wire format and the refusal, not any
    -- native range.
    do
      local geom = need(api0, "resolveGeometry")(2048)
      local layer = firstLayer()
      local newStore = need(api0, "newStore")
      local serialise = need(api0, "serialise")
      local wide = 4503599627370495

      local function own(store, id)
        for gx = 0, 1 do
          for gz = 0, 1 do
            if need(api0, "setMembership")(store, gx, gz, id) ~= true then
              error("fixture: ownership of " .. writeInt(id) .. " was refused", 0)
            end
          end
        end
      end

      -- ONE coarse cell (4 m, so four 2 m cells) imported for one source field, through the real
      -- beginImport, addLegacyCell and commitImport. Never raises: a raise is an answer.
      local function importField(store, id, lay)
        local okRun, applied, why = pcall(function()
          local session, bwhy = need(api0, "beginImport")(store, { fieldId = id, layer = lay or layer,
            coarseSize = 4, origin = "CENTRED", gridSource = "savegame.schema:v12;mapEra=4x" })
          if session == nil then return nil, bwhy end
          if need(api0, "addLegacyCell")(session, 0, 0, valueIn(lay or layer, 0.5)) ~= true then
            return nil, "addLegacyCell refused"
          end
          return need(api0, "commitImport")(store, session)
        end)
        if not okRun then return nil, "RAISED:" .. tostring(applied) end
        return applied, why
      end

      -- serialise, reload through the real parser, and require the same bytes back
      local function roundTrip(label, store)
        local okS, blob = pcall(serialise, store)
        if not okS then
          problems[#problems + 1] = label .. ": serialising RAISED: " .. tostring(blob)
          return nil, nil
        end
        local back, why = X.parsed(api0, geom, blob, layer)
        if type(back) ~= "table" then
          problems[#problems + 1] = label .. ": the record was refused on reload: " .. tostring(why)
          return blob, nil
        end
        if serialise(back) ~= blob then
          problems[#problems + 1] = label .. ": the reloaded store did not re-serialise to the same bytes"
        end
        return blob, back
      end

      -- the wide id, and the bound ITSELF, in a baseline and in an unresolved record
      for _, id in ipairs({ wide, bound }) do
        local text = writeInt(id)

        local s = newStore(geom, layer)
        own(s, id)
        local applied, why = importField(s, id)
        local label = "a baseline of field " .. text
        if applied ~= 4 then
          problems[#problems + 1] = label .. " applied " .. tostring(applied) .. " cells (" .. tostring(why) .. "), not 4"
        else
          local blob, back = roundTrip(label, s)
          if blob ~= nil and not blob:find("B4,0,0," .. text .. ",", 1, true) then
            problems[#problems + 1] = label .. " is not spelled as canonical decimal in its B record"
          end
          if back ~= nil then
            if need(api0, "baselineFieldOf")(back, 0, 0) ~= id then
              problems[#problems + 1] = label .. " reads back as " .. tostring(need(api0, "baselineFieldOf")(back, 0, 0))
            end
            if need(api0, "countBaselines")(back) ~= 1 then
              problems[#problems + 1] = label .. " reloaded with " .. tostring(need(api0, "countBaselines")(back)) .. " baselines, not 1"
            end
          end
        end

        local u = newStore(geom, layer)
        local uApplied, uWhy = importField(u, id)
        label = "an unresolved record of field " .. text
        local rec = need(api0, "unresolvedImports")(u)
        if uApplied ~= 0 or type(rec) ~= "table" or #rec ~= 1 or rec[1].fieldId ~= id or rec[1].cells ~= 4 then
          problems[#problems + 1] = label .. " was not kept as one record of four cells (applied " .. tostring(uApplied) .. ", " .. tostring(uWhy) .. ")"
        else
          local blob, back = roundTrip(label, u)
          if blob ~= nil and not blob:find("U" .. text .. ",4,", 1, true) then
            problems[#problems + 1] = label .. " is not spelled as canonical decimal in its U record"
          end
          local backRec = back ~= nil and need(api0, "unresolvedImports")(back) or nil
          if back ~= nil and (type(backRec) ~= "table" or #backRec ~= 1 or backRec[1].fieldId ~= id or backRec[1].cells ~= 4) then
            problems[#problems + 1] = label .. " did not survive the round trip as one record of four cells"
          end
        end

        -- and through a REGISTRY store, the shape production uses, where no cell is owned
        local a, r = X.fresh()
        local rlayer = keys[1]
        local rApplied, rWhy = importField(r.stores[rlayer], id, rlayer)
        label = "a registry store holding an unresolved record of field " .. text
        if rApplied ~= 0 then
          problems[#problems + 1] = label .. " applied " .. tostring(rApplied) .. " cells (" .. tostring(rWhy) .. "), not 0"
        else
          local bundle = X.ser(a, r)
          local a2, r2 = X.fresh()
          local okL, whyL = need(a2, "loadBundle")(r2, bundle)
          if okL ~= true then
            problems[#problems + 1] = label .. " was refused on reload: " .. tostring(whyL)
          else
            local back = need(a2, "unresolvedImports")(r2.stores[rlayer])
            if type(back) ~= "table" or #back ~= 1 or back[1].fieldId ~= id or back[1].cells ~= 4 then
              problems[#problems + 1] = label .. " did not survive the bundle round trip"
            end
            if need(a2, "countBaselines")(r2.stores[rlayer]) ~= 1 then
              problems[#problems + 1] = label .. " reloaded with the wrong number of baselines"
            end
            if not bundleEquals(X.ser(a2, r2), bundle) then
              problems[#problems + 1] = label .. " did not re-serialise to the same bundle"
            end
          end
        end
      end

      -- two DISTINCT source fields near the bound, one apart, importing the same coarse cell:
      -- each keeps its own baseline and the wire keeps both. The identity of a baseline carries
      -- the field id, and an id spelled to fewer digits than it has would alias its neighbour.
      do
        local label = "two source fields one apart near the bound importing the same coarse cell"
        local s = newStore(geom, layer)
        own(s, wide)
        local first = importField(s, wide)
        local second, secondWhy = importField(s, wide - 1)
        if first ~= 4 or second ~= 0 then
          problems[#problems + 1] = label .. ": the imports applied " .. tostring(first) .. " and " .. tostring(second) .. " cells (" .. tostring(secondWhy) .. "), not 4 and 0"
        end
        if need(api0, "countBaselines")(s) ~= 2 then
          problems[#problems + 1] = label .. ": the store kept " .. tostring(need(api0, "countBaselines")(s)) .. " baselines, not 2, so one field's identity aliased the other's"
        end
        local blob, back = roundTrip(label, s)
        if back ~= nil then
          if need(api0, "countBaselines")(back) ~= 2 then
            problems[#problems + 1] = label .. ": the reload kept " .. tostring(need(api0, "countBaselines")(back)) .. " baselines, not 2"
          end
          if need(api0, "baselineFieldOf")(back, 0, 0) ~= wide then
            problems[#problems + 1] = label .. ": the cell's baseline reads back as field " .. tostring(need(api0, "baselineFieldOf")(back, 0, 0))
          end
          local backRec = need(api0, "unresolvedImports")(back)
          if type(backRec) ~= "table" or #backRec ~= 1 or backRec[1].fieldId ~= wide - 1 or backRec[1].cells ~= 4 then
            problems[#problems + 1] = label .. ": the second field's unresolved record did not survive"
          end
        end
      end

      -- the WRITE side is bounded where the read side is: past the bound, beginImport refuses
      -- by name, never raises, writes nothing and leaves the refusal visible. A standalone store
      -- and a registry store both.
      for _, over in ipairs({ bound + 1, bound + 2, 2 ^ 63, 1e300 }) do
        for _, kind in ipairs({ "standalone", "registry" }) do
          local label = "a " .. kind .. " import for field id " .. tostring(over)
          local store, lay, before, ser
          if kind == "standalone" then
            store, lay = newStore(geom, layer), layer
            ser = function() return serialise(store) end
          else
            local a, r = X.fresh()
            store, lay = r.stores[keys[1]], keys[1]
            ser = function() return X.ser(a, r) end
          end
          before = ser()
          local queued = #(need(api0, "quarantinedImports")(store) or {})
          local okB, session, why = pcall(need(api0, "beginImport"), store, { fieldId = over, layer = lay,
            coarseSize = 4, origin = "CENTRED", gridSource = "savegame.schema:v12;mapEra=4x" })
          if not okB then
            problems[#problems + 1] = label .. " RAISED: " .. tostring(session)
          elseif session ~= nil then
            problems[#problems + 1] = label .. " was ACCEPTED, so the record could be written and then refused on reload"
          else
            if type(why) ~= "string" or why == "" then
              problems[#problems + 1] = label .. " was refused without a reason"
            end
            if #(need(api0, "quarantinedImports")(store) or {}) ~= queued + 1 then
              problems[#problems + 1] = label .. " was refused but not recorded as a visible quarantine"
            end
          end
          if kind == "standalone" then
            if ser() ~= before then problems[#problems + 1] = label .. " changed the record while refusing" end
          elseif not bundleEquals(ser(), before) then
            problems[#problems + 1] = label .. " changed the bundle while refusing"
          end
        end
      end

      -- the READ side refuses an out-of-range or non-canonical field id in either record, by
      -- name, and never raises. The records are resealed, so the field id is the only fault.
      do
        local s = newStore(geom, layer)
        own(s, wide)
        local u = newStore(geom, layer)
        if importField(s, wide) ~= 4 or importField(u, wide) ~= 0 then error("fixture: the two stores did not import", 0) end
        local bBlob, uBlob = serialise(s), serialise(u)
        local text = writeInt(wide)
        local function reseatId(blob, from, to)
          local parts, whyP = splitRecord(blob)
          if parts == nil then error("fixture: " .. tostring(whyP), 0) end
          local a, b = parts.body:find(from, 1, true)
          if a == nil then error("fixture: the body has no " .. from, 0) end
          return X.withBody(blob, parts.body:sub(1, a - 1) .. to .. parts.body:sub(b + 1))
        end
        local spellings = {
          { "one past the bound", "9007199254740992" },
          { "two past the bound, which spells the same double", "9007199254740993" },
          { "four hundred digits", string.rep("9", 400) },
          { "a leading zero", "0" .. text },
        }
        for _, sp in ipairs(spellings) do
          local bRec = reseatId(bBlob, "B4,0,0," .. text .. ",", "B4,0,0," .. sp[2] .. ",")
          local back, why = X.parsed(api0, geom, bRec, layer)
          if back ~= nil then
            problems[#problems + 1] = "a baseline field id of " .. sp[1] .. " was ACCEPTED"
          elseif why ~= "NONCANONICAL_BASELINE_NUMBER" then
            problems[#problems + 1] = "a baseline field id of " .. sp[1] .. " was refused as " .. tostring(why) .. ", not NONCANONICAL_BASELINE_NUMBER"
          end
          local uRec = reseatId(uBlob, "U" .. text .. ",4,", "U" .. sp[2] .. ",4,")
          local uBack, uWhy = X.parsed(api0, geom, uRec, layer)
          if uBack ~= nil then
            problems[#problems + 1] = "an unresolved field id of " .. sp[1] .. " was ACCEPTED"
          elseif uWhy ~= "NONCANONICAL_UNRESOLVED_NUMBER" then
            problems[#problems + 1] = "an unresolved field id of " .. sp[1] .. " was refused as " .. tostring(uWhy) .. ", not NONCANONICAL_UNRESOLVED_NUMBER"
          end
        end
        -- the same edit with the bound itself is ACCEPTED, so the refusals above are the range
        local bAt, bAtWhy = X.parsed(api0, geom, reseatId(bBlob, "B4,0,0," .. text .. ",", "B4,0,0,9007199254740991,"), layer)
        if type(bAt) ~= "table" then problems[#problems + 1] = "a baseline field id of EXACTLY the bound was refused: " .. tostring(bAtWhy) end
        local uAt, uAtWhy = X.parsed(api0, geom, reseatId(uBlob, "U" .. text .. ",4,", "U9007199254740991,4,"), layer)
        if type(uAt) ~= "table" then problems[#problems + 1] = "an unresolved field id of EXACTLY the bound was refused: " .. tostring(uAtWhy) end
      end
    end
    return noProblems(problems)
  end))

-- =========================================================================================
-- N. NORMALISED result shapes, and the persisted hold
-- =========================================================================================
-- The all-records g3 scan of a bundle is row T4C. The two rows here pin what a caller can rely
-- on: ONE shape for every answer of the load surface (no row may accept `table` in one place and
-- `true` in another), and a hold the player can see that survives a save and a reload.

function X.auditN1(only)
    local problems = {}
    local V = X.valueGens()
    local keys = V.keys
    local slot = keys[2]
    local geom = V.reg.geom
    local function pk(...) return { n = select("#", ...), ... } end
    local function describe(r, reg)
      local out = {}
      for i = 1, r.n do
        local v = r[i]
        if v == nil then out[i] = "nil"
        elseif v == true then out[i] = "true"
        elseif v == false then out[i] = "false"
        elseif type(v) == "string" then out[i] = (v == "") and "emptystring" or "string"
        elseif type(v) == "table" then
          local isStore = false
          for _, k in ipairs(keys) do if rawequal(reg.stores[k], v) then isStore = true end end
          out[i] = isStore and "store" or "table"
        else out[i] = type(v) end
      end
      return r.n .. ":" .. table.concat(out, ",")
    end
    local function case(label, build, op, want, second)
      if only ~= nil and not label:find(only, 1, true) then return end
      local api, reg = build()
      local okc, a = pcall(function() return pk(op(api, reg)) end)
      if not okc then problems[#problems + 1] = label .. " RAISED: " .. tostring(a); return end
      local got = describe(a, reg)
      if got ~= want then problems[#problems + 1] = label .. " answered " .. got .. ", not " .. want end
      if second ~= nil and a[2] ~= second then problems[#problems + 1] = label .. " answered " .. tostring(a[2]) .. ", not " .. second end
      if want == "1:store" and not rawequal(a[1], reg.stores[slot]) then problems[#problems + 1] = label .. " did not return the store the registry now holds" end
    end
    local REFUSED = "2:nil,string"
    local function loaded(bundle)
      return function()
        local a, r = X.fresh()
        if need(realApi(), "loadBundle")(r, bundle) ~= true then error("fixture: the bundle was refused", 0) end
        return a, r
      end
    end
    local g3slot = toVersion(V.g2.layers[slot], "g3")
    local badSum = V.g2.layers[slot]:gsub("|sum=%x%x%x%x%x%x%x%x|", "|sum=00000000|", 1)
    case("loadBundle of a valid bundle", X.fresh, function(a, r) return need(a, "loadBundle")(r, V.g2) end, "1:true")
    case("loadBundle of a committed first generation", X.fresh, function(a, r) return a.loadBundle(r, V.g1) end, "1:true")
    case("loadRecord of a member of the live generation", loaded(V.g2), function(a, r) return need(a, "loadRecord")(r, slot, V.g2.layers[slot]) end, "1:store")
    case("recoverBundle of a committed bundle", X.fresh, function(a, r) return need(a, "recoverBundle")(r, V.g2) end, "2:true,string", "CURRENT")
    case("recoverBundle of an interrupted bundle", X.fresh, function(a, r) return a.recoverBundle(r, V.g2open) end, "2:true,string", "ROLLED_BACK")
    case("beginBundle of a committed registry", loaded(V.g2), function(a, r) return need(a, "beginBundle")(r) end, "1:true")
    case("commitBundle of an open registry", function()
        local a, r = loaded(V.g2)()
        if need(a, "beginBundle")(r) ~= true then error("fixture: beginBundle refused", 0) end
        return a, r
      end, function(a, r) return need(a, "commitBundle")(r) end, "1:true")
    case("loadBundle with no registry", X.fresh, function(a) return need(a, "loadBundle")(nil, V.g2) end, REFUSED)
    case("loadBundle with no bundle", X.fresh, function(a, r) return a.loadBundle(r, nil) end, REFUSED)
    case("loadBundle of a string", X.fresh, function(a, r) return a.loadBundle(r, "bundle") end, REFUSED)
    case("loadBundle of a bundle with no layers table", X.fresh, function(a, r) return a.loadBundle(r, { membership = V.g2.membership }) end, REFUSED)
    case("loadBundle with a g3 member", X.fresh, function(a, r) return a.loadBundle(r, X.mutate(V.g2, slot, function() return g3slot end)) end, REFUSED)
    case("loadBundle with a member that fails its checksum", X.fresh, function(a, r) return a.loadBundle(r, X.mutate(V.g2, slot, function() return badSum end)) end, REFUSED)
    case("loadBundle with a member missing", X.fresh, function(a, r) return a.loadBundle(r, X.mutate(V.g2, slot, function() return nil end)) end, REFUSED)
    case("loadBundle over the aggregate budget", function()
        local a, r = X.fresh()
        if need(a, "setAggregateBudget")(r, X.total(V.g2) - 1) ~= true then error("fixture: the budget was refused", 0) end
        return a, r
      end, function(a, r) return a.loadBundle(r, V.g2) end, REFUSED)
    case("loadRecord with no registry", X.fresh, function(a) return need(a, "loadRecord")(nil, slot, V.g2.layers[slot]) end, REFUSED)
    case("loadRecord of an unknown slot", loaded(V.g2), function(a, r) return a.loadRecord(r, "noSuchLayer", V.g2.layers[slot]) end, REFUSED)
    case("loadRecord with no slot", loaded(V.g2), function(a, r) return a.loadRecord(r, nil, V.g2.layers[slot]) end, REFUSED)
    case("loadRecord of a number", loaded(V.g2), function(a, r) return a.loadRecord(r, slot, 7) end, REFUSED)
    case("loadRecord of nothing", loaded(V.g2), function(a, r) return a.loadRecord(r, slot, nil) end, REFUSED)
    case("loadRecord of garbage", loaded(V.g2), function(a, r) return a.loadRecord(r, slot, "garbage") end, REFUSED)
    case("loadRecord of a g3 record", loaded(V.g2), function(a, r) return a.loadRecord(r, slot, g3slot) end, REFUSED)
    case("loadRecord of another generation", loaded(V.g2), function(a, r) return a.loadRecord(r, slot, V.g1.layers[slot]) end, REFUSED)
    case("recoverBundle with no registry", X.fresh, function(a) return need(a, "recoverBundle")(nil, V.g2) end, REFUSED)
    case("recoverBundle with no bundle", X.fresh, function(a, r) return a.recoverBundle(r, nil) end, REFUSED)
    case("recoverBundle of a torn previous", X.fresh, function(a, r)
        return a.recoverBundle(r, X.mutate(V.g2open, slot, function(rec) return X.rewritePrev(rec, function(p) return p:sub(1, #p - 3) end) end))
      end, REFUSED)
    case("recoverBundle with a g3 member", X.fresh, function(a, r) return a.recoverBundle(r, X.mutate(V.g2, slot, function() return g3slot end)) end, REFUSED)
    case("beginBundle with no registry", X.fresh, function(a) return need(a, "beginBundle")(nil) end, REFUSED)
    case("beginBundle of an open generation", X.fresh, function(a, r) return a.beginBundle(r) end, REFUSED)
    case("commitBundle with no registry", X.fresh, function(a) return need(a, "commitBundle")(nil) end, REFUSED)
    case("commitBundle of a committed registry", loaded(V.g2), function(a, r) return a.commitBundle(r) end, REFUSED)
    if geom == nil then problems[#problems + 1] = "fixture: no geometry" end
    return problems
end

T.ok("2M-P2B-N1 NAMED (PROPOSED, NEEDS A RULING): the RESULT SHAPES of the load surface are one "
  .. "shape each and never two spellings of success. loadBundle succeeds with exactly ONE value, "
  .. "`true`. loadRecord succeeds with exactly ONE value, the installed store, which is the very "
  .. "object the registry now holds for that layer. recoverBundle succeeds with `true` and the "
  .. "word CURRENT or ROLLED_BACK. beginBundle and commitBundle succeed with exactly one `true`. "
  .. "EVERY refusal of all five, whatever its cause (no registry, no bundle, a bad slot, a bad "
  .. "record, an unshipped g3 record, a torn bundle, a misuse, the budget), is exactly TWO values: "
  .. "`nil` and a non-empty reason string, never `false`, never a table, never a lone `nil`. "
  .. "Nothing raises",
  chk(function() return noProblems(X.auditN1()) end))

function X.auditN2()
    local problems = {}
    local V = X.valueGens()
    local slot = V.keys[2]
    local function held(api, reg) local h = need(api, "holdState")(reg); return h.rollback == true, h.migration == true end
    local function expect(label, api, reg, rollback, migration)
      local r, m = held(api, reg)
      if r ~= rollback or m ~= migration then
        problems[#problems + 1] = label .. ": rollback " .. tostring(r) .. " and migration " .. tostring(m) .. ", not " .. tostring(rollback) .. " and " .. tostring(migration)
      end
      if need(api, "holdState")(reg).held ~= (rollback or migration) then problems[#problems + 1] = label .. ": `held` is not the OR of the two kinds" end
    end
    local function reload(label, api, reg)
      local a, r = X.other()
      local ok, why = need(a, "loadBundle")(r, X.ser(api, reg))
      if ok ~= true then problems[#problems + 1] = label .. ": the saved bundle was refused on reload: " .. tostring(why) end
      return a, r
    end
    local api, reg = X.other()
    local ok, mode = need(api, "recoverBundle")(reg, V.g2open)
    if ok ~= true or mode ~= "ROLLED_BACK" then error("fixture: the interrupted bundle was not rolled back: " .. tostring(ok) .. " " .. tostring(mode), 0) end
    expect("after a rollback", api, reg, true, false)
    local a2, r2 = reload("the rollback hold", api, reg)
    expect("after saving and reloading a rollback hold", a2, r2, true, false)
    local before = X.bytes(api, reg)
    local g3bad = X.mutate(V.g2, slot, function(rec) return toVersion(rec, "g3") end)
    local refused, why = need(a2, "loadBundle")(r2, g3bad)
    if refused ~= nil or type(why) ~= "string" then problems[#problems + 1] = "the g3 bundle was not refused: " .. tostring(refused) .. " " .. tostring(why) end
    expect("after a refused g3 load on a registry that already held a rollback", a2, r2, true, true)
    if need(a2, "migrationState")(r2).reopened ~= true then problems[#problems + 1] = "the g3 discovery did not reopen migration" end
    local a3, r3 = reload("both holds", a2, r2)
    expect("after saving and reloading both holds", a3, r3, true, true)
    local x1, x2 = need(a3, "acknowledgeHold")(r3, "migration")
    if x1 ~= true or x2 ~= nil then problems[#problems + 1] = "acknowledging the migration hold answered " .. tostring(x1) .. " " .. tostring(x2) end
    expect("after acknowledging only the migration hold", a3, r3, true, false)
    if need(a3, "migrationState")(r3).reopened ~= false then problems[#problems + 1] = "acknowledging the migration hold left migration reopened" end
    local a4, r4 = reload("one hold left", a3, r3)
    expect("after saving and reloading with only the rollback hold left", a4, r4, true, false)
    if need(a4, "loadBundle")(r4, V.g1) ~= true then problems[#problems + 1] = "a clean bundle was refused by a registry that holds a rollback" end
    expect("after an accepted clean load on a registry holding a rollback", a4, r4, true, false)
    local bad, badWhy = a4.loadBundle(r4, "not a bundle")
    if bad ~= nil or type(badWhy) ~= "string" then problems[#problems + 1] = "garbage was not refused by name" end
    expect("after a refused load on a registry holding a rollback", a4, r4, true, false)
    local sizeHeld = X.bytes(a4, r4)
    if need(a4, "acknowledgeHold")(r4, "rollback") ~= true then problems[#problems + 1] = "the rollback hold could not be acknowledged" end
    expect("after acknowledging the rollback hold", a4, r4, false, false)
    if X.bytes(a4, r4) ~= sizeHeld then problems[#problems + 1] = "a hold changes the serialised size (" .. sizeHeld .. " with it, " .. X.bytes(a4, r4) .. " without)" end
    local a5, r5 = reload("no hold left", a4, r4)
    expect("after saving and reloading with every hold acknowledged", a5, r5, false, false)
    local none, nwhy = need(a5, "acknowledgeHold")(r5, "migration")
    if none ~= nil or nwhy ~= "NO_HOLD" then problems[#problems + 1] = "acknowledging a migration hold that is not there answered " .. tostring(none) .. " " .. tostring(nwhy) end
    local unk, uwhy = a5.acknowledgeHold(r5, "everything")
    if unk ~= nil or uwhy ~= "HOLD_KIND" then problems[#problems + 1] = "acknowledging an unknown hold answered " .. tostring(unk) .. " " .. tostring(uwhy) end
    local nr, nrwhy = a5.acknowledgeHold(nil, "rollback")
    if nr ~= nil or type(nrwhy) ~= "string" or nrwhy == "" then problems[#problems + 1] = "acknowledging with no registry answered " .. tostring(nr) .. " " .. tostring(nrwhy) end
    if before == nil then problems[#problems + 1] = "fixture: no size" end
    return problems
end

T.ok("2M-P2B-N2 NAMED (PROPOSED, NEEDS A RULING): a HOLD the player can see survives a save and a "
  .. "reload. A bundle recovered by rolling back holds the rollback, and the registry that loads "
  .. "that registry's saved bundle holds it too. An unshipped g3 record discovered in a bundle "
  .. "reopens migration and holds that too, and a reloaded registry holds it. The two holds are "
  .. "independent: acknowledging one leaves the other, in the registry and in a registry reloaded "
  .. "from its save, and a hold that was acknowledged does not come back after a save and a reload. "
  .. "A load, whether refused or accepted, never clears a hold on its own. A hold is byte-neutral, "
  .. "so it can never be what takes a bundle over its aggregate budget. A hold that is not there is "
  .. "refused as NO_HOLD and an unknown kind as HOLD_KIND",
  chk(function() return noProblems(X.auditN2()) end))

-- =========================================================================================
-- F6 to F10. CRAFTED FALSE-GREEN CONTROLS for every auditor the transaction groups added
-- =========================================================================================
-- Groups A, T, E and N are auditors: each walks a list of checks and returns the problems it
-- found, and a row passes when that list is empty. An empty list is exactly what a BROKEN auditor
-- returns too, so every one of them is run here against deliberately broken implementations that
-- must make it speak. Without these rows a green A1 could mean "the budget edge holds" or
-- "the edge was never tested", and nothing in the output would tell the two apart.
--
-- The mechanism: X.withFresh swaps the X.fresh the auditors build their registries with for an
-- adapter whose named functions are the fake's and whose every other function is the real one.
-- The real store is therefore defective in ONE named way per case, which is what isolates the
-- check being proved. Fixtures a case needs intact are built OUTSIDE the swap.

--- Run fn with X.fresh replaced by an adapter over `over`, then restore it even if fn raises.
--- Each override is called as f(realApi, reg, <the original arguments>).
function X.withFresh(over, fn)
  local real = realApi()
  local saved = X.fresh
  X.fresh = function(opts)
    local api, reg = saved(opts)
    local proxy = setmetatable({}, { __index = function(_, k)
      local f = over[k]
      if f == nil then return api[k] end
      return function(...) return f(real, reg, ...) end
    end })
    return proxy, reg
  end
  local ok, res = pcall(fn)
  X.fresh = saved
  if not ok then error(res, 0) end
  return res
end

--- A case runner for auditAuditors: turn a raise into a reportable problem, so a fake that
--- breaks the auditor outright is still a visible failure and never a silent pass.
function X.fakeRun(over, fn)
  return function()
    local ok, res = pcall(function() return X.withFresh(over, fn) end)
    if not ok then return { "RAISED: " .. tostring(res) } end
    return res
  end
end

--- E6's own logic, as an auditor, so F10 can run it against broken stubs.
function X.auditPackStubs()
  local problems = {}
  local made = #PACK_ATTEMPTS
  if made ~= 0 then
    problems[#problems + 1] = "the store (or a row) called " .. made .. " pack function(s): " .. table.concat(PACK_ATTEMPTS, ",", 1, math.min(made, 6))
  end
  for _, libName in ipairs({ "pack", "unpack", "packsize" }) do
    if REAL_PACK_LIB[libName] == nil then
      problems[#problems + 1] = "the real string." .. libName .. " was not captured, so the oracle rows had no reference"
    elseif string[libName] == REAL_PACK_LIB[libName] then
      problems[#problems + 1] = "string." .. libName .. " is the REAL function again, so the bar no longer ran on a Lua 5.1 library"
    else
      local ok, err = pcall(string[libName], "<d", 1)
      if ok then
        problems[#problems + 1] = "the stub for string." .. libName .. " did not raise"
      elseif not tostring(err):find("STRING_" .. libName:upper() .. "_UNAVAILABLE_ON_LUA_5_1", 1, true) then
        problems[#problems + 1] = "the stub for string." .. libName .. " raised " .. tostring(err) .. ", not its named error"
      end
    end
  end
  local probed = #PACK_ATTEMPTS - made
  if probed ~= 3 then problems[#problems + 1] = "the three stubs counted " .. probed .. " probe call(s), not 3" end
  for i = #PACK_ATTEMPTS, made + 1, -1 do PACK_ATTEMPTS[i] = nil end
  return problems
end

-- Every F row below reports through auditAuditors, so if THAT were inert each one would pass
-- while proving nothing. One row therefore audits the auditor of the auditors: it is handed a
-- case that reports nothing while claiming a defect, and a case that reports a problem while
-- claiming to be clean, and it must complain about both. This is the bottom of the chain.
T.ok("2M-P2B-F5B CONTROL the auditor-of-auditors is itself LIVE: given a case that finds "
  .. "nothing while a defect was expected it says so by name, given a case that reports a "
  .. "problem while claiming to be clean it says so, given a case whose reported problem "
  .. "does not mention the expected text it says so, and given two correct cases it stays "
  .. "silent. Without this row an inert auditAuditors would make every F row below a "
  .. "vacuous pass", chk(function()
    local problems = {}
    local function one(label, cases, want)
      local got = auditAuditors(cases)
      if want == nil then
        if #got ~= 0 then problems[#problems + 1] = label .. ": complained when it should not: " .. table.concat(got, "; ") end
      elseif #got == 0 then
        problems[#problems + 1] = label .. ": said NOTHING, so auditAuditors cannot fail and every F row is vacuous"
      elseif not problemMentions(got, want) then
        problems[#problems + 1] = label .. ": complained without saying " .. want .. ": " .. table.concat(got, "; ")
      end
    end
    local function case(name, out, expect) return { name = name, expect = expect, run = function() return out end } end
    one("a defect that was not caught", { case("x", {}, "SOMETHING") }, "cannot fail on this defect")
    one("a clean case that reported anyway", { case("x", { "a problem" }, nil) }, "should be clean but reported")
    one("a problem that does not mention the expected text", { case("x", { "a problem" }, "SOMETHING") }, "wrong reason")
    one("two correct cases", { case("x", { "mentions SOMETHING here" }, "SOMETHING"), case("y", {}, nil) }, nil)
    return noProblems(problems)
  end))

T.ok("2M-P2B-F6 CONTROL the AGGREGATE BUDGET EDGE auditor passes a sound store and refuses each of "
  .. "eight unsound ones BY NAME: a budget setter that is ignored, a bound that is exclusive "
  .. "instead of inclusive, a refusal that changes the registry anyway, a refusal that leaves no "
  .. "historical receipt, a refusal that sets the per-layer over-budget flag, a refusal that "
  .. "leaves the bundle reported CURRENTLY over, and a refusal that names the wrong reason",
  chk(function()
    local function spec()
      return {
        build = function(api, reg)
          for i = 1, 8 do
            if need(api, "invalidateMembership")(reg.stores[firstLayer()], i % 2 == 1 and "geometry" or "plough") ~= true then
              error("fixture: invalidation " .. i .. " refused", 0)
            end
          end
        end,
        step = function(api, reg) return need(api, "invalidateMembership")(reg.stores[firstLayer()], "geometry") end,
        named = true, grow = 21,
      }
    end
    local function run(over)
      return X.fakeRun(over, function()
        local problems = {}
        X.edge(problems, "the version 9 to 10", spec())
        return problems
      end)
    end
    local function refusedThen(after)
      return function(real, reg, store, cause)
        local ok, why = real.invalidateMembership(store, cause)
        if ok ~= true then return after(real, reg, ok, why) end
        return ok, why
      end
    end
    return noProblems(auditAuditors({
      { name = "a sound store", expect = nil, run = run({}) },
      { name = "a budget setter that is ignored", expect = "one byte over the budget was ACCEPTED",
        run = run({ setAggregateBudget = function() return true end }) },
      { name = "an exclusive bound", expect = "so the bound is not inclusive",
        run = run({ setAggregateBudget = function(real, reg, r, n) return real.setAggregateBudget(r, n - 1) end }) },
      { name = "a refusal that writes anyway", expect = "CHANGED the registry",
        run = run({ invalidateMembership = refusedThen(function(real, reg, ok, why)
          real.notePermissionChange(reg, 1)
          return ok, why
        end) }) },
      { name = "a refusal with no receipt", expect = "left no historical receipt",
        run = run({ aggregateBudgetFault = function() return nil end }) },
      { name = "a refusal that sets the per-layer flag", expect = "set a per-layer over-budget flag",
        run = run({ isOverBudget = function() return true end }) },
      { name = "a refusal that leaves the bundle currently over", expect = "left the bundle currently over",
        run = run({ isOverAggregateBudget = function() return true end }) },
      { name = "a refusal naming the wrong reason", expect = "refused with OTHER",
        run = run({ invalidateMembership = refusedThen(function() return nil, "OTHER" end) }) },
    }))
  end))

T.ok("2M-P2B-F7 CONTROL the STRICT LOAD EDGE auditor passes a sound store and refuses each of six "
  .. "unsound ones BY NAME: a load one byte over the budget that is accepted, an exclusive bound "
  .. "that refuses an exact fit, a refused load that installed part of the bundle, a refusal that "
  .. "names the wrong reason, a refusal with no historical receipt, and a refused load that "
  .. "leaves the registry reported CURRENTLY over",
  chk(function()
    local src = X.generations(nil, true)
    local exact = X.total(src.g2)
    local function run(over)
      return X.fakeRun(over, function()
        local problems = {}
        X.loadEdge(problems, "loadBundle", {
          target = function() return X.fresh() end,
          run = function(api, reg)
            local ok, why = need(api, "loadBundle")(reg, src.g2)
            return ok == true, why
          end,
          exact = exact,
        })
        return problems
      end)
    end
    local function refusedThen(after)
      return function(real, reg, r, bundle)
        local ok, why = real.loadBundle(r, bundle)
        if ok ~= true then return after(real, reg, ok, why) end
        return ok, why
      end
    end
    return noProblems(auditAuditors({
      { name = "a sound store", expect = nil, run = run({}) },
      { name = "a budget setter that is ignored", expect = "a load one byte over the budget was ACCEPTED",
        run = run({ setAggregateBudget = function() return true end }) },
      { name = "an exclusive bound", expect = "a load that installs EXACTLY the budget was refused",
        run = run({ setAggregateBudget = function(real, reg, r, n) return real.setAggregateBudget(r, n - 1) end }) },
      { name = "a refused load that installed part of the bundle", expect = "it must be all or none",
        run = run({ loadBundle = refusedThen(function(real, reg, ok, why)
          real.notePermissionChange(reg, 1)
          return ok, why
        end) }) },
      { name = "a refusal naming the wrong reason", expect = "answered OTHER, not",
        run = run({ loadBundle = refusedThen(function() return nil, "OTHER" end) }) },
      { name = "a refusal with no receipt", expect = "left no historical receipt",
        run = run({ aggregateBudgetFault = function() return nil end }) },
      { name = "a refused load left currently over", expect = "the refused load left the registry currently over",
        run = run({ isOverAggregateBudget = function() return true end }) },
    }))
  end))

T.ok("2M-P2B-F8 CONTROL the WHOLE-OPERATION REFUSAL auditor passes a sound store and refuses each "
  .. "of ten unsound ones BY NAME: a refusal that moved the permission revision, a refusal that "
  .. "rewrote a record's bytes, an acceptance, the wrong reason, `false` instead of `nil` as the "
  .. "first answer, a lone `nil` with no reason, an unstable second answer, a g3 discovery that "
  .. "does not reopen migration, one that reopens it without holding the player's attention, and "
  .. "a plain refusal that reopens migration when it had no business to",
  chk(function()
    local G = X.generations(nil, false)
    local slot = X.slotNames(G.keys)[2]
    local g3 = X.mutate(G.g2, slot, function(rec) return toVersion(rec, "g3") end)
    local apiF, regF = X.fresh()
    populate(apiF, regF, 8, true)
    local first = X.ser(apiF, regF)
    -- the plain spec must NOT reopen migration; the g3 spec must.
    local specs = {
      { "a recovery with no committed generation", "recoverBundle", false, "NO_COMMITTED_GENERATION",
        function(api, reg) return need(api, "recoverBundle")(reg, first) end },
      { "a bundle carrying an unshipped g3 record", "loadBundle", true, "RECORD_VERSION:g3",
        function(api, reg) return need(api, "loadBundle")(reg, g3) end },
    }
    local function run(over, only)
      return X.fakeRun(over, function()
        local problems = {}
        for _, s in ipairs(specs) do
          if only == nil or only == s[2] then
            X.refuse(problems, s[1], { make = X.fresh, run = s[5], want = s[4], reopens = s[3] })
          end
        end
        return problems
      end)
    end
    -- wrap whichever operation the spec drives, so one override serves both specs
    local function both(after)
      local out = {}
      for _, name in ipairs({ "recoverBundle", "loadBundle" }) do
        out[name] = function(real, reg, r, bundle)
          local ok, why = real[name](r, bundle)
          if ok ~= true then return after(real, reg, ok, why) end
          return ok, why
        end
      end
      return out
    end
    return noProblems(auditAuditors({
      { name = "a sound store", expect = nil, run = run({}) },
      { name = "a refusal that moves the permission revision", expect = "CHANGED a store, the sidecar or the permission revision",
        run = run(both(function(real, reg, ok, why)
          real.notePermissionChange(reg, 1)
          return ok, why
        end)) },
      { name = "a refusal that rewrites a record", expect = "CHANGED the bytes of a record",
        run = run(both(function(real, reg, ok, why)
          real.setMembership(reg.stores[firstLayer()], 700, 700, 1)
          return ok, why
        end), "recoverBundle") },
      { name = "an acceptance", expect = "was ACCEPTED",
        run = run({ recoverBundle = function() return true, "CURRENT" end, loadBundle = function() return true end }) },
      { name = "the wrong reason", expect = "not NO_COMMITTED_GENERATION",
        run = run(both(function() return nil, "OTHER" end), "recoverBundle") },
      { name = "false as the first answer", expect = "as the first answer, not nil",
        run = run(both(function(real, reg, ok, why) return false, why end)) },
      { name = "a lone nil with no reason", expect = "refused without a reason",
        run = run(both(function() return nil end)) },
      { name = "an unstable second answer", expect = "a second identical call answered",
        run = run((function()
          local seen = {}
          local out = {}
          for _, name in ipairs({ "recoverBundle", "loadBundle" }) do
            out[name] = function(real, reg, r, bundle)
              local ok, why = real[name](r, bundle)
              if ok == true then return ok, why end
              if seen[name] then return nil, "SECOND_TIME_DIFFERENT" end
              seen[name] = true
              return ok, why
            end
          end
          return out
        end)()) },
      { name = "a g3 discovery that does not reopen migration", expect = "did not reopen migration",
        run = run({ migrationState = function() return { reopened = false, discovered = {} } end }, "loadBundle") },
      { name = "a reopen with no player-visible hold", expect = "did not hold the player's attention",
        run = run({ holdState = function() return { held = false, migration = false, rollback = false } end }, "loadBundle") },
      { name = "a plain refusal that reopens migration", expect = "reopened migration",
        run = run({ migrationState = function() return { reopened = true, discovered = { N = true } } end }, "recoverBundle") },
    }))
  end))

T.ok("2M-P2B-F9 CONTROL the PACKER auditors pass a sound packer and refuse each of fifteen unsound "
  .. "ones BY NAME. The binary64 auditor refuses a big-endian encoder, one that truncates to "
  .. "float32, one that accepts a NaN, a non-deterministic one, one that flushes subnormals to "
  .. "zero, a decoder that accepts a non-finite pattern and one that accepts nine bytes. The "
  .. "membership-width auditor refuses a store with an arbitrary 24-bit id cap, one whose reader "
  .. "truncates a wide id to 31 bits, and one whose sidecar bytes are not the reference bit "
  .. "stream. The tileBytes auditor refuses a value length off by one, a sidecar length off by "
  .. "one, an accepted count of zero, an accepted width of 54 and a wrongly named unknown kind",
  chk(function()
    local api = realApi()
    local enc, dec = need(api, "encodeDouble"), need(api, "decodeDouble")
    local tb = need(api, "tileBytes")
    local function dbl(e, d)
      -- forty samples, not the row's six hundred: these cases prove the auditor can SPEAK,
      -- and row E7 is what runs the full sweep against the real packer.
      return function() return X.auditDouble(e or enc, d or dec, 40) end
    end
    local function widthFake(over, w)
      return X.fakeRun(over, function()
        local problems = {}
        X.auditWidth(w, problems)
        return problems
      end)
    end
    local function tileFake(fake)
      return function() return X.auditTileBytes(fake, true) end
    end
    local flip = false
    return noProblems(auditAuditors({
      -- the binary64 encoder and decoder
      { name = "a sound packer", expect = nil, run = dbl() },
      { name = "a big-endian encoder", expect = "1.0: encoded 3ff0000000000000",
        run = dbl(function(x)
          local b, why = enc(x)
          if type(b) ~= "string" then return b, why end
          return b:reverse()
        end) },
      { name = "an encoder that truncates to float32", expect = "0.1: encoded",
        run = dbl(function(x)
          if type(x) ~= "number" then return enc(x) end
          if x ~= x or x == math.huge or x == -math.huge then return enc(x) end
          return REAL_PACK_LIB.pack("<d", (REAL_PACK_LIB.unpack("<f", REAL_PACK_LIB.pack("<f", x))))
        end) },
      { name = "an encoder that accepts a NaN", expect = "NaN: was ACCEPTED",
        run = dbl(function(x)
          if type(x) == "number" and x ~= x then return REAL_PACK_LIB.pack("<d", x) end
          return enc(x)
        end) },
      { name = "a non-deterministic encoder", expect = "two encodings of one number differ",
        run = dbl(function(x)
          local b, why = enc(x)
          if type(b) ~= "string" then return b, why end
          flip = not flip
          if flip then return b end
          return b:sub(1, 7) .. string.char((b:byte(8) + 1) % 256)
        end) },
      { name = "an encoder that flushes subnormals to zero", expect = "the smallest subnormal: encoded",
        run = dbl(function(x)
          if type(x) == "number" and x ~= 0 and x == x and x > -2 ^ -1022 and x < 2 ^ -1022 then
            return string.rep(string.char(0), 8)
          end
          return enc(x)
        end) },
      { name = "a decoder that accepts a NaN pattern", expect = "decoding the non-finite pattern 000000000000f87f: was ACCEPTED",
        run = dbl(nil, function(b)
          if b == X.unhex("000000000000f87f") then return 0 / 0 end
          return dec(b)
        end) },
      { name = "a decoder that accepts nine bytes", expect = "decoding 9 bytes: was ACCEPTED",
        run = dbl(nil, function(b)
          if type(b) == "string" and #b == 9 then return 1 end
          return dec(b)
        end) },
      -- the membership width packer, through the store
      { name = "an arbitrary 24-bit id cap at width 25", expect = "was refused: FIELD_ID_RANGE",
        run = widthFake({ setMembership = function(real, reg, store, gx, gz, id)
          if type(id) == "number" and id >= 2 ^ 24 then return false, "FIELD_ID_RANGE" end
          return real.setMembership(store, gx, gz, id)
        end }, 25) },
      { name = "an arbitrary 24-bit id cap at width 53", expect = "was refused: FIELD_ID_RANGE",
        run = widthFake({ setMembership = function(real, reg, store, gx, gz, id)
          if type(id) == "number" and id >= 2 ^ 24 then return false, "FIELD_ID_RANGE" end
          return real.setMembership(store, gx, gz, id)
        end }, 53) },
      { name = "a reader that truncates a wide id to 31 bits", expect = "cell 3,2 reads",
        run = widthFake({ membershipOf = function(real, reg, store, gx, gz)
          local v = real.membershipOf(store, gx, gz)
          if type(v) ~= "number" then return v end
          return v % 2 ^ 31
        end }, 53) },
      { name = "a sidecar whose bytes are not the reference stream", expect = "the sidecar body is not the reference stream",
        run = widthFake({ serialiseMembership = function(real, reg, r)
          local rec = real.serialiseMembership(r)
          local parts = splitRecord(rec)
          local label, digits = parts.body:match("^(O%-?%d+,%-?%d+:)([A-Za-z0-9+/]+);$")
          if label == nil then return rec end
          return X.withBody(rec, label .. digits:reverse() .. ";", nil)
        end }, 53) },
      -- tileBytes
      { name = "a sound tileBytes", expect = nil, run = tileFake(tb) },
      { name = "a value tile length off by one", expect = "entries measures",
        run = tileFake(function(kind, ...)
          local n, why = tb(kind, ...)
          if kind == "value" and type(n) == "number" then return n + 1 end
          return n, why
        end) },
      { name = "a sidecar tile length off by one", expect = "sidecar tile",
        run = tileFake(function(kind, ...)
          local n, why = tb(kind, ...)
          if kind == "membership" and type(n) == "number" then return n + 1 end
          return n, why
        end) },
      { name = "an accepted count of zero", expect = "a count of 0 answered",
        run = tileFake(function(kind, tx, tz, count, w)
          if kind == "value" and count == 0 then return 7 end
          return tb(kind, tx, tz, count, w)
        end) },
      { name = "an accepted width of 54", expect = "a width of 54 answered",
        run = tileFake(function(kind, tx, tz, count, w)
          if kind == "membership" and w == 54 then return 9216 end
          return tb(kind, tx, tz, count, w)
        end) },
      { name = "a wrongly named unknown kind", expect = "an unknown kind answered",
        run = tileFake(function(kind, tx, tz, count, w)
          if kind ~= "value" and kind ~= "membership" then return nil, "TILE_ARGS" end
          return tb(kind, tx, tz, count, w)
        end) },
    }))
  end))

T.ok("2M-P2B-F10 CONTROL the RESULT-SHAPE, HOLD and PACK-STUB auditors pass a sound store and "
  .. "refuse each of nine unsound ones BY NAME. The stub auditor refuses a pack call that was "
  .. "made, a real pack function put back in place of a stub, and a stub that does not raise. The "
  .. "shape auditor refuses loadRecord answering `true` instead of the store, loadBundle answering "
  .. "the registry table instead of `true`, a refusal spelled `false` and a reason, a lone `nil` "
  .. "refusal, and a raise where a refusal was due. The hold auditor refuses a persisted hold "
  .. "dropped by a save and reload, an acknowledgement of a hold that is not there, and a refused "
  .. "load that clears a hold it never set",
  chk(function()
    local stubs = { pack = string.pack, unpack = string.unpack, packsize = string.packsize }
    local function stubFake(apply, undo)
      return function()
        local ok, res = pcall(function()
          apply()
          return X.auditPackStubs()
        end)
        pcall(undo)
        if not ok then return { "RAISED: " .. tostring(res) } end
        return res
      end
    end
    local function n1(over, only)
      return X.fakeRun(over, function() return X.auditN1(only) end)
    end
    local function n2(over)
      return X.fakeRun(over, function() return X.auditN2() end)
    end
    return noProblems(auditAuditors({
      -- the pack stubs
      { name = "sound stubs", expect = nil, run = stubFake(function() end, function() end) },
      { name = "a pack call that was made", expect = "called 1 pack function(s)",
        run = stubFake(function() PACK_ATTEMPTS[#PACK_ATTEMPTS + 1] = "pack" end,
          function() PACK_ATTEMPTS[#PACK_ATTEMPTS] = nil end) },
      { name = "the real string.pack put back", expect = "string.pack is the REAL function again",
        run = stubFake(function() string.pack = REAL_PACK_LIB.pack end,
          function() string.pack = stubs.pack end) },
      { name = "a stub that does not raise", expect = "the stub for string.unpack did not raise",
        run = stubFake(function() string.unpack = function() return 1 end end,
          function() string.unpack = stubs.unpack end) },
      -- the result shapes
      { name = "sound result shapes", expect = nil, run = n1({}) },
      { name = "loadRecord answering true", expect = "not 1:store",
        run = n1({ loadRecord = function(real, reg, r, slot, blob)
          local s, why = real.loadRecord(r, slot, blob)
          if s == nil then return s, why end
          return true
        end }, "loadRecord of a member of the live generation") },
      { name = "loadBundle answering the registry", expect = "not 1:true",
        run = n1({ loadBundle = function(real, reg, r, bundle)
          local ok, why = real.loadBundle(r, bundle)
          if ok ~= true then return ok, why end
          return r
        end }, "loadBundle of a valid bundle") },
      { name = "a refusal spelled false and a reason", expect = "answered 2:false,string",
        run = n1({ loadBundle = function(real, reg, r, bundle)
          local ok, why = real.loadBundle(r, bundle)
          if ok == true then return ok end
          return false, why
        end }, "loadBundle with no bundle") },
      { name = "a lone nil refusal", expect = "answered 1:nil,",
        run = n1({ loadBundle = function(real, reg, r, bundle)
          local ok, why = real.loadBundle(r, bundle)
          if ok == true then return ok end
          return nil
        end }, "loadBundle of a string") },
      { name = "a raise where a refusal was due", expect = "RAISED",
        run = n1({ loadBundle = function(real, reg, r, bundle)
          if r == nil then error("no registry", 0) end
          return real.loadBundle(r, bundle)
        end }, "loadBundle with no registry") },
      -- the persisted hold
      { name = "a sound hold", expect = nil, run = n2({}) },
      { name = "a hold dropped by a save and a reload", expect = "after saving and reloading a rollback hold",
        run = n2({ serialiseBundle = function(real, reg, r)
          local b = real.serialiseBundle(r)
          return { membership = withField(b.membership, "hd", "0"), layers = b.layers }
        end }) },
      { name = "an acknowledgement of a hold that is not there", expect = "that is not there answered",
        run = n2({ acknowledgeHold = function(real, reg, r, kind)
          local ok, why = real.acknowledgeHold(r, kind)
          if ok == true then return ok end
          if why == "NO_HOLD" then return true end
          return ok, why
        end }) },
      { name = "a refused load that clears a hold", expect = "after a refused g3 load on a registry that already held a rollback",
        run = n2({ loadBundle = function(real, reg, r, bundle)
          local ok, why = real.loadBundle(r, bundle)
          if ok ~= true and real.holdState(r).rollback == true then real.acknowledgeHold(r, "rollback") end
          return ok, why
        end }) },
    }))
  end))

-- =========================================================================================
-- E6. The whole bar ran with string.pack, string.unpack and string.packsize UNAVAILABLE
-- =========================================================================================
-- This row is ordered LAST in the file. Every store row above ran under the raising stubs from the
-- top of this file, so a store that leaned on them either failed its row with the stub's named
-- error or, if it hid the error, left a count here. Both are caught. Not caught here, and
-- covered by the Node gate's source scan: a store that captured string.pack in a local at LOAD
-- time, because the store module loads before this file's stubs.
--
-- The checks live in X.auditPackStubs so row F10 can run the SAME code against a pack call that
-- was made, a real function put back in place of a stub, and a stub that does not raise. A clean
-- answer here therefore means the three conditions were tested, not that the auditor is inert.
T.ok("2M-P2B-E6 NAMED: the bar ran with string.pack, string.unpack and string.packsize UNAVAILABLE. "
  .. "The three are still the bar's raising stubs (the store did not put the real ones back), "
  .. "NOT ONE call to any of them was made by the store across every row of this file, and the "
  .. "stubs still raise their named Lua 5.1 error and still count when called",
  chk(function() return noProblems(X.auditPackStubs()) end))

T.ok("2M-P2B-BUDGET-REVISION-COMPARATOR: only the exact top-level revision is exempt; an unexpected revision or deliberately corrupted authored value is detected", chk(function()
  local api, _, reg = newReg(2048)
  local layer = firstLayer()
  local store = reg.stores[layer]
  if api.setMembership(store, 4, 5, 7) ~= true or api.set(store, 4, 5, valueIn(layer, 0.4), 7) ~= true then
    error("fixture: authored control unavailable", 0)
  end
  local frozen, revisions = budgetRegState(api, reg), budgetRevisions(reg)
  store.valueRevision = store.valueRevision + 1
  if budgetRegState(api, reg) ~= frozen then error("allowed revision changed authored comparison", 0) end
  local problems = {}
  checkBudgetRevisions(reg, revisions, layer, 1, problems, "correct")
  if #problems ~= 0 then error("correct revision not accepted", 0) end
  store.valueRevision = store.valueRevision + 1
  checkBudgetRevisions(reg, revisions, layer, 1, problems, "mutant")
  if #problems == 0 then error("unexpected revision was not detected", 0) end
  local _, tile = next(store.tiles)
  local valueKey, old = next(tile.values)
  tile.values[valueKey] = old + 1
  if budgetRegState(api, reg) == frozen then error("partial authored write was not detected", 0) end
  tile.values[valueKey] = old
  if budgetRegState(api, reg) ~= frozen then error("corruption control did not restore authored state", 0) end
  return true
end))
