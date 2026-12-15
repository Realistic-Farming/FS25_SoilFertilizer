-- 2 m Phase 2, slice A: the AUTHORITY DISPOSITION gate.
-- (RF-SOIL-2M-PHASE2-CONSUMER-MIGRATION, strengthened per
-- RF-SOIL-2M-P2A-BOUNDARY-REVIEW-20261128-BRIAN and
-- RF-SOIL-2M-P2A-GEORGE-ADDENDUM-20261128-BRIAN.)
--
-- Phase 2 step 1 requires "a machine-readable disposition row for each of the 20 SoilValueMaps
-- layers and for zoneData, coverage/claim records, CD15, field scalars and native
-- weed/fruit/spray/lime maps". An inventory that is merely a document rots the day a layer is
-- added; this gate checks the inventory against the REAL registry, so it cannot drift from the
-- code it describes and it FAILS while any layer lacks a row.
--
-- The inventory module is src/config/AuthorityDisposition.lua, created for slice P2-A and now
-- ON this bar's load line. It was deliberately absent while the gate was red: a --!load of a
-- missing file aborts the whole bar, which is the vacuous-red trap, so the rows below read the
-- global presence-safely instead and absence was a named FAIL rather than a clean zero. They
-- still read it presence-safely, so deleting the module reddens this gate by name instead of
-- aborting it.
--
-- Retirement is EXERCISED, not read as prose, and not only for excluded rows: a derived-view row
-- that keeps a display role, zoneData above all, must still name its retired DECISION entry
-- points. TIMING, per RF-SOIL-2M-P2A-RETIREMENT-TIMING-HOLD: old decision paths stay LIVE until
-- the D+E activation cutover, so demanding absence at P2-A would contradict the barrier. Each
-- retirement therefore carries a PHASE. "at-cutover" is what P2-A greens with: the named old
-- entry must still RESOLVE (a decorative, made-up name fails exactly here), the live sibling
-- must resolve, and a cutoverGate id must queue the absence proof for the C-D-E cutover gate.
-- "done" is what the cutover commit flips rows to: the entry must then be GONE. Premature
-- absence under "at-cutover" fails too, because a path gone before the barrier allowed it is
-- its own defect. A holder missing from this bar's load line is named as SETUP, never confused
-- with retirement state. Retirements are DUAL, per George's temporal ruling: kind "method" for
-- real named entry points, exercised here against the loaded modules; kind "inline" for the
-- field.zoneData-style accesses no table-member check can see, each carrying the pattern and
-- scope that tools/test/p2a-retirement-gate.mjs (a Node source gate, lint.mjs precedent)
-- verifies, with behavioral controls owed at the cutover. In-bar text searching stays excluded
-- by this harness's own standing ruling (rsf_f187_gypsum_identity_test.lua:12: fengari has no
-- io.open); that exclusion is exactly why the inline half lives in Node.
--!load: tools/test/lua/SF-995-engine_model.lua, src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/maps/SoilValueMaps.lua, src/config/AuthorityDisposition.lua

-- T.ok takes a BOOLEAN. A row written as T.ok(name, function() ... end) hands it a function
-- VALUE, which is truthy, so the row passes without ever running its body. chk runs the body and
-- turns a raise into a FAIL carrying the error text, so a missing module fails the row rather
-- than aborting the bar and reporting a clean 0 failed.
local function chk(fn)
  local ok, res = pcall(fn)
  if not ok then return nil, "raised: " .. tostring(res) end
  return res == true, "returned " .. tostring(res)
end

-- ── the closed vocabularies the contract's eight fields must come from ───────────────────────
local KINDS         = { layer = true, zone = true, record = true, scalar = true, ["native-map"] = true }
local DISPOSITIONS  = { ["fine-authority"] = true, ["derived-view"] = true,
                        ["native-authority"] = true, excluded = true }
local INTERPOLATION = { linear = true, categorical = true }
local MP_VISIBILITY = { synced = true, ["server-only"] = true, ["derived-client"] = true }
local SAVELOAD      = { persisted = true, ["rebuilt-not-persisted"] = true, ["native-save"] = true,
                        ["not-persisted"] = true }

-- The non-layer authorities step 1 names, each with the kind its row MUST declare. A present row
-- of the wrong kind is a wrong inventory, not a satisfied requirement.
local REQUIRED_NON_LAYER = {
  zoneData = "zone", coverageClaims = "record", cd15 = "record", fieldScalars = "scalar",
  nativeWeedMap = "native-map", nativeFruitMap = "native-map",
  nativeSprayMap = "native-map", nativeLimeMap = "native-map",
}

-- Categorical and packed values must never be interpolated (step 1: "without interpolating
-- them"). SIX, not five, per George's addendum: organicStatus, the growth credit/block pair
-- bytes and groundMembership are states, fruit indices or memberships, and growthCreditDays is a
-- PACKED byte whose high bit is a witness. Linear interpolation between two packed values can
-- fabricate a witness that was never set, or erase one that was, so the fence covers it.
local MUST_BE_CATEGORICAL = {
  organicStatus = true, growthCreditDays = true, growthCreditFruit = true,
  growthBlockState = true, growthBlockFruit = true, groundMembership = true,
}

local RETIREMENT_PHASES = { ["at-cutover"] = true, done = true }

-- Rows that must declare at least one exercised retirement even when their disposition is not
-- excluded: each keeps a RETAINED role while a COARSE DECISION it currently feeds retires.
-- zoneData keeps its legacy display role (contract step 4; George's addendum point 2).
-- fieldScalars keeps the field aggregates that display, save/load and field-average yield and
-- economics still need, while the pest and disease scalar DECISION fallback retires; the
-- retained aggregate role is not itself retired, which is why the row is derived-view and not
-- excluded (George's 6d592eb0 ruling, item 5).
-- coverageClaims keeps Pass% and the session ledger while the coarse overlap DECISION read
-- retires (item 4). Listing them here makes the retirement REQUIRED, so a later edit cannot
-- quietly drop the queue entry and leave the row looking complete.
local MUST_DECLARE_RETIREMENTS = { zoneData = true, fieldScalars = true, coverageClaims = true }

-- The P2-B carrier rule, named here so it is testable BEFORE P2-B exists: exactly the rows the
-- inventory's own predicate selects may move to the new SoilFineGrid store.
local CARRIER_MUST_BE_EXCLUDED = { zoneData = true, coverageClaims = true, cd15 = true,
  fieldScalars = true, nativeWeedMap = true, nativeFruitMap = true, nativeSprayMap = true,
  nativeLimeMap = true }

-- ── the auditor every row shares ──────────────────────────────────────────────────────────────
-- Returns (okBoolean, problems) where problems is a list of named violations. One function, so
-- the malformed-inventory controls below exercise the SAME checks the real rows rely on.
-- Explicit source-ref schema, shared with the Node gate: the FILE is everything up to the
-- first ".lua" and the ENTRY is what follows the colon after it, so file.lua:Holder:method
-- parses as entry "Holder:method", never by last-colon guessing. The file must be a normalized
-- repo-relative path: forward slashes only, no leading slash, no drive letter, no backslash.
local function splitRefParts(s)
  if type(s) ~= "string" then return nil end
  if s:find("^/") or s:find("^%a:") or s:find("\\", 1, true) then return nil end
  local file, entry = s:match("^([%w_][%w_%-%./]-%.lua):(.+)$")
  if not file then return nil end
  -- no ".", ".." or empty path component: a ref must never traverse outside the repo
  local wrapped = "/" .. file .. "/"
  if wrapped:find("//", 1, true) or wrapped:find("/%./") or wrapped:find("/%.%./") then
    return nil
  end
  return file, entry
end

local function inFlow(row, ref)
  for _, side in ipairs({ "writers", "readers" }) do
    if type(row[side]) == "table" then
      for _, r in ipairs(row[side]) do
        if r == ref then return true end
      end
    end
  end
  return false
end

local function auditInventory(inv, defs)
  local problems = {}
  local function bad(fmt, ...) problems[#problems + 1] = string.format(fmt, ...) end

  if type(inv) ~= "table" or type(inv.rows) ~= "table" then
    bad("no inventory: AuthorityDisposition.rows is %s", type(inv) == "table" and type(inv.rows) or type(inv))
    return false, problems
  end

  -- ipairs stops at the first hole, so a sparse rows array would HIDE every later row from this
  -- audit, duplicates and unknown layers included. Refuse the shape before trusting the walk.
  local numericKeys, highest = 0, 0
  for k in pairs(inv.rows) do
    if type(k) ~= "number" or k ~= math.floor(k) or k < 1 then
      bad("rows carries a non-positive-integer key %s; the audit walks 1..n only", tostring(k))
    else
      numericKeys = numericKeys + 1
      if k > highest then highest = k end
    end
  end
  if highest ~= numericKeys then
    bad("rows is sparse: %d integer keys but the highest is %d, so a hole hides every row after it",
      numericKeys, highest)
  end

  local byName = {}
  for i, row in ipairs(inv.rows) do
    if type(row) ~= "table" or type(row.name) ~= "string" then
      bad("row %d has no string name", i)
    elseif byName[row.name] then
      bad("row %q appears twice", row.name)
    else
      byName[row.name] = row
    end
  end

  -- completeness, both directions, against the REAL registry
  local defByKey = {}
  for _, def in ipairs(defs) do
    defByKey[def.key] = def
    if byName[def.key] == nil then bad("layer %q has no disposition row", def.key) end
  end
  for name, row in pairs(byName) do
    if row.kind == "layer" and defByKey[name] == nil then
      bad("row %q claims to be a layer that LAYER_DEFS does not define", name)
    end
  end
  for name, expectedKind in pairs(REQUIRED_NON_LAYER) do
    local row = byName[name]
    if row == nil then
      bad("required non-layer authority %q has no row", name)
    elseif row.kind ~= expectedKind then
      bad("required non-layer authority %q must be kind %q, not %s", name, expectedKind, tostring(row.kind))
    end
  end

  -- every retirement needs a UNIQUE STABLE ID: the Node gate enumerates the RUNTIME set and
  -- reconciles its verified ids against these, refusing missing, extra and duplicate ids by
  -- name, so the two halves of the proof can never drift apart silently
  local retirementIds = {}

  -- the eight contract fields, each from its vocabulary; writers and readers are CODE-FORM
  -- source references (file.lua:entryPoint), never free text, so a row cannot be greened with
  -- placeholder prose. An entry that genuinely cannot be resolved yet must say so as a labelled
  -- hold ("UNRESOLVED: <why>"), never as filler.
  for name, row in pairs(byName) do
    if not KINDS[row.kind] then bad("%q kind=%s is not in the vocabulary", name, tostring(row.kind)) end
    if type(row.grain) ~= "string" or row.grain == "" then bad("%q has no grain", name) end
    for _, side in ipairs({ "writers", "readers" }) do
      local list = row[side]
      if type(list) ~= "table" or #list == 0 then
        bad("%q names no %s", name, side)
      else
        for _, ref in ipairs(list) do
          if type(ref) ~= "string"
            or not (ref:find("%.lua:") or ref:find("^UNRESOLVED: ")) then
            bad("%q %s entry %s is not a source reference (file.lua:entryPoint) or a labelled UNRESOLVED hold",
              name, side, tostring(ref))
          end
        end
      end
    end
    if type(row.reset) ~= "string" or row.reset == "" then bad("%q has no reset rule", name) end
    if not SAVELOAD[row.saveLoad] then bad("%q saveLoad=%s is not in the vocabulary", name, tostring(row.saveLoad)) end
    if not MP_VISIBILITY[row.mpVisibility] then bad("%q mpVisibility=%s is not in the vocabulary", name, tostring(row.mpVisibility)) end
    if not DISPOSITIONS[row.disposition] then bad("%q disposition=%s is not in the vocabulary", name, tostring(row.disposition)) end
    if not INTERPOLATION[row.interpolation] then bad("%q interpolation=%s is not in the vocabulary", name, tostring(row.interpolation)) end

    -- structured, exercisable retirements: required for every excluded row, and for the rows
    -- that keep a derived role while their old decision entries must be gone (zoneData)
    local needsRetirements = row.disposition == "excluded" or MUST_DECLARE_RETIREMENTS[name]
    local list = row.retirements
    if needsRetirements and (type(list) ~= "table" or #list == 0) then
      bad("%q requires executable retirement evidence {holder, retired, live} and names none", name)
    end
    if type(list) == "table" then
      -- DENSE 1..n or refused: ipairs stops at a hole, and a hole hides every later retirement
      -- from this walk, from the exerciser and from the Node gate's enumeration alike
      local keys, highest = 0, 0
      for k in pairs(list) do
        if type(k) ~= "number" or k ~= math.floor(k) or k < 1 then keys = -1 break end
        keys = keys + 1
        if k > highest then highest = k end
      end
      if keys < 0 or highest ~= keys then
        bad("%q retirements list is sparse or keyed off the integer line; a hole hides every later retirement from ipairs", name)
      end
      for j, ev in ipairs(list) do
        if type(ev) ~= "table" then
          bad("%q retirement %d is decorative, not executable", name, j)
        elseif ev.kind == "method"
          and (type(ev.holder) ~= "string" or type(ev.retired) ~= "string"
               or type(ev.live) ~= "string") then
          bad("%q method retirement %d is decorative, not executable {holder, retired, live, phase}", name, j)
        elseif ev.kind == "inline"
          and (type(ev.access) ~= "string" or ev.access == ""
               or type(ev.scope) ~= "string" or ev.scope == "") then
          bad("%q inline retirement %d names no access and scope for the Node source gate", name, j)
        elseif type(ev.id) ~= "string" or ev.id == "" then
          bad("%q retirement %d carries no stable id for the Node reconciliation", name, j)
        elseif retirementIds[ev.id] then
          bad("%q retirement %d duplicates id %q", name, j, ev.id)
        elseif ev.kind == "method" and not (splitRefParts(ev.ref)) then
          bad("%q retirement %d ref %s is not a normalized repo-relative file.lua:entryPoint",
            name, j, tostring(ev.ref))
        elseif ev.kind == "inline" and not (splitRefParts(ev.scope)) then
          bad("%q retirement %d scope %s is not a normalized repo-relative file.lua:entryPoint",
            name, j, tostring(ev.scope))
        elseif ev.kind == "inline" and not inFlow(row, ev.scope) then
          -- an inline retirement must also cite ITS OWN row's declared flow, so the Node source
          -- gate can never be pointed at a function no declared writer or reader owns
          bad("%q retirement %d inline scope %s is not among the row's declared writers or readers",
            name, j, tostring(ev.scope))
        elseif ev.kind == "method" and not (function()
            retirementIds[ev.id] = true
            -- a method retirement must cite ITS OWN row's declared flow: ref must be one of the
            -- row's writers or readers, so holder.retired cannot point at an unrelated loaded
            -- member while citing a source home nobody declared
            return inFlow(row, ev.ref)
          end)() then
          bad("%q retirement %d ref %s is not among the row's declared writers or readers",
            name, j, tostring(ev.ref))
        elseif ev.kind == "method" and not (function()
            -- and the ref must IDENTIFY holder.retired itself, not merely some function in the
            -- flow: under the explicit schema its entry part is the retired function's own
            -- definition name, dot or colon form
            local _, entry = splitRefParts(ev.ref)
            return entry == tostring(ev.holder) .. "." .. tostring(ev.retired)
                or entry == tostring(ev.holder) .. ":" .. tostring(ev.retired)
          end)() then
          bad("%q retirement %d ref %s does not identify %s.%s",
            name, j, tostring(ev.ref), tostring(ev.holder), tostring(ev.retired))
        elseif ev.kind ~= "method" and ev.kind ~= "inline" then
          bad("%q retirement %d kind=%s is not in the vocabulary", name, j, tostring(ev.kind))
        elseif not RETIREMENT_PHASES[ev.phase] then
          bad("%q retirement %d phase=%s is not in the vocabulary", name, j, tostring(ev.phase))
        elseif ev.phase == "at-cutover"
          and (type(ev.cutoverGate) ~= "string" or ev.cutoverGate == "") then
          bad("%q retirement %d is queued for no cutover gate", name, j)
        else
          retirementIds[ev.id] = true
        end
      end
    end
  end

  -- consistency DERIVED FROM CODE, never hand-asserted: the registry's own flags rule
  for _, def in ipairs(defs) do
    local row = byName[def.key]
    if row then
      if def.serverOnly and row.mpVisibility ~= "server-only" then
        bad("%q is serverOnly in LAYER_DEFS but %s in the inventory", def.key, tostring(row.mpVisibility))
      end
      if not def.serverOnly and row.mpVisibility == "server-only" then
        bad("%q is not serverOnly in LAYER_DEFS but server-only in the inventory", def.key)
      end
      if def.ephemeral and row.saveLoad ~= "rebuilt-not-persisted" then
        bad("%q is ephemeral in LAYER_DEFS but saveLoad=%s", def.key, tostring(row.saveLoad))
      end
      if MUST_BE_CATEGORICAL[def.key] and row.interpolation ~= "categorical" then
        bad("%q is categorical by construction but marked %s", def.key, tostring(row.interpolation))
      end
    end
  end

  return #problems == 0, problems
end

-- Exercise one retirement, phase-aware. The holder must be on the bench (a missing holder is
-- SETUP, named as such, so it can never masquerade as retirement state); the live sibling must
-- resolve so two absences can never agree their way to green. Then the phase decides:
-- at-cutover demands the old entry STILL LIVE (a decorative name fails because it resolves to
-- nothing; a prematurely deleted path fails because the barrier did not allow it yet) and done
-- demands it GONE.
local function exerciseRetirement(ev)
  local holder = _G[ev.holder]
  if type(holder) ~= "table" then
    return false, "setup: holder " .. ev.holder .. " is not on this bar's load line, so no retirement state is provable"
  end
  if holder[ev.live] == nil then
    return false, ev.holder .. "." .. ev.live .. " (the live sibling) does not resolve, so absence here proves nothing"
  end
  if ev.phase == "at-cutover" then
    if holder[ev.retired] == nil then
      return false, ev.holder .. "." .. ev.retired .. " is already absent before the D+E cutover: retired early without the barrier, or a decorative name"
    end
    return true
  end
  if holder[ev.retired] ~= nil then
    return false, ev.holder .. "." .. ev.retired .. " is still callable; the path is not retired"
  end
  return true
end

local function firstProblems(problems, n)
  local out = {}
  for i = 1, math.min(n, #problems) do out[i] = problems[i] end
  return table.concat(out, " | ")
end

-- ── the rows ──────────────────────────────────────────────────────────────────────────────────
local defs = SoilValueMaps and SoilValueMaps.LAYER_DEFS

T.ok("2M-P2A0 CONTROL [reached] the REAL registry is on the bench: SoilValueMaps.LAYER_DEFS has "
  .. "at least the 20 keyed entries the contract counts, with the serverOnly and ephemeral flags "
  .. "readable and all six fenced categorical keys present, so every row below measures the code "
  .. "and not a copy of it", chk(function()
    if type(defs) ~= "table" or #defs < 20 then return false end
    local serverOnly, ephemeral, fenced = 0, 0, 0
    for _, def in ipairs(defs) do
      if type(def.key) ~= "string" or def.key == "" then return false end
      if def.serverOnly then serverOnly = serverOnly + 1 end
      if def.ephemeral then ephemeral = ephemeral + 1 end
      if MUST_BE_CATEGORICAL[def.key] then fenced = fenced + 1 end
    end
    return serverOnly >= 8 and ephemeral >= 1 and fenced == 6
  end))

T.ok("2M-P2A1 NAMED: the machine-readable inventory EXISTS. src/config/AuthorityDisposition.lua "
  .. "defines AuthorityDisposition.rows and this bar loads it (RED until slice A lands)", chk(function()
    return type(AuthorityDisposition) == "table" and type(AuthorityDisposition.rows) == "table"
  end))

T.ok("2M-P2A2 NAMED: the inventory is COMPLETE and WALKABLE: every LAYER_DEFS key has exactly "
  .. "one row, no row claims a layer the registry does not define, and the rows array has no "
  .. "hole or stray key that would hide later rows from the audit", chk(function()
    local _, problems = auditInventory(AuthorityDisposition, defs)
    for _, p in ipairs(problems) do
      if p:find("disposition row", 1, true) or p:find("does not define", 1, true)
        or p:find("appears twice", 1, true) or p:find("sparse", 1, true)
        or p:find("integer key", 1, true) or p:find("no inventory", 1, true) then
        error(firstProblems(problems, 4), 0)
      end
    end
    return true
  end))

T.ok("2M-P2A3 NAMED: every row carries the contract's eight fields, each from its closed "
  .. "vocabulary, writers and readers as code-form source references (or labelled UNRESOLVED "
  .. "holds, never filler) and every required retirement structured as executable "
  .. "{holder, retired, live}", chk(function()
    local _, problems = auditInventory(AuthorityDisposition, defs)
    for _, p in ipairs(problems) do
      if p:find("vocabulary", 1, true) or p:find("has no", 1, true) or p:find("names no", 1, true)
        or p:find("source reference", 1, true) or p:find("retirement", 1, true)
        or p:find("no inventory", 1, true) then
        error(firstProblems(problems, 4), 0)
      end
    end
    return true
  end))

T.ok("2M-P2A4 NAMED: the non-layer authorities each have their own row OF THE EXPECTED KIND: "
  .. "zoneData a zone, coverageClaims and cd15 records, fieldScalars a scalar, and the four "
  .. "native maps native-map. A present row of the wrong kind fails here", chk(function()
    local _, problems = auditInventory(AuthorityDisposition, defs)
    for _, p in ipairs(problems) do
      if p:find("non%-layer") or p:find("no inventory", 1, true) then
        error(firstProblems(problems, 4), 0)
      end
    end
    return true
  end))

T.ok("2M-P2A5 NAMED: MP visibility is DERIVED from the registry, not hand-asserted: a serverOnly "
  .. "layer is server-only in the inventory and nothing else is", chk(function()
    local _, problems = auditInventory(AuthorityDisposition, defs)
    for _, p in ipairs(problems) do
      if p:find("serverOnly", 1, true) or p:find("no inventory", 1, true) then
        error(firstProblems(problems, 4), 0)
      end
    end
    return true
  end))

T.ok("2M-P2A6 NAMED: the ephemeral layer is recorded as rebuilt, never persisted, matching its "
  .. "own LAYER_DEFS flag", chk(function()
    local _, problems = auditInventory(AuthorityDisposition, defs)
    for _, p in ipairs(problems) do
      if p:find("ephemeral", 1, true) or p:find("no inventory", 1, true) then
        error(firstProblems(problems, 4), 0)
      end
    end
    return true
  end))

T.ok("2M-P2A7 NAMED: all SIX categorical and packed layers are marked categorical, "
  .. "growthCreditDays included, whose high bit is a witness that interpolation can fabricate or "
  .. "erase, so no later consumer can justify averaging any of them between cells", chk(function()
    local _, problems = auditInventory(AuthorityDisposition, defs)
    for _, p in ipairs(problems) do
      if p:find("categorical", 1, true) or p:find("no inventory", 1, true) then
        error(firstProblems(problems, 4), 0)
      end
    end
    return true
  end))

T.ok("2M-P2A9 NAMED: every declared retirement is EXERCISED, not read, in its declared PHASE. "
  .. "At P2-A the zoneData decision entries are at-cutover: the named old path must still "
  .. "RESOLVE (so a decorative name fails), the live sibling must resolve, and each carries the "
  .. "cutover gate id that queues its absence proof for the C-D-E cutover. A done-phase row "
  .. "must already be gone. A holder missing from the load line fails as SETUP, by name", chk(function()
    if type(AuthorityDisposition) ~= "table" or type(AuthorityDisposition.rows) ~= "table" then
      error("no inventory to exercise", 0)
    end
    local exercised, zoneDataQueued = 0, 0
    for _, row in ipairs(AuthorityDisposition.rows) do
      if type(row) == "table" and type(row.retirements) == "table" then
        local keys, highest = 0, 0
        for k in pairs(row.retirements) do
          if type(k) ~= "number" or k ~= math.floor(k) or k < 1 then keys = -1 break end
          keys = keys + 1
          if k > highest then highest = k end
        end
        if keys < 0 or highest ~= keys then
          error(tostring(row.name) .. ": retirements list is sparse; refusing to exercise a truncated view", 0)
        end
        for _, ev in ipairs(row.retirements) do
          if ev.kind == "method" then
            local ok, why = exerciseRetirement(ev)
            if not ok then error(tostring(row.name) .. ": " .. why, 0) end
            exercised = exercised + 1
          elseif ev.kind == "inline" then
            -- inline field accesses are invisible to a loaded-module check; the Node source
            -- gate tools/test/p2a-retirement-gate.mjs owns these, and the auditor has already
            -- required their access and scope, bound to the row's own declared flow
            exercised = exercised + 1
          end
          if row.name == "zoneData" and ev.phase == "at-cutover"
            and type(ev.cutoverGate) == "string" and ev.cutoverGate ~= "" then
            zoneDataQueued = zoneDataQueued + 1
          end
        end
      end
    end
    -- zoneData must have at least one old decision entry proven LIVE and QUEUED for the cutover;
    -- proving it absent now would contradict the activation barrier, not satisfy it
    return exercised >= 1 and zoneDataQueued >= 1
  end))

T.ok("2M-P2A10 NAMED: the P2-B CARRIER rule is explicit and testable BEFORE P2-B. The "
  .. "inventory's own getsFineGridStore predicate selects EXACTLY the 20 registry layers for the "
  .. "new SoilFineGrid store and excludes every non-layer authority, cd15 above all: cd15 is a "
  .. "fine per-cell authority in its own right, so a rule keyed on disposition alone would sweep "
  .. "it in, and keying on kind as well is what keeps it in its own server store with no new "
  .. "disposition value invented", chk(function()
    if type(AuthorityDisposition) ~= "table" or type(AuthorityDisposition.rows) ~= "table" then
      error("no inventory", 0)
    end
    if type(AuthorityDisposition.getsFineGridStore) ~= "function" then
      error("the inventory declares no getsFineGridStore carrier predicate", 0)
    end
    local selected, byName = {}, {}
    for _, row in ipairs(AuthorityDisposition.rows) do
      byName[row.name] = row
      if AuthorityDisposition.getsFineGridStore(row) then selected[row.name] = true end
    end
    -- every registry layer selected
    for _, def in ipairs(defs) do
      if not selected[def.key] then
        error("layer " .. def.key .. " is not selected for the fine-grid store", 0)
      end
    end
    -- and nothing else, each named non-layer authority proven OUT
    for name in pairs(CARRIER_MUST_BE_EXCLUDED) do
      if selected[name] then
        error(name .. " must NOT move to the fine-grid store but the predicate selects it", 0)
      end
    end
    local n = 0
    for _ in pairs(selected) do n = n + 1 end
    if n ~= #defs then
      error(string.format("the predicate selects %d rows but the registry defines %d layers", n, #defs), 0)
    end
    -- and the predicate must really test BOTH fields: a non-layer row carrying fine-authority
    -- (cd15's exact shape) must still be refused
    if AuthorityDisposition.getsFineGridStore({ name = "x", kind = "record",
        disposition = "fine-authority" }) then
      error("the predicate selects a RECORD row that merely carries fine-authority, so it tests disposition alone", 0)
    end
    if not AuthorityDisposition.getsFineGridStore({ name = "y", kind = "layer",
        disposition = "fine-authority" }) then
      error("the predicate refuses a plain fine-authority layer", 0)
    end
    if AuthorityDisposition.getsFineGridStore({ name = "z", kind = "layer",
        disposition = "derived-view" }) then
      error("the predicate selects a layer that does not carry fine authority", 0)
    end
    return true
  end))

T.ok("2M-P2A11 CONTROL the three RETAINED-role rows each really declare their coarse-decision "
  .. "retirement, queued at-cutover with a gate id, so the queue cannot be dropped while the row "
  .. "still looks complete: zoneData's legacy cell decisions, fieldScalars' pest and disease "
  .. "scalar fallback, coverageClaims' coarse overlap read", chk(function()
    if type(AuthorityDisposition) ~= "table" or type(AuthorityDisposition.rows) ~= "table" then
      error("no inventory", 0)
    end
    local byName = {}
    for _, row in ipairs(AuthorityDisposition.rows) do byName[row.name] = row end
    for name in pairs(MUST_DECLARE_RETIREMENTS) do
      local row = byName[name]
      if row == nil then error("row " .. name .. " is missing", 0) end
      local queued = 0
      for _, ev in ipairs(row.retirements or {}) do
        if ev.phase == "at-cutover" and type(ev.cutoverGate) == "string" and ev.cutoverGate ~= "" then
          queued = queued + 1
        end
      end
      if queued == 0 then
        error(name .. " declares no at-cutover retirement queued for a cutover gate", 0)
      end
      -- a retained role, not a retired one: these rows keep their display and save duties
      if row.disposition ~= "derived-view" then
        error(name .. " keeps a retained role and must be derived-view, not " .. tostring(row.disposition), 0)
      end
    end
    return true
  end))

T.ok("2M-P2A8 CONTROL the auditor itself can refuse: a deliberately malformed inventory (a "
  .. "duplicate row, a layer the registry does not define, a bad vocabulary value, a retirement "
  .. "named only as prose, a mis-flagged serverOnly layer, a linear organicStatus, a linear "
  .. "PACKED growthCreditDays named as such, a wrong-kind non-layer row, a free-text writer, a "
  .. "real-but-wrong method ref, a wrong-row inline scope, an absolute scope path and a "
  .. "dot-dot traversal scope) "
  .. "is reported with every violation named, so the NAMED rows above cannot pass vacuously once "
  .. "the module exists", chk(function()
    local crafted = { rows = {
      { name = "nitrogen", kind = "layer", grain = "2m-cell",
        writers = { "HookManager.lua:applyRainEffects" }, readers = { "SoilHUD.lua:draw" },
        reset = "never", saveLoad = "persisted", mpVisibility = "server-only",   -- wrong: not serverOnly in code
        disposition = "fine-authority", interpolation = "linear" },
      { name = "nitrogen", kind = "layer", grain = "2m-cell",
        writers = { "HookManager.lua:applyRainEffects" }, readers = { "SoilHUD.lua:draw" },
        reset = "never", saveLoad = "persisted", mpVisibility = "synced",
        disposition = "fine-authority", interpolation = "linear" },              -- duplicate
      { name = "notALayer", kind = "layer", grain = "2m-cell",
        writers = { "HookManager.lua:applyRainEffects" }, readers = { "SoilHUD.lua:draw" },
        reset = "never", saveLoad = "persisted", mpVisibility = "synced",
        disposition = "fine-authority", interpolation = "linear" },              -- unknown layer
      { name = "zoneData", kind = "zone", grain = "512-overview",
        writers = { "whoever updates it" },                                      -- free-text writer
        readers = { "SoilHUD.lua:draw", "SoilValueMaps.lua:SoilValueMaps.oldEntry" },
        reset = "never", saveLoad = "persisted", mpVisibility = "broadcast",     -- bad vocabulary
        disposition = "excluded", retirements = { "see the design doc",          -- decorative prose
          { id = "DUP", kind = "method", holder = "SoilValueMaps", retired = "oldEntry",
            live = "new", ref = "SoilValueMaps.lua:SoilValueMaps.oldEntry",
            phase = "at-cutover" },                                           -- queued, no gate id
          { id = "DUP", kind = "inline", access = "zoneData",
            scope = "src/hooks/HookManager.lua:none", phase = "done" },       -- duplicate id
          { id = "R2", kind = "method", holder = "SoilValueMaps", retired = "o",
            live = "new", ref = "NotDeclared.lua:anywhere",
            phase = "at-cutover", cutoverGate = "g" },                        -- ref outside the flow
          { id = "R3", kind = "method", holder = "SoilValueMaps", retired = "o2",
            live = "new", ref = "SoilHUD.lua:draw",
            phase = "at-cutover", cutoverGate = "g" },                        -- real ref, wrong function
          { id = "R4", kind = "inline", access = "zoneData",
            scope = "NotInFlow.lua:somewhere", phase = "done" },              -- scope outside the flow
          { id = "R5", kind = "inline", access = "zoneData",
            scope = "/abs/HookManager.lua:apply", phase = "done" },           -- non-normalized path
          { id = "R6", kind = "inline", access = "zoneData",
            scope = "src/../HookManager.lua:apply", phase = "done" },         -- dot-dot traversal
          { kind = "inline", id = "NOACCESS", phase = "done" } },             -- inline, no access
        interpolation = "linear" },
      { name = "organicStatus", kind = "layer", grain = "2m-cell",
        writers = { "OrganicCertification.lua:apply" }, readers = { "SoilHUD.lua:draw" },
        reset = "never", saveLoad = "rebuilt-not-persisted", mpVisibility = "synced",
        disposition = "fine-authority", interpolation = "linear" },              -- categorical as linear
      { name = "growthCreditDays", kind = "layer", grain = "2m-cell",
        writers = { "HookManager.lua:growthCredit" }, readers = { "HookManager.lua:growthRead" },
        reset = "daily", saveLoad = "persisted", mpVisibility = "server-only",
        disposition = "fine-authority", interpolation = "linear" },              -- the PACKED byte as linear
      { name = "nativeWeedMap", kind = "scalar", grain = "native",
        writers = { "WeedSystem.lua:update" }, readers = { "HookManager.lua:readPoint" },
        reset = "native", saveLoad = "native-save", mpVisibility = "synced",
        disposition = "native-authority", interpolation = "categorical" },       -- wrong KIND for a required non-layer
    } }
    local ok, problems = auditInventory(crafted, defs)
    if ok then return false end
    local wanted = { "appears twice", "does not define", "vocabulary",
                     "is decorative, not executable", "serverOnly in LAYER_DEFS",
                     "categorical by construction", "must be kind", "source reference",
                     "queued for no cutover gate", "names no access and scope",
                     "duplicates id", "not among the row's declared writers or readers",
                     "does not identify", "inline scope", "not a normalized repo-relative" }
    local hit = 0
    for _, w in ipairs(wanted) do
      for _, p in ipairs(problems) do
        if p:find(w, 1, true) then hit = hit + 1; break end
      end
    end
    -- the packed byte must be DISCRIMINATED by name, not merely swept up with organicStatus
    local packedNamed = false
    for _, p in ipairs(problems) do
      if p:find("growthCreditDays", 1, true) and p:find("categorical by construction", 1, true) then
        packedNamed = true
      end
    end
    -- BOTH non-normalized forms must be refused: the absolute path (R5) and the dot-dot
    -- traversal (R6) each produce their own named problem
    local normRefusals = 0
    for _, p in ipairs(problems) do
      if p:find("not a normalized repo-relative", 1, true) then normRefusals = normRefusals + 1 end
    end
    return hit == #wanted and packedNamed and normRefusals >= 2 and #problems >= 17
  end))

T.ok("2M-P2A8b CONTROL a SPARSE rows array is refused BY NAME, not silently truncated: the "
  .. "visible prefix is a well-formed row, the row hidden behind the hole is a duplicate the "
  .. "walk never reaches, so the duplicate goes UNREPORTED while the sparseness itself is named. "
  .. "A stray string key is refused the same way, and so is a hole INSIDE a retirements list, "
  .. "whose hidden entry's own fault goes unreported", chk(function()
    local good = { name = "nitrogen", kind = "layer", grain = "2m-cell",
      writers = { "HookManager.lua:applyRainEffects" }, readers = { "SoilHUD.lua:draw" },
      reset = "never", saveLoad = "persisted", mpVisibility = "synced",
      disposition = "fine-authority", interpolation = "linear" }
    local sparse = { rows = {} }
    sparse.rows[1] = good
    sparse.rows[3] = good                      -- a duplicate ipairs can never reach
    local ok1, problems1 = auditInventory(sparse, defs)
    local sparseNamed, hiddenDuplicateReported = false, false
    for _, p in ipairs(problems1) do
      if p:find("sparse", 1, true) then sparseNamed = true end
      if p:find("appears twice", 1, true) then hiddenDuplicateReported = true end
    end

    local stray = { rows = { good } }
    stray.rows.extra = { name = "smuggled" }
    local ok2, problems2 = auditInventory(stray, defs)
    local strayNamed = false
    for _, p in ipairs(problems2) do
      if p:find("integer key", 1, true) then strayNamed = true end
    end

    -- the same hole one level down: a retirements list with a gap hides the entry behind it
    -- (a decorative string the walk would otherwise refuse), so the sparseness must be named
    -- while the hidden entry's own fault goes unreported, proving it really was hidden
    local g2 = {}
    for k, v in pairs(good) do g2[k] = v end
    g2.retirements = {}
    g2.retirements[1] = { id = "K1", kind = "inline", access = "nitrogen",
      scope = "SoilHUD.lua:draw", phase = "done" }
    g2.retirements[3] = "hidden prose"
    local ok3, problems3 = auditInventory({ rows = { g2 } }, defs)
    local retSparseNamed, hiddenProseReported = false, false
    for _, p in ipairs(problems3) do
      if p:find("retirements list is sparse", 1, true) then retSparseNamed = true end
      if p:find("decorative", 1, true) then hiddenProseReported = true end
    end

    -- the duplicate being UNREPORTED is the point: ipairs hid it, so only the sparse refusal
    -- stands between the audit and a silently truncated inventory
    return ok1 == false and sparseNamed and hiddenDuplicateReported == false
       and ok2 == false and strayNamed
       and ok3 == false and retSparseNamed and hiddenProseReported == false
  end))

T.ok("2M-P2A8c CONTROL the retirement exerciser itself can fail each way, in both phases: a "
  .. "holder off the load line is named as SETUP, a live sibling that does not resolve makes "
  .. "absence-agreeing-with-absence impossible, a done entry STILL CALLABLE is refused, an "
  .. "at-cutover entry ALREADY ABSENT is refused as premature, and an at-cutover entry still "
  .. "live passes exactly as P2-A green requires", chk(function()
    local ok1, why1 = exerciseRetirement({ holder = "NoSuchGlobalAnywhere", retired = "x", live = "y", phase = "done" })
    local ok2, why2 = exerciseRetirement({ holder = "SoilValueMaps", retired = "gone", live = "alsoGone", phase = "done" })
    local ok3, why3 = exerciseRetirement({ holder = "SoilValueMaps", retired = "new", live = "new", phase = "done" })
    local ok4, why4 = exerciseRetirement({ holder = "SoilValueMaps", retired = "neverExisted", live = "new", phase = "at-cutover" })
    local ok5 = exerciseRetirement({ holder = "SoilValueMaps", retired = "new", live = "new", phase = "at-cutover" })
    return ok1 == false and why1:find("setup:", 1, true) ~= nil
       and ok2 == false and why2:find("live sibling", 1, true) ~= nil
       and ok3 == false and why3:find("still callable", 1, true) ~= nil
       and ok4 == false and why4:find("already absent before the D+E cutover", 1, true) ~= nil
       and ok5 == true
  end))
