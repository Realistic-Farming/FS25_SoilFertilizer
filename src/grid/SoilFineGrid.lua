-- =========================================================
-- FS25 Soil & Fertilizer - the declared exact 2 m world grid and its authority store
-- (2 m Phase 1 grid, 2 m Phase 2 slice B store)
-- =========================================================
-- RF-SOIL-2M-AUTHORITY-20261122 step 1, as corrected by
-- RF-SOIL-2M-PHASE1-CORRECTION-20261127-BRIAN.md and
-- RULING-20261127-BARRY-SOIL-2M-LEGACY-OVERLAP after George's review of be66c2b4, then extended
-- by RF-SOIL-2M-P2B-STORE-BUILD-20261129-BRIAN.md (slice B: the store, the shared membership
-- sidecar, the bounded registry and the bundle transaction), against the P2-B bar
-- tools/test/lua/SOIL-2M-P2B-fine_store_gate_test.lua.
--
-- STATUS: THE STORE EXISTS AND NOTHING USES IT. src/main.lua sources this file once so it is
-- present at runtime, but no gameplay path reads or writes it, nothing persists it to a savegame,
-- and nothing sends it to a client. The six at-cutover coarse decision paths are unchanged. The
-- consumers (slice C), the committed save and load (slice D) and the multiplayer snapshot and
-- delta (slice E) are NOT in this file, and the activation barrier 2M-P2CDE-ACTIVATION keeps them
-- out until they arrive together. tools/test/p2b-store-gate.mjs makes that mechanical: apart from
-- the one load line in src/main.lua, no file other than this one may name the store. A passing
-- store is not completion of the 2 m work.
--
-- WHY A NEW GRID, when the mod already has three.
--   * SoilConstants.ZONE.CELL_SIZE reads 10 m in the file and SoilFertilitySystem:initialize
--     (:286-299) REWRITES that shared constant to 20 m on an 8x map and 40 m on a 16x one.
--     An authority grid that coarsens itself when the map grows is what the contract forbids,
--     and because it is a mutation of shared config its value also depends on init order.
--   * SoilValueMaps caps resolution at 4096 px (:177), so 4 m per pixel on a 16 km map.
--   * CD15Grid is one cell per value-map pixel and inherits that cap.
--
-- BORROWED RATHER THAN INVENTED: the centred origin, the half-open interval and the sparse
-- 32x32 tile identity are CD15Grid's (:120-131, :276-294). What is new is that the grain is
-- DECLARED rather than derived.
--
-- THE 16 KM PROBLEM. 16384 / 2 = 8192 cells a side, so 67,108,864 fine cells. There is no
-- representation in which that many per-cell Lua tables exist, so there is NO dense
-- allocator: a store starts empty and allocates one tile at a time. Storage is a lossless
-- per-layer uniform BASELINE plus sparse genuine 2 m EXCEPTIONS, which is Brian's ruling and
-- a better answer than any of the three I first offered, because it keeps fixed 2 m decision
-- coordinates, needs no coarse gameplay layer, ages nothing away, and makes migration cost
-- proportional to the LEGACY RECORD COUNT instead of to the fine grid.
--
-- WHAT THIS FILE DOES NOT KNOW, and does not claim. The in-engine Lua heap cost, encode and
-- decode time, and save, load and join cost. The offline bench is fengari, Lua in JavaScript,
-- not the engine's C Lua 5.1, and there is no Lua 5.1 interpreter on the build machine. Those
-- figures are NOT TESTED and belong to the brief's step 4 native acceptance. Counts and
-- serialised byte lengths ARE regime independent and are what the bars measure.
--
-- FOUR DEFECTS GEORGE FOUND BEHIND FORTY GREEN ROWS, all because every one of those rows
-- exercised the canonical, well-formed, in-memory case:
--   1. parse counted tile records but never required FULL CONSUMPTION, so trailing bytes were
--      ignored, an incomplete cell entry was skipped, and a duplicate tile was last-write-wins.
--   2. beginGeneration kept `previous` in a Lua field that serialise never wrote, so the
--      rollback copy died at the first save.
--   3. field membership was absent; allocation by tile is not a field index.
--   4. importCoarse wrote span*span fine entries, so one 40 m legacy cell became 400 records
--      and a full 16 km import would have been about 666 MB per layer before play started.
-- =========================================================

SoilFineGrid = SoilFineGrid or {}
local FG = SoilFineGrid

--- The declared grain. Fixed, not derived from any map, value map or shared constant.
FG.CELL_SIZE = 2

--- Cells a side in one sparse tile: one tile is 64 m and holds 1024 cells, local key 0..1023,
--- numbered exactly as CD15Grid:120-131 numbers them.
FG.TILE = 32

FG.SCHEMA = 1
FG.NAMESPACE = "soilFine2m"

--- Bump whenever the serialised encoding changes. A record whose version is not recognised is
--- REFUSED, never guessed at, which is the rule the resumable claim record already follows
--- (SoilConstants.COVERAGE.CLAIM_RECORD_VERSION). `g1` was the pre-correction encoding and is
--- deliberately not readable: it had no checksum and no full-consumption guarantee, so
--- accepting it would reintroduce exactly the integrity hole this version exists to close.
FG.RECORD_VERSION = "g4"

--- A store holds ONE layer. `g2` keyed baselines by coarse cell alone, so two adjacent legacy
--- fields, or two layers, sharing one coarse world cell collided: the second import found the
--- first one's entry, skipped its own, and every cell of the second field then read UNKNOWN
--- because the entry it found belonged to another field. George found it in df97bc25. The
--- identity now carries the FIELD, and the LAYER is a property of the store and of its record,
--- which is also what "lossless per-layer uniform baselines" asks for.
FG.DEFAULT_LAYER = "default"

--- The default entry budget. A STATED limit, so the bound is a number rather than whatever
--- the machine happens to survive. Exceeding it refuses the write, is visible on the store,
--- and never truncates or downsamples what is already there.
FG.DEFAULT_ENTRY_BUDGET = 4000000

--- OWNERSHIP IS BOUNDED BY THE MAP, NOT BY THE AUTHORED BUDGET, and the two are separate
--- because they are different kinds of thing.
---
--- An exception or a baseline is AUTHORED TRUTH: something measured, applied or migrated, which
--- only exists because it was written and cannot be recovered if it is dropped. A membership
--- entry is a DERIVED INDEX: one field id per 2 m cell, rebuildable at any time from the
--- engine's own field polygons, which is why George's earlier review called it a rebuildable
--- one-bit index. Counting both against one 4,000,000 figure made the bound on authored truth
--- also a ceiling of 1,600 ha on how much ground could be INDEXED, which is below the 2,000 ha
--- scenario the brief pins, and it would have been hit by ownership alone with no authored truth
--- in the store at all.
---
--- So the ownership bound is the only honest one available: the number of cells on the map. It
--- is still a bound, it is still enforced, and exceeding it still refuses the write and raises a
--- visible fault rather than losing an entry or coarsening anything.
---
--- IT IS A GEOMETRIC MAXIMUM AND NOT A CAPACITY CLAIM. 67,108,864 is how many 2 m cells a 16 km
--- map HAS, not a statement that the engine could hold that many Lua entries, and nothing here
--- should be read as saying it could. What the 2,000 ha scenario needs (5,000,000) fits inside
--- the geometric bound, which is arithmetic; whether installed FS25 can hold it is memory,
--- save, load and join behaviour that this seat cannot measure at all and that is returned as
--- NOT TESTED.
FG.ownerBudgetFor = nil   -- defined with the geometry helpers below

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end
local function isInteger(n) return isFinite(n) and n == math.floor(n) end
--- A non-empty bounded string. Deliberately NOT character-restricted: the layer name and the
--- grid-provenance string are both written LENGTH-PREFIXED into the record, so a colon or a
--- semicolon in them cannot run into the next field. An earlier version banned those
--- characters and so refused every realistic provenance string, which quarantined the field
--- and layer for a reason that had nothing to do with the save.
---
--- EVERY LENGTH-PREFIXED FIELD IN THE RECORD, enumerated, because this is the second time a
--- subset of the record's integers was canonicalised and the rest quietly was not:
---   header  `ly=<llen>:<layer>`
---   baseline `B..,<glen>:<gridSource>=<value>;`
---   unresolved `U<fid>,<cells>,<rlen>:<reason>;`
---   fault `F<rlen>:<reason>,<wlen>:<what>,<budget>,<at>;`
--- All four lengths, and every count and value beside them, go through canonInt or canonNum.
--- A row asserts the general invariant rather than trusting this list: any record the parser
--- ACCEPTS must re-serialise to the identical bytes.
local function isText(s, maxBytes)
    return type(s) == "string" and s ~= "" and #s <= (maxBytes or 64)
end

--- ONE WIRE REPRESENTATION PER NUMBER.
---
--- A record is canonical or it is refused, and that has to cover the SPELLING of its numbers and
--- not only the order of its entries. A body carrying cell key `000` parsed as 0 and then
--- re-serialised as `0`, so two different byte strings described one state and a byte comparison
--- stopped being an equality test - which is the whole reason the ordering rules exist. George
--- found it in c5594a50. The test is simply that the text is what this writer would have
--- written: anything else is a second representation, however well it parses.
--- 2^53 - 1, the largest integer a double holds EXACTLY, and so the largest one whose decimal
--- text can round trip at all. Above it two different integers share one spelling, which is
--- the second-representation fault this canonicaliser exists to refuse.
local MAX_EXACT_INT = 9007199254740991

--- CANONICAL DECIMAL, WRITTEN BY HAND, because string.format("%d", n) is not portable here.
--- This test engine's integers are 32 BIT (math.maxinteger is 2147483647) and its %d refuses
--- EVERY float, so formatting a perfectly legal owner budget of 2^31 RAISED on the way out
--- while real Lua 5.1, which has no integers at all, would have written it without complaint.
--- A writer that works in one engine and raises in the other cannot be trusted to have
--- written the save the reader is then tested against, so the store spells its own integers
--- with arithmetic and string.char and nothing else. Exact for every value within
--- MAX_EXACT_INT, in both engines, which is the whole point.
local function writeInt(n)
    if n == 0 then return "0" end
    local neg = n < 0
    if neg then n = -n end
    local out = {}
    while n > 0 do
        local d = n % 10
        out[#out + 1] = string.char(48 + d)
        n = (n - d) / 10
    end
    local s = string.reverse(table.concat(out))
    if neg then return "-" .. s end
    return s
end

--- The characters writeInt would emit. Through writeInt so the two can never disagree.
local function intDigits(n) return #writeInt(n) end

--- Canonical decimal, decided on the TEXT. The old form asked string.format to spell the
--- number back, which RAISED in this engine on a canonical integer past its integer range
--- (a sidecar declaring ch=2147483648 crashed the load instead of being refused for its
--- width), and on Lua 5.1 would have spelled it differently rather than raising. A reader
--- of a save file must refuse bad input, never crash on it, and must do so the same way in
--- both engines.
local function canonInt(text)
    if type(text) ~= "string" then return nil end
    local sign, digits = text:match("^(%-?)(%d+)$")
    if digits == nil then return nil end
    if #digits > 1 and digits:sub(1, 1) == "0" then return nil end
    if sign == "-" and digits == "0" then return nil end
    local n = tonumber(text)
    if n == nil or not isInteger(n) then return nil end
    if n > MAX_EXACT_INT or n < -MAX_EXACT_INT then return nil end
    return n
end

--- The same rule for a value, against the exact format the serialiser uses.
local function canonNum(text)
    local n = tonumber(text)
    if n == nil or not isFinite(n) then return nil end
    if string.format("%.17g", n) ~= text then return nil end
    return n
end
FG.isFinite, FG.isInteger = isFinite, isInteger
FG.MAX_EXACT_INT = MAX_EXACT_INT
FG.writeInt = writeInt

-- ---------------------------------------------------------
-- Integrity
-- ---------------------------------------------------------

--- A 32-bit multiply-and-add rolling hash of the bytes, as 8 lowercase hex digits.
---
--- The integrity boundary a durable save and a network transfer both need: a single changed
--- byte anywhere in the body refuses the whole record. It is a CORRUPTION CHECK and NOT a
--- security primitive, and it is named that way so nobody later mistakes it for one. The
--- multiplier is odd, so multiplication modulo 2^32 is invertible and no single-byte change
--- can be absorbed.
---
--- TWO LUA 5.1 CONSTRAINTS SHAPE THIS, and both are easy to get wrong here.
---   * NO BITWISE OPERATORS. The first version of this used `~` for FNV-1a's xor, which is
---     Lua 5.3 syntax. The offline bench is fengari, which IS 5.3, so it ran perfectly and
---     would have been a syntax error in FS25's 5.1. Arithmetic only, for that reason.
---   * PRECISION. Lua numbers are doubles, so a product has to stay under 2^53. A naive
---     `h * 16777619` reaches about 7.2e16 and silently loses low bits, which would make the
---     checksum depend on rounding. `h` is split into 16-bit halves so every intermediate
---     stays near 1.1e12.
---@param s string
---@return string|nil
function FG.checksum(s)
    if type(s) ~= "string" then return nil end
    local M = 16777619
    local h = 2166136261
    for i = 1, #s do
        local hi = math.floor(h / 65536)
        local lo = h % 65536
        -- (hi * 65536 + lo) * M + byte, modulo 2^32, with the high half reduced first
        h = (((hi * M) % 65536) * 65536 + lo * M + s:byte(i)) % 4294967296
    end
    -- TWO 16-BIT HALVES, not one 32-bit %x. fengari refuses "%x" for a value at or above
    -- 2^31 ("number has no integer representation"), and the seed alone is 2166136261, so the
    -- single-specifier form raised even on an EMPTY string. Halving it keeps every formatted
    -- value under 65536, which is portable across the bench and both Lua versions.
    return string.format("%04x%04x", math.floor(h / 65536), h % 65536)
end

-- ---------------------------------------------------------
-- Geometry
-- ---------------------------------------------------------

--- Resolve the 2 m geometry for a terrain, or refuse with a reason. Never coarsens.
---
--- A terrain that is not a whole number of 2 m cells, or whose cell grid is not a whole number
--- of tiles, is refused outright. Rounding it into fitting would be the silent coarsening the
--- contract rules out, and a half-covered edge cell has no honest value.
---@param terrainSize number  metres across the whole map
---@return table|nil geometry, string|nil reason
function FG.resolveGeometry(terrainSize)
    if not isFinite(terrainSize) or terrainSize <= 0 then return nil, "TERRAIN_SIZE" end
    local dim = terrainSize / FG.CELL_SIZE
    if not isInteger(dim) then return nil, "TERRAIN_NOT_WHOLE_CELLS" end
    local tileDim = dim / FG.TILE
    if not isInteger(tileDim) then return nil, "TERRAIN_NOT_WHOLE_TILES" end
    -- Divisibility is proven above, so this changes no VALUE, only its TYPE. Lua 5.3's `/`
    -- always yields a float, and a float dimension leaks into table keys and format
    -- specifiers; `dim` was 2048.0 before this line existed.
    dim, tileDim = math.floor(dim), math.floor(tileDim)
    local geom = {
        namespace   = FG.NAMESPACE,
        schema      = FG.SCHEMA,
        terrainSize = terrainSize,
        cellSize    = FG.CELL_SIZE,
        dim         = dim,
        tileDim     = tileDim,
        origin      = "CENTRED",
        generation  = 1,
    }
    -- The fingerprint carries the CELL SIZE as well as the terrain, so a record written at
    -- another grain is recognisably another generation rather than silently compatible.
    geom.fingerprint = string.format("%s:%d;terrain=%.17g;cell=%d;dim=%d;origin=%s",
        geom.namespace, geom.schema, terrainSize, geom.cellSize, dim, geom.origin)
    return geom
end

--- The fine cell holding a world position, half-open: the negative edge admits, the positive
--- edge and anything off the map refuse (nil). NEVER clamped, because a clamped read silently
--- attributes work at the map edge to a cell that is not under the machine.
function FG.cellOfWorld(geom, x, z)
    if type(geom) ~= "table" or not isFinite(x) or not isFinite(z) then return nil end
    local half = geom.terrainSize / 2
    if x < -half or z < -half or x >= half or z >= half then return nil end
    return math.floor((x + half) / geom.cellSize), math.floor((z + half) / geom.cellSize)
end

--- The world centre of a fine cell. The map origin sits on a cell BOUNDARY, so a centre is
--- always an odd number of metres from the edge and never lands on (0, 0).
function FG.cellCentre(geom, gx, gz)
    if type(geom) ~= "table" then return nil end
    local half = geom.terrainSize / 2
    return -half + (gx + 0.5) * geom.cellSize, -half + (gz + 0.5) * geom.cellSize
end

function FG.onGrid(geom, gx, gz)
    return type(geom) == "table" and isInteger(gx) and isInteger(gz)
        and gx >= 0 and gz >= 0 and gx < geom.dim and gz < geom.dim
end

function FG.cellCount(geom)
    if type(geom) ~= "table" then return nil end
    return geom.dim * geom.dim
end

function FG.tileCount(geom)
    if type(geom) ~= "table" then return nil end
    return geom.tileDim * geom.tileDim
end

-- ---------------------------------------------------------
-- Tile identity (CD15Grid.lua:120-131, same numbering)
-- ---------------------------------------------------------

---@return number|nil tx, number|nil tz, number|nil localKey  localKey in 0..1023
function FG.tileOf(gx, gz)
    if not isInteger(gx) or not isInteger(gz) then return nil end
    local tx, tz = math.floor(gx / FG.TILE), math.floor(gz / FG.TILE)
    return tx, tz, (gz - FG.TILE * tz) * FG.TILE + (gx - FG.TILE * tx)
end

function FG.cellOfTile(tx, tz, localKey)
    if not isInteger(tx) or not isInteger(tz) or not isInteger(localKey) then return nil end
    if localKey < 0 or localKey > (FG.TILE * FG.TILE - 1) then return nil end
    local lz = math.floor(localKey / FG.TILE)
    return tx * FG.TILE + (localKey - lz * FG.TILE), tz * FG.TILE + lz
end

local function tileIndex(tx, tz) return tz * 4096 + tx end

-- ---------------------------------------------------------
-- The store
-- ---------------------------------------------------------

--- A new empty store. Allocates no cells, no tiles and no baselines.
---
--- There is deliberately NO dense counterpart. At 16 km the grid is 67,108,864 cells, so a
--- dense store is not a thing any map size can afford, and offering one would invite a
--- consumer to ask for it.
function FG.newStore(geom, layer)
    if type(geom) ~= "table" then return nil, "NO_GEOMETRY" end
    layer = layer or FG.DEFAULT_LAYER
    if not isText(layer) then return nil, "LAYER" end
    return {
        geom = geom,
        layer = layer,
        fingerprint = geom.fingerprint,
        generation = geom.generation or 1,
        committed = false,
        membershipVersion = 1,
        -- Runtime only. Loading a record replaces the store identity.
        valueRevision = 0,
        tiles = {}, tileCount = 0, exceptionCount = 0,
        owners = {}, ownerTileCount = 0, ownedCount = 0,
        baselines = {}, baselineCount = 0, baselineBySize = {},
        unresolved = {}, quarantined = {},
        entryBudget = FG.DEFAULT_ENTRY_BUDGET,
        ownerBudget = geom.dim * geom.dim,
        requireMembership = false,
        overBudget = false, fault = nil,
        previous = nil,
    }
end


-- ---------------------------------------------------------
-- The packed codec: base64 and membership-id packing.
-- Hand written because FS25 runs Lua 5.1, which has no string.pack and no string.unpack, and the
-- offline harness runs Lua 5.3 where they do exist: a store that used them would pass every bar
-- here and fail to load in the game. Only string.char, string.byte, math.floor, the modulo
-- operator and plain arithmetic are used. tools/test/p2b-store-gate.mjs scans this file against
-- the Lua 5.1 and 5.3 intersection of the standard library and refuses anything outside it.
-- ---------------------------------------------------------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64IDX = {}
for i = 1, 64 do B64IDX[B64:sub(i, i)] = i - 1 end
local POW2 = {}
POW2[0] = 1.0
for i = 1, 53 do POW2[i] = POW2[i - 1] * 2 end

local function b64enc(s)
    local out, n, i = {}, #s, 1
    while i <= n do
        local a, b, c = s:byte(i, i + 2)
        local k = math.min(3, n - i + 1)
        local v = a * 65536 + (b or 0) * 256 + (c or 0)
        local d1 = math.floor(v / 262144)
        local d2 = math.floor(v / 4096) % 64
        local d3 = math.floor(v / 64) % 64
        local d4 = v % 64
        local t = B64:sub(d1 + 1, d1 + 1) .. B64:sub(d2 + 1, d2 + 1)
        if k >= 2 then t = t .. B64:sub(d3 + 1, d3 + 1) end
        if k == 3 then t = t .. B64:sub(d4 + 1, d4 + 1) end
        out[#out + 1] = t
        i = i + 3
    end
    return table.concat(out)
end

local function b64dec(text)
    local n = #text
    if n % 4 == 1 then return nil end
    local out, i = {}, 1
    while i <= n do
        local k = math.min(4, n - i + 1)
        local v = 0
        for j = 0, 3 do
            local d = 0
            if j < k then
                d = B64IDX[text:sub(i + j, i + j)]
                if d == nil then return nil end
            end
            v = v * 64 + d
        end
        local b1 = math.floor(v / 65536)
        local b2 = math.floor(v / 256) % 256
        local b3 = v % 256
        if k == 2 then out[#out + 1] = string.char(b1)
        elseif k == 3 then out[#out + 1] = string.char(b1, b2)
        else out[#out + 1] = string.char(b1, b2, b3) end
        i = i + 4
    end
    return table.concat(out)
end

-- The widest membership ID the packer can carry LOSSLESSLY: an ID is one Lua double, which holds
-- every integer to 2^53 exactly, and the packer below never forms an intermediate above 2^53.
FG.MEMBERSHIP_MAX_CHANNELS = 53

-- vals[lk] for lk 0..1023, id 0 = unowned; ch bits per cell, MSB first, 6 bits per digit.
-- Every intermediate is below 2^53 for any ch up to 53, so no value is ever rounded.
local function packIds(vals, ch)
    local out, acc, nb = {}, 0, 0
    for lk = 0, 1023 do
        local v, remaining = vals[lk] or 0, ch
        while remaining > 0 do
            local take = math.min(6 - nb, remaining)
            local scale = POW2[remaining - take]
            local top = math.floor(v / scale)
            v = v - top * scale
            acc = acc * POW2[take] + top
            nb = nb + take
            remaining = remaining - take
            if nb == 6 then
                out[#out + 1] = B64:sub(acc + 1, acc + 1)
                acc, nb = 0, 0
            end
        end
    end
    if nb > 0 then
        local d = acc * POW2[6 - nb]
        out[#out + 1] = B64:sub(d + 1, d + 1)
    end
    return table.concat(out)
end

local function unpackIds(text, ch)
    if #text ~= math.ceil(1024 * ch / 6) then return nil end
    local vals, cur, have, n = {}, 0, 0, 0
    for i = 1, #text do
        local d = B64IDX[text:sub(i, i)]
        if d == nil then return nil end
        local avail = 6
        while avail > 0 and n < 1024 do
            local take = math.min(ch - have, avail)
            local scale = POW2[avail - take]
            local top = math.floor(d / scale)
            d = d - top * scale
            cur = cur * POW2[take] + top
            have = have + take
            avail = avail - take
            if have == ch then
                vals[n] = cur
                n = n + 1
                cur, have = 0, 0
            end
        end
        if n == 1024 and d ~= 0 then return nil end
    end
    if n ~= 1024 or have ~= 0 then return nil end
    return vals
end

-- ---------------------------------------------------------
-- The Lua 5.1 compatible binary64 codec. FS25 runs Lua 5.1, which has no string.pack and no
-- string.unpack, so the store may not depend on them. Only string.char, string.byte, math.floor
-- and arithmetic are used, and every step is an exact power-of-two scaling or an integer below
-- 2^53, so a value survives the round trip bit for bit. NaN and the infinities are refused.
-- ---------------------------------------------------------
local P2E = {}
do
    local p = 1.0
    for e = 0, 1023 do P2E[e] = p; p = p * 2 end
    p = 1.0
    for e = 0, -1074, -1 do P2E[e] = p; p = p / 2 end
end

local TWO52 = P2E[52]

--- Eight little-endian bytes of the IEEE 754 binary64 for `x`, or nil and a reason.
function FG.encodeDouble(x)
    if type(x) ~= "number" then return nil, "DOUBLE_NOT_A_NUMBER" end
    if x ~= x then return nil, "DOUBLE_NAN" end
    if x == math.huge or x == -math.huge then return nil, "DOUBLE_INFINITE" end
    local negative = (x < 0) or (x == 0 and 1 / x < 0)
    local a = negative and -x or x
    local biased, frac
    if a == 0 then
        biased, frac = 0, 0
    elseif a < P2E[-1022] then
        biased = 0
        frac = a / P2E[-1074]
    else
        local e = math.floor(math.log(a) / math.log(2))
        if e > 1023 then e = 1023 end
        if e < -1022 then e = -1022 end
        while e > -1022 and P2E[e] > a do e = e - 1 end
        while e < 1023 and P2E[e + 1] <= a do e = e + 1 end
        biased = e + 1023
        frac = (a / P2E[e] - 1) * TWO52
    end
    local bytes = {}
    for i = 1, 6 do
        bytes[i] = frac % 256
        frac = (frac - bytes[i]) / 256
    end
    bytes[7] = frac + (biased % 16) * 16
    bytes[8] = (negative and 128 or 0) + math.floor(biased / 16)
    return string.char(bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8])
end

--- The number for eight little-endian binary64 bytes, or nil and a reason. A NaN or an infinity
--- (biased exponent 2047) is refused rather than returned.
function FG.decodeDouble(bytes)
    if type(bytes) ~= "string" then return nil, "DOUBLE_NOT_A_STRING" end
    if #bytes ~= 8 then return nil, "DOUBLE_LENGTH" end
    local b1, b2, b3, b4, b5, b6, b7, b8 = bytes:byte(1, 8)
    local biased = (b8 % 128) * 16 + math.floor(b7 / 16)
    if biased == 2047 then return nil, "DOUBLE_NOT_FINITE" end
    local frac = (b7 % 16) * 1.0
    frac = frac * 256 + b6
    frac = frac * 256 + b5
    frac = frac * 256 + b4
    frac = frac * 256 + b3
    frac = frac * 256 + b2
    frac = frac * 256 + b1
    local v
    if biased == 0 then
        v = frac * P2E[-1074]
    else
        v = (TWO52 + frac) * P2E[biased - 1075]
    end
    if b8 >= 128 then v = -v end
    return v
end

-- A store that carries `sc` is bound to the ONE shared membership sidecar and holds no owner
-- map of its own. REG_OF keeps the registry out of the store (a store never references it).
local REG_OF = setmetatable({}, { __mode = "k" })
FG._displayMutationBatchDepth = 0

local function own(x) return x.sc or x end

local function attach(store, sc)
    store.sc = sc
    store.owners, store.ownerTileCount, store.ownedCount = nil, nil, nil
    store.membershipVersion, store.ownerBudget = nil, nil
end

local function newSidecar(geom, ch)
    return {
        ch = ch, maxId = POW2[ch] - 1, mg = 0, membershipVersion = 1, membershipCause = nil,
        owners = {}, ownerTileCount = 0, ownedCount = 0, ownerBudget = geom.dim * geom.dim,
        generation = 1, committed = false, previous = nil, hold = 0,
    }
end

local function layerOf(store, which, gx, gz, create)
    local tx, tz, lk = FG.tileOf(gx, gz)
    if tx == nil then return nil end
    -- Ownership lives on the shared sidecar when the store is registry bound, else on the store.
    local holder = (which == "owners") and own(store) or store
    local bag = holder[which]
    local counter = (which == "tiles") and "tileCount" or "ownerTileCount"
    local idx = tileIndex(tx, tz)
    local t = bag[idx]
    if t == nil and create then
        t = { tx = tx, tz = tz, values = {}, n = 0 }
        bag[idx] = t
        holder[counter] = holder[counter] + 1
    end
    return t, lk
end

-- ---------------------------------------------------------
-- The entry budget, declared above every caller
-- ---------------------------------------------------------

--- AUTHORED truth only: exceptions and baselines. Ownership has its own bound, above.
local function overBudget(store, adding)
    local used = store.exceptionCount + store.baselineCount
    return (used + (adding or 0)) > (store.entryBudget or FG.DEFAULT_ENTRY_BUDGET)
end

local function overOwnerBudget(store, adding)
    local o = own(store)
    local cap = o.ownerBudget
    if cap == nil then cap = store.geom.dim * store.geom.dim end
    return (o.ownedCount + (adding or 0)) > cap
end

local function raiseBudgetFault(store, what, reason, budget)
    store.overBudget = true
    store.fault = store.fault or {
        reason = reason or "ENTRY_BUDGET_EXCEEDED", what = what,
        budget = budget or store.entryBudget,
        at = store.exceptionCount + store.baselineCount + own(store).ownedCount,
    }
end


-- ---------------------------------------------------------
-- Field membership
-- ---------------------------------------------------------
-- A server-owned layer keyed to the same 2 m coordinates as the values. Allocation by tile is
-- not a field index, which is the gap George named. This store owns the STORAGE and the refusal
-- rule; resolving a cell's field from the engine's farmland query belongs to a later slice (C),
-- and nothing here infers membership from a field average or clamps an off-map coordinate into
-- a field.
--
-- OWNERSHIP IS MUTABLE, so it is never used as a tie-breaker between two legacy records, and
-- the baseline clip below is applied at READ time against the current mask rather than baked
-- into the baseline when it was imported.
--
-- A NOTE FOR WHOEVER WIRES THE SOURCE IN A LATER SLICE, from
-- ADDENDUM-20261127-BARRY-SOIL-PANEL-FIELD-POLYGON. Soil keys its field records by FARMLAND
-- id on purpose, and that convention is not to be "fixed". But a farmland parcel is not the
-- same shape as a crop field: a parcel can include road, hedge and farmstead outside the
-- mapped crop polygon (Riverbend farmland 66 is the cited case). So the mask must be filled
-- from a CROP POLYGON test per 2 m cell, not from a parcel-only lookup, or a cell of tarmac
-- inherits a field's nutrients. This file stores and refuses; it does not resolve, and it must
-- not be wired to a parcel lookup on the assumption that the two agree.

--- The ONE aggregate serialised-byte guard, shared by EVERY operation that can change the bytes of
--- the bundle: ordinary value and membership writes, the budget setters, an invalidation, an import
--- commit, and the opening of a generation. `apply` mutates, `undo` restores exactly.
---
--- A fast path proves a bound from the last exact measurement plus the per-operation upper bounds
--- since, and an operation that cannot be proved is MEASURED. The rule at the edge is about NET
--- GROWTH: an operation is refused only when its result is over the budget AND is larger than it
--- was before, so a byte-neutral or shrinking operation is never refused for a bundle that is
--- already over (and so a shrink or a raised budget is the way back under). A refusal leaves the
--- state exactly as it was and keeps a historical receipt; whether the bundle is CURRENTLY over is
--- a derived fact (see isOverAggregateBudget), not that receipt.
local AG = {}

function AG.limit(reg)
    return reg.agg.budget - (reg.agg.careerBytes or 0)
end

function AG.receipt(reg, at)
    local a = reg.agg
    a.fault = a.fault or { reason = "AGGREGATE_BUDGET_EXCEEDED", budget = a.budget, at = at }
end

function AG.measure(reg)
    local n = FG.bundleBytes(reg)
    reg.agg.known, reg.agg.slack = n, 0
    return n
end

local function guarded(store, bound, apply, undo)
    local reg = REG_OF[own(store)]
    if reg == nil then apply(); return true end
    local a = reg.agg
    a.batchCache = nil
    local limit = AG.limit(reg)
    if a.known ~= nil and a.known + a.slack + bound <= limit then
        apply()
        a.slack = a.slack + bound
        return true
    end
    local before = AG.measure(reg)
    apply()
    local after = FG.bundleBytes(reg)
    if after > limit and after > before then
        undo()
        a.known, a.slack = before, 0
        AG.receipt(reg, after)
        return false
    end
    a.known, a.slack = after, 0
    return true
end

local function regSetMembership(store, sc, gx, gz, fieldId)
    if not isInteger(fieldId) or fieldId < 1 then return false, "FIELD_ID" end
    if fieldId > sc.maxId then return false, "FIELD_ID_RANGE" end
    local tx, tz, lk = FG.tileOf(gx, gz)
    local idx = tileIndex(tx, tz)
    local t = sc.owners[idx]
    local existing = t and t.values[lk]
    if existing == fieldId then return true end
    if existing == nil and overOwnerBudget(store, 1) then
        raiseBudgetFault(store, "MEMBERSHIP", "OWNER_BUDGET_EXCEEDED", sc.ownerBudget)
        return false
    end
    local oldMv, oldCause, oldMg = sc.membershipVersion, sc.membershipCause, sc.mg
    local function apply()
        local nt = layerOf(store, "owners", gx, gz, true)
        if existing == nil then
            nt.n = nt.n + 1
            sc.ownedCount = sc.ownedCount + 1
        else
            sc.membershipVersion = sc.membershipVersion + 1
            sc.membershipCause = "geometry"
        end
        nt.values[lk] = fieldId
        sc.mg = sc.mg + 1
    end
    local function undo()
        local ut = sc.owners[idx]
        if existing == nil then
            ut.values[lk] = nil
            ut.n = ut.n - 1
            sc.ownedCount = sc.ownedCount - 1
            if ut.n == 0 then
                sc.owners[idx] = nil
                sc.ownerTileCount = sc.ownerTileCount - 1
            end
        else
            ut.values[lk] = existing
        end
        sc.membershipVersion, sc.membershipCause, sc.mg = oldMv, oldCause, oldMg
    end
    local bound = 64
    if t == nil then bound = math.ceil(1024 * sc.ch / 6) + 100 end
    return guarded(store, bound, apply, undo)
end

--- Record that a 2 m cell belongs to a field. Refuses off-grid rather than clamping.
function FG.setMembership(store, gx, gz, fieldId)
    if type(store) ~= "table" or not FG.onGrid(store.geom, gx, gz) then return false end
    if store.sc ~= nil then
        local reg, previous = REG_OF[store.sc], FG.membershipOf(store, gx, gz)
        local ok, reason = regSetMembership(store, store.sc, gx, gz, fieldId)
        if ok and reg ~= nil and previous ~= fieldId and FG._displayMutationBatchDepth == 0 then
            local owner = SoilFineGridViewOwner
            if type(owner) == "table" and type(owner.onFineGridMutation) == "function" then
                pcall(owner.onFineGridMutation, reg, { { kind = "membership", gx = gx, gz = gz, fieldId = fieldId } })
            end
        end
        return ok, reason
    end
    if not isInteger(fieldId) or fieldId <= 0 then return false end
    -- The STANDALONE path had no upper bound at all, so it would accept an id the reader
    -- then refuses on reload: writeInt spells anything, canonInt only accepts what a double
    -- holds exactly. The write side is bounded where the read side is.
    if fieldId > MAX_EXACT_INT then return false end
    local existing, elk = layerOf(store, "owners", gx, gz, false)
    local fresh = (existing == nil) or (existing.values[elk] == nil)
    if fresh and overOwnerBudget(store, 1) then
        raiseBudgetFault(store, "MEMBERSHIP", "OWNER_BUDGET_EXCEEDED", store.ownerBudget)
        return false
    end
    local t, lk = layerOf(store, "owners", gx, gz, true)
    if t == nil then return false end
    if t.values[lk] == nil then
        t.n = t.n + 1
        store.ownedCount = store.ownedCount + 1
    elseif t.values[lk] ~= fieldId then
        store.membershipVersion = (store.membershipVersion or 1) + 1
        store.membershipCause = "ownership"
    end
    t.values[lk] = fieldId
    return true
end

--- Which field owns this cell, or nil for UNKNOWN. nil is not field 0.
function FG.membershipOf(store, gx, gz)
    if type(store) ~= "table" or not FG.onGrid(store.geom, gx, gz) then return nil end
    local t, lk = layerOf(store, "owners", gx, gz, false)
    if t == nil then return nil end
    return t.values[lk]
end

-- Visit the registered sparse mask without constructing a second map.
function FG.checkMembership(reg, check)
    if type(reg) ~= "table" or type(reg.sc) ~= "table" or type(check) ~= "function" then
        return nil, "NO_REGISTRY"
    end
    local sc, version, data, count = reg.sc, reg.sc.membershipVersion, reg.sc.mg, 0
    for _, tile in pairs(sc.owners) do
        for key, field in pairs(tile.values) do
            local gx, gz = FG.cellOfTile(tile.tx, tile.tz, key)
            local ok, why = check(gx, gz, field)
            if not ok then return nil, why end
            count = count + 1
        end
    end
    return count > 0 and count == sc.ownedCount and reg.sc == sc
        and sc.membershipVersion == version and sc.mg == data
end

-- Step the existing sparse membership mask without copying all its cells.
-- Membership changes invalidate the iterator before its Lua next keys are used.
function FG.openMembershipScan(reg)
    local sc = type(reg) == "table" and reg.sc
    if type(sc) ~= "table" or type(sc.owners) ~= "table" then return nil, "NO_REGISTRY" end
    local owners, version, generation, expected = sc.owners, sc.membershipVersion, sc.mg, sc.ownedCount
    local tileKey, tile, cellKey, count, done = nil, nil, nil, 0, false
    local function current()
        return reg.sc == sc and sc.owners == owners and sc.membershipVersion == version
            and sc.mg == generation and sc.ownedCount == expected
    end
    local function step()
        if not current() then return nil, "MIGRATION_FIELD_CHANGED" end
        if done then return {}, true end
        local cells = {}
        while #cells < 1024 do
            if tile == nil then
                tileKey, tile = next(owners, tileKey)
                if tile == nil then
                    if count ~= expected then return nil, "MIGRATION_FIELD_CHANGED" end
                    done = true
                    break
                end
            end
            local field
            cellKey, field = next(tile.values, cellKey)
            if cellKey == nil then
                tile = nil
            else
                local gx, gz = FG.cellOfTile(tile.tx, tile.tz, cellKey)
                cells[#cells + 1] = { gx = gx, gz = gz, fieldId = field }
                count = count + 1
            end
        end
        return cells, done
    end
    return step
end

-- A checkpointable, row-major walk of the actual sparse membership mask.
-- The caller binds the returned frontier to its captured membership revision.
function FG.scanMembershipCells(reg, from, probeLimit, cellLimit)
    if type(reg) ~= "table" then return nil end
    local geom, sc = reg.geom, reg.sc
    local count = FG.cellCount(geom)
    if count == nil or type(sc) ~= "table" or not isInteger(from) or from < 0 or from > count
        or not isInteger(probeLimit) or probeLimit < 1 or probeLimit > 1024
        or not isInteger(cellLimit) or cellLimit < 1 or cellLimit > 32 then return nil end
    local cells, position = {}, from
    for _ = 1, probeLimit do
        if position == count or #cells == cellLimit then break end
        local gx, gz = position % geom.dim, math.floor(position / geom.dim)
        local tx, tz, key = FG.tileOf(gx, gz)
        local tile = sc.owners[tileIndex(tx, tz)]
        if tile == nil then
            position = position + math.min(FG.TILE - gx % FG.TILE, geom.dim - gx)
        else
            local field = tile.values[key]
            if field ~= nil then cells[#cells + 1] = { gx = gx, gz = gz, fieldId = field } end
            position = position + 1
        end
    end
    return cells, position
end

local MEMBERSHIP_CAUSES = { geometry = true, ownership = true, plough = true }
local REGISTRY_CAUSES = { geometry = true, plough = true }

--- Drop the whole mask and bump its version, so a consumer can tell it changed under them.
function FG.invalidateMembership(store, cause)
    if type(store) ~= "table" then return nil, "NO_STORE" end
    local o = own(store)
    local causes = (o.ch ~= nil) and REGISTRY_CAUSES or MEMBERSHIP_CAUSES
    if cause ~= nil and (type(cause) ~= "string" or causes[cause] ~= true) then
        return nil, "MEMBERSHIP_CAUSE"
    end
    if o.ch == nil then
        o.owners, o.ownerTileCount, o.ownedCount = {}, 0, 0
        o.membershipVersion = (o.membershipVersion or 1) + 1
        o.membershipCause = cause
        return true
    end
    local oldOwners, oldTiles, oldOwned = o.owners, o.ownerTileCount, o.ownedCount
    local oldMv, oldMg, oldCause = o.membershipVersion, o.mg, o.membershipCause
    local function apply()
        o.owners, o.ownerTileCount, o.ownedCount = {}, 0, 0
        o.membershipVersion = oldMv + 1
        o.membershipCause = cause
        o.mg = oldMg + 1
    end
    local function undo()
        o.owners, o.ownerTileCount, o.ownedCount = oldOwners, oldTiles, oldOwned
        o.membershipVersion, o.mg, o.membershipCause = oldMv, oldMg, oldCause
    end
    if not guarded(o, 42, apply, undo) then return nil, "AGGREGATE_BUDGET_EXCEEDED" end
    return true
end

function FG.membershipVersion(store)
    return (type(store) == "table") and own(store).membershipVersion or nil
end

function FG.membershipGeneration(store)
    return (type(store) == "table") and own(store).mg or nil
end

function FG.membershipCause(store)
    return (type(store) == "table") and own(store).membershipCause or nil
end

function FG.membershipSidecar(x)
    return (type(x) == "table") and x.sc or nil
end

function FG.countOwned(store)
    return (type(store) == "table") and own(store).ownedCount or nil
end


-- ---------------------------------------------------------
-- Baselines
-- ---------------------------------------------------------

--- How many 2 m cells a legacy coarse cell covers, or nil if it does not cover a whole number
--- of them. Refusing is the point: a coarse grid that half-covers a fine cell has no honest
--- answer for that cell, and 10, 20 and 40 m all divide cleanly.
function FG.coarseCellSpan(coarseSize)
    if not isFinite(coarseSize) or coarseSize <= 0 then return nil end
    local n = coarseSize / FG.CELL_SIZE
    if not isInteger(n) then return nil end
    return math.floor(n)
end

--- THE FIELD IS PART OF THE IDENTITY. One coarse world cell can legitimately be imported by
--- two adjacent fields, because the coarse grid does not follow field boundaries; without the
--- field id the second import silently skipped its own entry and its cells read unknown. The
--- LAYER is not in the key because a store holds exactly one.
local function baselineKey(coarseSize, cgx, cgz, fieldId, layer)
    return coarseSize .. ":" .. cgx .. ":" .. cgz .. ":" .. writeInt(fieldId) .. ":" .. (layer or "")
end

--- The baseline answering for a cell: the FINEST one covering it whose field is the field that
--- currently owns the cell. Finer-over-coarser is only ever applied inside one field, which is
--- the ruling; across fields there is no precedence at all, because each source field is
--- clipped to the verified mask.
local function baselineAt(store, gx, gz)
    local owner = FG.membershipOf(store, gx, gz)
    if owner == nil then return nil end
    local best, bestSize = nil, nil
    for coarseSize, bag in pairs(store.baselineBySize) do
        local span = math.floor(coarseSize / FG.CELL_SIZE)
        local b = bag[baselineKey(coarseSize, math.floor(gx / span), math.floor(gz / span),
            owner, store.layer)]
        if b ~= nil and b.fieldId == owner then
            if bestSize == nil or coarseSize < bestSize then best, bestSize = b, coarseSize end
        end
    end
    return best
end

-- ---------------------------------------------------------
-- Values: exceptions over baselines, unknown distinct from zero
-- ---------------------------------------------------------

--- Write a 2 m cell that something really measured or applied on.
---
--- `intendedFieldId`, when given, is the field the CALLER believes it is working. A cell that
--- does not currently belong to that field is refused and keeps its old answer, which is the
--- brief's "refuse writes outside the intended field". Passing nothing keeps the old
--- behaviour for callers that have no field in hand.
---@return boolean
function FG.set(store, gx, gz, value, intendedFieldId)
    if type(store) ~= "table" or not FG.onGrid(store.geom, gx, gz) then return false end
    if not isFinite(value) then return false end
    if store.requireMembership and intendedFieldId == nil then return false end
    if intendedFieldId ~= nil then
        if not isInteger(intendedFieldId) then return false end
        if FG.membershipOf(store, gx, gz) ~= intendedFieldId then return false end
    end
    local t, lk = layerOf(store, "tiles", gx, gz, false)
    local fresh = (t == nil) or (t.values[lk] == nil)
    if fresh and overBudget(store, 1) then
        raiseBudgetFault(store, "EXCEPTION")
        return false
    end
    if not fresh then
        -- An overwrite is a fixed width in the packed record, so it adds no bytes to the budget.
        local previous = t.values[lk]
        if previous ~= value or (value == 0 and 1 / previous ~= 1 / value) then
            store.valueRevision = store.valueRevision + 1
        end
        t.values[lk] = value
        local reg = store.sc ~= nil and REG_OF[store.sc] or nil
        local fieldId = intendedFieldId or FG.membershipOf(store, gx, gz)
        if reg ~= nil and fieldId ~= nil and FG._displayMutationBatchDepth == 0 then
            local owner = SoilFineGridViewOwner
            if type(owner) == "table" and type(owner.onFineGridMutation) == "function" then
                pcall(owner.onFineGridMutation, reg, { { kind = "value", gx = gx, gz = gz,
                    layer = store.layer, value = value, fieldId = fieldId } })
            end
        end
        return true
    end
    local tx, tz, klk = FG.tileOf(gx, gz)
    local idx = tileIndex(tx, tz)
    local function apply()
        store.valueRevision = store.valueRevision + 1
        local nt = layerOf(store, "tiles", gx, gz, true)
        nt.n = nt.n + 1
        store.exceptionCount = store.exceptionCount + 1
        nt.values[klk] = value
    end
    local function undo()
        local ut = store.tiles[idx]
        ut.values[klk] = nil
        ut.n = ut.n - 1
        store.exceptionCount = store.exceptionCount - 1
        if ut.n == 0 then
            store.tiles[idx] = nil
            store.tileCount = store.tileCount - 1
        end
    end
    local written = guarded(store, 64, apply, undo)
    local reg = store.sc ~= nil and REG_OF[store.sc] or nil
    local fieldId = intendedFieldId or FG.membershipOf(store, gx, gz)
    if written and reg ~= nil and fieldId ~= nil and FG._displayMutationBatchDepth == 0 then
        local owner = SoilFineGridViewOwner
        if type(owner) == "table" and type(owner.onFineGridMutation) == "function" then
            pcall(owner.onFineGridMutation, reg, { { kind = "value", gx = gx, gz = gz,
                layer = store.layer, value = value, fieldId = fieldId } })
        end
    end
    return written
end


--- Read a cell. nil means UNKNOWN, never written and not inherited, and is deliberately not
--- the same answer as a measured 0.
function FG.get(store, gx, gz)
    if type(store) ~= "table" or not FG.onGrid(store.geom, gx, gz) then return nil end
    local t, lk = layerOf(store, "tiles", gx, gz, false)
    if t ~= nil and t.values[lk] ~= nil then return t.values[lk] end
    local b = baselineAt(store, gx, gz)
    if b ~= nil then return b.value end
    return nil
end

--- Has anything written or inherited this cell? `get() ~= nil` cannot answer for a measured 0,
--- which is why this is its own function.
function FG.isKnown(store, gx, gz)
    return FG.get(store, gx, gz) ~= nil
end

--- A real 2 m measurement or application, as opposed to a value inherited from a legacy record.
function FG.isMeasured(store, gx, gz)
    if type(store) ~= "table" or not FG.onGrid(store.geom, gx, gz) then return false end
    local t, lk = layerOf(store, "tiles", gx, gz, false)
    return t ~= nil and t.values[lk] ~= nil
end

--- Inherited from a coarse legacy record and NOT measured at 2 m. Carried so migration cannot
--- quietly present 10 m data as 2 m truth.
function FG.isDerived(store, gx, gz)
    if FG.isMeasured(store, gx, gz) then return false end
    return baselineAt(store, gx, gz) ~= nil
end

function FG.baselineFieldOf(store, gx, gz)
    local b = baselineAt(store, gx, gz)
    return b ~= nil and b.fieldId or nil
end

function FG.baselineLayerOf(store, gx, gz)
    local b = baselineAt(store, gx, gz)
    return b ~= nil and store.layer or nil
end

function FG.countExceptions(store)
    return (type(store) == "table") and store.exceptionCount or nil
end

function FG.countBaselines(store)
    return (type(store) == "table") and store.baselineCount or nil
end

function FG.countTiles(store)
    return (type(store) == "table") and store.tileCount or nil
end

--- How many cells answer non-nil.
---
--- EXACT, and deliberately computed rather than cached, because the baseline clip is applied
--- against a MUTABLE mask and a cached figure would quietly go stale. Its cost is the covered
--- AREA of the baselines plus the exceptions, so it is a diagnostic and a test instrument, not
--- something to call from a frame.
function FG.countKnown(store)
    if type(store) ~= "table" then return nil end
    local n, seen = 0, {}
    for _, b in ipairs(store.baselines) do
        local span = math.floor(b.coarseSize / FG.CELL_SIZE)
        for gx = b.cgx * span, b.cgx * span + span - 1 do
            for gz = b.cgz * span, b.cgz * span + span - 1 do
                local id = gx * 100000 + gz
                if not seen[id] and FG.get(store, gx, gz) ~= nil then
                    seen[id] = true
                    n = n + 1
                end
            end
        end
    end
    for _, t in pairs(store.tiles) do
        for lk in pairs(t.values) do
            local gx, gz = FG.cellOfTile(t.tx, t.tz, lk)
            local id = gx * 100000 + gz
            if not seen[id] then
                seen[id] = true
                n = n + 1
            end
        end
    end
    return n
end

-- ---------------------------------------------------------
-- The declared bound, and its visible fail-safe
-- ---------------------------------------------------------

function FG.entryBudget(store)
    return (type(store) == "table") and store.entryBudget or nil
end

function FG.setEntryBudget(store, n)
    if type(store) ~= "table" or not isInteger(n) or n < 0 then return false end
    if n > MAX_EXACT_INT then return false end
    if store.sc == nil then
        store.entryBudget = n
        return true
    end
    local old = store.entryBudget
    local grow = math.max(0, intDigits(n) - intDigits(old))
    return guarded(store, grow, function() store.entryBudget = n end, function() store.entryBudget = old end)
end

--- The bound on the DERIVED ownership index, separate from authored truth.
function FG.ownerBudget(store)
    return (type(store) == "table") and own(store).ownerBudget or nil
end

function FG.setOwnerBudget(store, n)
    if type(store) ~= "table" or not isInteger(n) or n < 0 then return false end
    if n > MAX_EXACT_INT then return false end
    local o = own(store)
    if o.ch == nil then
        o.ownerBudget = n
        return true
    end
    local old = o.ownerBudget
    local grow = math.max(0, intDigits(n) - intDigits(old))
    return guarded(o, grow * 22, function() o.ownerBudget = n end, function() o.ownerBudget = old end)
end


--- A store for GAMEPLAY, which refuses an unscoped write.
---
--- The Phase 2 boundary as a SETUP rather than a flag a test remembers to turn on: a production
--- caller asks for this, and a write with no verified field is refused from the first tick. The
--- plain newStore stays for Phase 1's own geometry rows and for migration, where there is no
--- field in hand yet.
function FG.newGameplayStore(geom, layer)
    local store, why = FG.newStore(geom, layer)
    if store == nil then return nil, why end
    store.requireMembership = true
    return store
end

function FG.isOverBudget(store)
    return (type(store) == "table") and (store.overBudget == true) or false
end

--- The visible record of an exceeded bound. Nothing is truncated or downsampled: the write is
--- refused, prior truth stays exactly as it was, and the store still serialises, because
--- losing the save would be a worse failure than refusing a write.
function FG.budgetFault(store)
    return (type(store) == "table") and store.fault or nil
end

-- ---------------------------------------------------------
-- Legacy import, per RULING-20261127-BARRY-SOIL-2M-LEGACY-OVERLAP
-- ---------------------------------------------------------
-- COLLECT, then validate, then apply everything or nothing. Collecting first is what makes the
-- result ORDER INDEPENDENT by construction rather than by remembering to sort.
--
-- The grid provenance requirement is not paperwork. Old XML writes `field(id).zone(i)#key`
-- (SoilFertilitySystem.lua:9826-9844) and NEVER writes the cell size, so the key's meaning
-- depends on whatever ZONE.CELL_SIZE was when it was written. Reading it back through the
-- CURRENT runtime constant, which :286-299 rewrites from the current map size, would
-- reinterpret a 4x save at 40 m on a 16x map and corrupt every migrated value silently. So the
-- size and the origin have to be PROVEN from named metadata or the field and layer are
-- quarantined.

local function quarantine(store, spec, reason)
    store.valueRevision = store.valueRevision + 1
    store.quarantined[#store.quarantined + 1] = {
        fieldId = type(spec) == "table" and spec.fieldId or nil,
        layer = type(spec) == "table" and spec.layer or nil,
        reason = reason,
    }
    return nil, reason
end

--- Open an import session for ONE field, ONE layer and ONE proven coarse grid.
---@return table|nil session, string|nil reason
function FG.beginImport(store, spec)
    if type(store) ~= "table" then return nil, "NO_STORE" end
    if type(spec) ~= "table" then return nil, "NO_SPEC" end
    -- The id is written into every baseline and unresolved record by writeInt and read back by
    -- canonInt, which only accepts what a double holds exactly, so the write side is bounded
    -- where the read side is.
    if not isInteger(spec.fieldId) or spec.fieldId <= 0 or spec.fieldId > MAX_EXACT_INT then
        return quarantine(store, spec, "FIELD_ID")
    end
    if not isText(spec.layer) then return quarantine(store, spec, "LAYER") end
    -- A store holds one layer, so an import for another one is refused rather than mixed in.
    if spec.layer ~= store.layer then return quarantine(store, spec, "LAYER_NOT_THIS_STORE") end
    if FG.coarseCellSpan(spec.coarseSize) == nil then
        return quarantine(store, spec, "COARSE_SIZE_UNPROVEN")
    end
    if spec.origin ~= "CENTRED" then return quarantine(store, spec, "ORIGIN_UNPROVEN") end
    if not isText(spec.gridSource, 128) then
        return quarantine(store, spec, "GRID_SOURCE_UNPROVEN")
    end
    return {
        -- BOUND TO THIS STORE. commitImport used to take a store and a session and never check
        -- they belonged together, so an N session committed into a P store wrote N's values and
        -- then labelled them P. George reproduced it in c5594a50.
        store = store, fieldId = spec.fieldId, layer = spec.layer,
        coarseSize = spec.coarseSize, origin = spec.origin, gridSource = spec.gridSource,
        records = {}, order = {}, conflict = nil,
    }
end

--- Collect one legacy cell. An identical duplicate coalesces; a disagreeing one marks the
--- session conflicted so the COMMIT refuses, whichever order they arrived in.
function FG.addLegacyCell(session, cgx, cgz, value)
    if type(session) ~= "table" then return false end
    if not isInteger(cgx) or not isInteger(cgz) or not isFinite(value) then
        session.conflict = session.conflict or "LEGACY_CELL_MALFORMED"
        return false
    end
    -- The session is one field and one layer, but the key is built the same way everywhere
    -- so a session key and a store key can never disagree about identity.
    local key = baselineKey(session.coarseSize, cgx, cgz, session.fieldId, session.layer)
    local prev = session.records[key]
    if prev ~= nil then
        if prev.value ~= value then
            -- Order independent on purpose: the reason names the CELL, not which arrived first.
            session.conflict = "EQUAL_RESOLUTION_CONFLICT:" .. key
        end
        return true
    end
    session.records[key] = { cgx = cgx, cgz = cgz, value = value }
    session.order[#session.order + 1] = key
    return true
end

--- Validate and apply, all or nothing.
---@return number|nil cellsApplied, string|nil reason
function FG.commitImport(store, session)
    if type(store) ~= "table" or type(session) ~= "table" then return nil, "NO_SESSION" end
    -- THE SESSION BELONGS TO ONE STORE AND ONE LAYER, checked before anything is mutated.
    if session.store ~= store then return nil, "SESSION_NOT_THIS_STORE" end
    if session.layer ~= store.layer then return nil, "SESSION_NOT_THIS_LAYER" end
    if session.conflict ~= nil then
        return quarantine(store, session, session.conflict)
    end
    local span = FG.coarseCellSpan(session.coarseSize)
    local geom = store.geom

    -- 1. every record on the grid, before anything is written
    for _, key in ipairs(session.order) do
        local r = session.records[key]
        local gx0, gz0 = r.cgx * span, r.cgz * span
        if not FG.onGrid(geom, gx0, gz0) or not FG.onGrid(geom, gx0 + span - 1, gz0 + span - 1) then
            return quarantine(store, session, "LEGACY_CELL_OFF_GRID:" .. key)
        end
    end

    -- 2. against the baselines this field and layer already hold: a FINER record may override
    --    a coarser one only when it lies WHOLLY inside it; a partial overlap refuses, and an
    --    equal-resolution disagreement refuses.
    for _, key in ipairs(session.order) do
        local r = session.records[key]
        local gx0, gz0 = r.cgx * span, r.cgz * span
        local gx1, gz1 = gx0 + span - 1, gz0 + span - 1
        for _, b in ipairs(store.baselines) do
            -- The store holds ONE layer, so every baseline in it is this layer's; the
            -- entries stopped carrying a layer field when that moved to the record
            -- header, and comparing against the absent field made this whole overlap
            -- check silently unreachable.
            if b.fieldId == session.fieldId then
                local bs = math.floor(b.coarseSize / FG.CELL_SIZE)
                local bx0, bz0 = b.cgx * bs, b.cgz * bs
                local bx1, bz1 = bx0 + bs - 1, bz0 + bs - 1
                local overlaps = not (gx1 < bx0 or gx0 > bx1 or gz1 < bz0 or gz0 > bz1)
                if overlaps then
                    local newInsideOld = gx0 >= bx0 and gx1 <= bx1 and gz0 >= bz0 and gz1 <= bz1
                    local oldInsideNew = bx0 >= gx0 and bx1 <= gx1 and bz0 >= gz0 and bz1 <= gz1
                    if session.coarseSize == b.coarseSize then
                        if b.value ~= r.value then
                            return quarantine(store, session,
                                "EQUAL_RESOLUTION_CONFLICT:" .. key)
                        end
                    elseif session.coarseSize < b.coarseSize then
                        if not newInsideOld then
                            return quarantine(store, session, "PARTIAL_OVERLAP:" .. key)
                        end
                    else
                        if not oldInsideNew then
                            return quarantine(store, session, "PARTIAL_OVERLAP:" .. key)
                        end
                    end
                end
            end
        end
    end

    -- 3. budget, before any mutation
    local fresh = 0
    for _, key in ipairs(session.order) do
        local r = session.records[key]
        local fullKey = baselineKey(session.coarseSize, r.cgx, r.cgz, session.fieldId,
            store.layer)
        if store.baselineBySize[session.coarseSize] == nil
            or store.baselineBySize[session.coarseSize][fullKey] == nil then
            fresh = fresh + 1
        end
    end
    if overBudget(store, fresh) then
        raiseBudgetFault(store, "BASELINE")
        return quarantine(store, session, "ENTRY_BUDGET_EXCEEDED")
    end

    -- 4. apply. CLIPPED to the verified mask: a covered cell owned by another field, or of
    --    unknown ownership, takes no value and is retained UNRESOLVED rather than guessed.
    -- On a registry the whole bundle is then MEASURED, and an import that would take it over
    -- the aggregate serialised budget is undone exactly and refused whole.
    local reg = store.sc and REG_OF[store.sc] or nil
    local snap = nil
    local before = nil
    if reg ~= nil then
        before = AG.measure(reg)
        reg.agg.batchCache = nil
        local keys = {}
        for cs in pairs(store.baselineBySize) do keys[cs] = true end
        snap = { nb = #store.baselines, nu = #store.unresolved, bc = store.baselineCount,
                 keys = keys, added = {} }
    end
    local applied, unresolved = 0, 0
    for _, key in ipairs(session.order) do
        local r = session.records[key]
        local bag = store.baselineBySize[session.coarseSize]
        if bag == nil then
            bag = {}
            store.baselineBySize[session.coarseSize] = bag
        end
        local fullKey = baselineKey(session.coarseSize, r.cgx, r.cgz, session.fieldId,
            store.layer)
        if bag[fullKey] == nil then
            store.valueRevision = store.valueRevision + 1
            local entry = {
                coarseSize = session.coarseSize, cgx = r.cgx, cgz = r.cgz, value = r.value,
                fieldId = session.fieldId, gridSource = session.gridSource,
            }
            bag[fullKey] = entry
            store.baselines[#store.baselines + 1] = entry
            store.baselineCount = store.baselineCount + 1
            if snap ~= nil then snap.added[#snap.added + 1] = { session.coarseSize, fullKey } end
        end
        local gx0, gz0 = r.cgx * span, r.cgz * span
        for gx = gx0, gx0 + span - 1 do
            for gz = gz0, gz0 + span - 1 do
                if FG.membershipOf(store, gx, gz) == session.fieldId then
                    applied = applied + 1
                else
                    unresolved = unresolved + 1
                end
            end
        end
    end
    if unresolved > 0 then
        store.valueRevision = store.valueRevision + 1
        store.unresolved[#store.unresolved + 1] = {
            fieldId = session.fieldId, layer = store.layer,
            reason = "NOT_OWNED_BY_SOURCE_FIELD", cells = unresolved,
        }
    end
    if reg ~= nil then
        local a = reg.agg
        local exact = FG.bundleBytes(reg)
        if exact > AG.limit(reg) and exact > before then
            for i = #store.baselines, snap.nb + 1, -1 do store.baselines[i] = nil end
            for i = #store.unresolved, snap.nu + 1, -1 do store.unresolved[i] = nil end
            store.baselineCount = snap.bc
            for _, ad in ipairs(snap.added) do
                local bag = store.baselineBySize[ad[1]]
                if bag ~= nil then bag[ad[2]] = nil end
            end
            for cs in pairs(store.baselineBySize) do
                if not snap.keys[cs] then store.baselineBySize[cs] = nil end
            end
            a.known, a.slack = before, 0
            AG.receipt(reg, exact)
            return quarantine(store, session, "AGGREGATE_BUDGET_EXCEEDED")
        end
        a.known, a.slack = exact, 0
    end
    return applied
end


function FG.unresolvedImports(store)
    return (type(store) == "table") and store.unresolved or nil
end

function FG.quarantinedImports(store)
    return (type(store) == "table") and store.quarantined or nil
end

-- ---------------------------------------------------------
-- Serialisation: canonical, length-declared, checksummed
-- ---------------------------------------------------------
-- Every section declares its count and every record is TERMINATED rather than separated, so
-- the body length is exactly linear in populated entries. The header declares the body and
-- previous lengths, so the parser can require FULL CONSUMPTION and reject trailing bytes,
-- which is the hole George found.

local function sortedTiles(bag)
    local order = {}
    for _, t in pairs(bag) do order[#order + 1] = t end
    table.sort(order, function(a, b)
        if a.tz ~= b.tz then return a.tz < b.tz end
        return a.tx < b.tx
    end)
    return order
end

local function tileBody(prefix, bag, fmt, conv)
    local out = {}
    for _, t in ipairs(sortedTiles(bag)) do
        out[#out + 1] = string.format("%s%d,%d:", prefix, t.tx, t.tz)
        local keys = {}
        for lk in pairs(t.values) do keys[#keys + 1] = lk end
        table.sort(keys)
        for _, lk in ipairs(keys) do
            local v = t.values[lk]
            if conv ~= nil then v = conv(v) end
            out[#out + 1] = string.format(fmt, lk, v)
        end
        out[#out + 1] = ";"
    end
    return table.concat(out)
end

-- Registry layer records carry the value tiles PACKED: a two character local key and the eleven
-- character unpadded base64 of the eight byte double. Every entry is therefore a fixed 13
-- characters, so a tile costs 14 + 13 * entries at most and the cost never depends on a value.
local function packedTileBody(bag)
    local out = {}
    for _, t in ipairs(sortedTiles(bag)) do
        out[#out + 1] = string.format("T%d,%d:", t.tx, t.tz)
        local keys = {}
        for lk in pairs(t.values) do keys[#keys + 1] = lk end
        table.sort(keys)
        for _, lk in ipairs(keys) do
            local hi, lo = math.floor(lk / 64), lk % 64
            out[#out + 1] = B64:sub(hi + 1, hi + 1) .. B64:sub(lo + 1, lo + 1)
                .. b64enc(FG.encodeDouble(t.values[lk]))
        end
        out[#out + 1] = ";"
    end
    return table.concat(out)
end

--- The exact serialised BODY bytes of one tile: a value tile of `count` entries is the tile
--- label, thirteen bytes per entry and a terminator; a membership tile is the tile label, the
--- fixed packed width for `channels` bits per cell and a terminator.
function FG.tileBytes(kind, tx, tz, count, channels)
    if not isInteger(tx) or not isInteger(tz) then return nil, "TILE_ARGS" end
    if kind == "value" then
        if not isInteger(count) or count < 1 or count > FG.TILE * FG.TILE then return nil, "TILE_ARGS" end
        return #string.format("T%d,%d:", tx, tz) + 13 * count + 1
    elseif kind == "membership" then
        if not isInteger(channels) or channels < 1 or channels > FG.MEMBERSHIP_MAX_CHANNELS then
            return nil, "MEMBERSHIP_CHANNELS"
        end
        return #string.format("O%d,%d:", tx, tz) + math.ceil(FG.TILE * FG.TILE * channels / 6) + 1
    end
    return nil, "TILE_KIND"
end

local LayerRecord = {}

function LayerRecord.baseline(b)
    return string.format("B%d,%d,%d,%s,%d:%s=%.17g;",
        b.coarseSize, b.cgx, b.cgz, writeInt(b.fieldId), #b.gridSource, b.gridSource, b.value)
end

function LayerRecord.unresolved(u)
    return string.format("U%s,%d,%d:%s;", writeInt(u.fieldId), u.cells, #u.reason, u.reason)
end

function LayerRecord.body(store)
    local reg = store.sc ~= nil
    local out = { reg and packedTileBody(store.tiles) or tileBody("T", store.tiles, "%d=%.17g,") }
    local bl = {}
    for _, b in ipairs(store.baselines) do bl[#bl + 1] = b end
    table.sort(bl, function(a, b)
        if a.coarseSize ~= b.coarseSize then return a.coarseSize < b.coarseSize end
        if a.cgz ~= b.cgz then return a.cgz < b.cgz end
        if a.cgx ~= b.cgx then return a.cgx < b.cgx end
        return a.fieldId < b.fieldId
    end)
    for _, b in ipairs(bl) do
        out[#out + 1] = LayerRecord.baseline(b)
    end
    -- A registry store has NO owner section: membership is the one shared sidecar.
    if not reg then out[#out + 1] = tileBody("O", store.owners, "%d=%s,", writeInt) end
    local un = {}
    for _, u in ipairs(store.unresolved) do un[#un + 1] = u end
    table.sort(un, function(a, b)
        if a.fieldId ~= b.fieldId then return a.fieldId < b.fieldId end
        if a.reason ~= b.reason then return a.reason < b.reason end
        return a.cells < b.cells
    end)
    for _, u in ipairs(un) do
        out[#out + 1] = LayerRecord.unresolved(u)
    end
    -- A registry store keeps its budget fault out of the saved bytes (the registry owns the
    -- visible refusal); a standalone store keeps the Phase 1 durable fault.
    local f = store.fault
    if f ~= nil and not reg then
        out[#out + 1] = string.format("F%d:%s,%d:%s,%s,%s;",
            #f.reason, f.reason, #tostring(f.what), tostring(f.what),
            writeInt(f.budget or 0), writeInt(f.at or 0))
    end
    return table.concat(out)
end

function LayerRecord.prefix(store, bodyBytes, previousBytes)
    local prefix
    if store.sc ~= nil then
        local sc = store.sc
        prefix = string.format(
            "%s|%s|ly=%d:%s|enc=packed|gen=%d|cm=%d|mv=%d|mg=%d|eb=%s|ob=%s|rm=%d|t=%d|b=%d|o=%d|u=%d|f=%d|len=%d|p=%d|",
            FG.RECORD_VERSION, store.fingerprint, #store.layer, store.layer, store.generation,
            store.committed and 1 or 0, sc.membershipVersion, sc.mg,
            writeInt(store.entryBudget), writeInt(sc.ownerBudget), store.requireMembership and 1 or 0,
            store.tileCount, store.baselineCount, 0, #store.unresolved, 0,
            bodyBytes, previousBytes)
    else
        prefix = string.format(
            "%s|%s|ly=%d:%s|gen=%d|cm=%d|mv=%d|eb=%s|ob=%s|rm=%d|t=%d|b=%d|o=%d|u=%d|f=%d|len=%d|p=%d|",
            FG.RECORD_VERSION, store.fingerprint, #store.layer, store.layer, store.generation,
            store.committed and 1 or 0, store.membershipVersion,
            store.entryBudget, store.ownerBudget, store.requireMembership and 1 or 0,
            store.tileCount, store.baselineCount, store.ownerTileCount, #store.unresolved,
            store.fault ~= nil and 1 or 0,
            bodyBytes, previousBytes)
    end
    return prefix
end

function LayerRecord.header(store, body, prev)
    local prefix = LayerRecord.prefix(store, #body, #prev)
    return prefix .. "sum=" .. FG.checksum(prefix .. body .. prev) .. "|"
end

--- Serialise the store. `withoutPrevious` omits the rollback copy, which is how exactly one
--- previous generation is carried instead of a chain of nested ones.
function FG.serialise(store, withoutPrevious)
    if type(store) ~= "table" then return nil, "NO_STORE" end
    local body = LayerRecord.body(store)
    local prev = (not withoutPrevious) and (store.previous or "") or ""
    return LayerRecord.header(store, body, prev) .. body .. prev
end

function FG.headerBytes(store)
    if type(store) ~= "table" then return nil end
    local body = LayerRecord.body(store)
    return #LayerRecord.header(store, body, store.previous or "")
end

-- The header is matched in two steps because the LAYER is length-prefixed and so cannot be
-- expressed as one capture: first the fixed prefix up to the layer length, then the layer
-- itself, then the fixed remainder. Length-prefixing it is what lets a layer name contain any
-- byte without being able to run into the next field.
local HEADER_HEAD = "^([^|]+)|([^|]+)|ly=(%d+):()"
local function tailPattern(withEnc, withMg)
    return "^" .. (withEnc and "|enc=([^|]*)" or "") .. "|gen=(%d+)|cm=([01])|mv=(%d+)"
        .. (withMg and "|mg=(%d+)" or "")
        .. "|eb=(%d+)|ob=(%d+)|rm=([01])|t=(%d+)|b=(%d+)|o=(%d+)|u=(%d+)|f=([01])|len=(%d+)|p=(%d+)|()sum=(%x%x%x%x%x%x%x%x)|()"
end
local TAIL_VARIANTS = {
    { enc = false, mg = false, pattern = tailPattern(false, false) },
    { enc = true, mg = true, pattern = tailPattern(true, true) },
    { enc = true, mg = false, pattern = tailPattern(true, false) },
    { enc = false, mg = true, pattern = tailPattern(false, true) },
}

local function matchTail(blob, at)
    for _, v in ipairs(TAIL_VARIANTS) do
        local c = { blob:match(v.pattern, at) }
        if c[1] ~= nil then
            local i = 1
            local out = {}
            if v.enc then out.enc = c[i]; i = i + 1 end
            out.gen, out.cm, out.mv = c[i], c[i + 1], c[i + 2]
            i = i + 3
            if v.mg then out.mg = c[i]; i = i + 1 end
            out.eb, out.ob, out.rm = c[i], c[i + 1], c[i + 2]
            out.nt, out.nb, out.no, out.nu, out.nf = c[i + 3], c[i + 4], c[i + 5], c[i + 6], c[i + 7]
            out.blen, out.plen, out.sumStart, out.sum, out.headerLen = c[i + 8], c[i + 9], c[i + 10], c[i + 11], c[i + 12]
            return out
        end
    end
    return nil
end

--- Read a record back, or refuse with a reason. THE WHOLE RECORD OR NONE OF IT.
---
--- Refused on: an unrecognised version, another geometry's fingerprint, a length that does not
--- account for every byte, a failed checksum, a malformed or incomplete entry, a non-numeric
--- value, an out-of-grid entry, a duplicate tile or cell identity, a noncanonical ordering, a
--- count mismatch, or a previous generation that does not itself validate. Each of those was
--- either accepted outright or silently skipped before the correction.
---@return table|nil store, string|nil reason
---@param expectLayer string|nil  when given, a record for another layer is REFUSED
function FG.parse(geom, blob, expectLayer, insidePrevious)
    if type(geom) ~= "table" then return nil, "NO_GEOMETRY" end
    if type(blob) ~= "string" or blob == "" then return nil, "NO_RECORD" end
    local ver, fingerprint, llen, afterLy = blob:match(HEADER_HEAD)
    if ver == nil then return nil, "MALFORMED_HEADER" end
    if ver ~= FG.RECORD_VERSION then return nil, "RECORD_VERSION:" .. ver end
    if fingerprint ~= geom.fingerprint then return nil, "GEOMETRY_MISMATCH" end
    -- A LENGTH PREFIX IS A NUMBER IN THE RECORD, so the canonical-spelling rule applies to it
    -- exactly as it does to a count. `ly=07:default` parsed while the writer emits `ly=7`, so
    -- two byte strings described one state again - the same defect as the padded cell key, in
    -- the fields that say how long the next field is. George found these four after the counts
    -- were already covered, which is why the recheck below is by enumeration and not by memory.
    llen = canonInt(llen)
    if llen == nil or llen <= 0 or afterLy + llen - 1 > #blob then
        return nil, "MALFORMED_LAYER"
    end
    local layer = blob:sub(afterLy, afterLy + llen - 1)
    if #layer ~= llen then return nil, "MALFORMED_LAYER" end
    if expectLayer ~= nil and layer ~= expectLayer then return nil, "LAYER_MISMATCH" end
    local tail = matchTail(blob, afterLy + llen)
    if tail == nil then return nil, "MALFORMED_HEADER" end
    local enc, mg = tail.enc, tail.mg
    local gen, cm, mv, eb, ob, rm, nt, nb, no, nu, nf, blen, plen, sumStart, sum, headerLen =
        tail.gen, tail.cm, tail.mv, tail.eb, tail.ob, tail.rm, tail.nt, tail.nb, tail.no, tail.nu,
        tail.nf, tail.blen, tail.plen, tail.sumStart, tail.sum, tail.headerLen
    headerLen = headerLen - 1
    -- Every header number in its canonical spelling, or the record is refused: `t=01` and
    -- `t=1` must not both describe one tile.
    for _, txt in ipairs({ gen, mv, mg or "0", eb, ob, nt, nb, no, nu, blen, plen }) do
        if canonInt(txt) == nil then return nil, "NONCANONICAL_HEADER_NUMBER" end
    end
    blen, plen = tonumber(blen), tonumber(plen)
    if headerLen + blen + plen ~= #blob then return nil, "LENGTH_MISMATCH" end
    local body = blob:sub(headerLen + 1, headerLen + blen)
    local prev = blob:sub(headerLen + blen + 1)
    -- Everything before the sum: the version, the fingerprint, the layer and every declared
    -- flag, count and length, then the body and the previous generation.
    if FG.checksum(blob:sub(1, sumStart - 1) .. body .. prev) ~= sum then
        return nil, "CHECKSUM"
    end
    if insidePrevious and plen > 0 then return nil, "NESTED_PREVIOUS" end
    -- THE RECORD SAYS WHAT IT IS. A standalone Phase 1 record carries neither `enc` nor `mg` and
    -- is text. A registry-bound record carries BOTH, and `enc=packed` is the only flavour there
    -- is. Anything else, or one without the other, is refused here and the body is never looked
    -- at to decide.
    if enc ~= nil or mg ~= nil then
        if enc ~= "packed" then return nil, "RECORD_FLAVOUR" end
        if mg == nil then return nil, "MEMBERSHIP_BINDING" end
    end
    if mg ~= nil and (no ~= "0" or nf ~= "0") then return nil, "REGISTRY_RECORD_SECTIONS" end

    local store = FG.newStore(geom, layer)
    if store == nil then return nil, "LAYER" end
    if mg ~= nil then
        local stub = newSidecar(geom, 8)
        stub.mg = tonumber(mg)
        attach(store, stub)
    end
    store.generation = tonumber(gen)
    store.committed = (cm == "1")
    own(store).membershipVersion = tonumber(mv)
    -- The configured bound and the requirement flag are RESTORED, not reset to the default.
    store.entryBudget = tonumber(eb)
    own(store).ownerBudget = tonumber(ob)
    store.requireMembership = (rm == "1")

    local pos = 1
    local function parseTileSection(prefix, count, apply)
        -- STRICTLY ASCENDING, which is both the canonical-order rule AND the duplicate check.
        -- Without the ordering rule a record could carry one state in several orders, so a
        -- byte comparison would stop being an equality test. And because the order must be
        -- strictly ascending, a repeated identity is always <= the last one and is refused by
        -- the same test: a separate `seen` set here could never fire. The mutation control is
        -- what proved that, by removing the duplicate check and finding no row noticed.
        local lastTid = -1
        for _ = 1, count do
            local tx, tz, rest = body:match("^" .. prefix .. "(%-?%d+),(%-?%d+):()", pos)
            if tx == nil then return "MALFORMED_TILE" end
            -- The TILE COORDINATES need the canonical-spelling rule as much as the cell keys
            -- do; `T00,0` parsed as tile 0 and re-serialised as `T0,0`, which is the same two
            -- representations of one state the rule exists to prevent.
            tx, tz = canonInt(tx), canonInt(tz)
            if tx == nil or tz == nil then return "NONCANONICAL_TILE_NUMBER" end
            local tid = tileIndex(tx, tz)
            if tid <= lastTid then return "NONCANONICAL_TILE_ORDER" end
            lastTid = tid
            pos = rest
            local lastLk = -1
            while body:sub(pos, pos) ~= ";" do
                if pos > #body then return "UNTERMINATED_TILE" end
                local lk, val, nxt = body:match("^(%d+)=([^,]*),()", pos)
                if lk == nil then return "MALFORMED_CELL" end
                lk = canonInt(lk)
                if lk == nil or lk < 0 or lk > (FG.TILE * FG.TILE - 1) then
                    return "CELL_KEY_RANGE"
                end
                -- Strictly ascending, so a duplicate cell key is refused by the same test; see
                -- the note above for why a separate `seen` set was removed.
                if lk <= lastLk then return "NONCANONICAL_CELL_ORDER" end
                lastLk = lk
                local gx, gz = FG.cellOfTile(tx, tz, lk)
                if not FG.onGrid(geom, gx, gz) then return "CELL_OFF_GRID" end
                local why = apply(gx, gz, val)
                if why ~= nil then return why end
                pos = nxt
            end
            pos = pos + 1
        end
        return nil
    end

    local function parsePackedTileSection(prefix, count, apply)
        local lastTid = -1
        for _ = 1, count do
            local tx, tz, rest = body:match("^" .. prefix .. "(%-?%d+),(%-?%d+):()", pos)
            if tx == nil then return "MALFORMED_TILE" end
            tx, tz = canonInt(tx), canonInt(tz)
            if tx == nil or tz == nil then return "NONCANONICAL_TILE_NUMBER" end
            local tid = tileIndex(tx, tz)
            if tid <= lastTid then return "NONCANONICAL_TILE_ORDER" end
            lastTid = tid
            pos = rest
            local lastLk = -1
            while body:sub(pos, pos) ~= ";" do
                if pos > #body then return "UNTERMINATED_TILE" end
                local ent = body:sub(pos, pos + 12)
                if #ent ~= 13 then return "MALFORMED_CELL" end
                local hi, lo = B64IDX[ent:sub(1, 1)], B64IDX[ent:sub(2, 2)]
                if hi == nil or lo == nil then return "MALFORMED_CELL" end
                local lk = hi * 64 + lo
                if lk > (FG.TILE * FG.TILE - 1) then return "CELL_KEY_RANGE" end
                if lk <= lastLk then return "NONCANONICAL_CELL_ORDER" end
                lastLk = lk
                local raw = b64dec(ent:sub(3))
                if raw == nil or #raw ~= 8 or b64enc(raw) ~= ent:sub(3) then return "MALFORMED_VALUE" end
                local v = FG.decodeDouble(raw)
                if v == nil then return "MALFORMED_VALUE" end
                local gx, gz = FG.cellOfTile(tx, tz, lk)
                if not FG.onGrid(geom, gx, gz) then return "CELL_OFF_GRID" end
                local why = apply(gx, gz, v)
                if why ~= nil then return why end
                pos = pos + 13
            end
            pos = pos + 1
        end
        return nil
    end
    local tSection = (mg ~= nil) and parsePackedTileSection or parseTileSection
    local why = tSection("T", tonumber(nt), function(gx, gz, val)
        local v = val
        if type(val) ~= "number" then v = canonNum(val) end
        if v == nil or not isFinite(v) then return "MALFORMED_VALUE" end
        store.exceptionCount = store.exceptionCount + 1
        local t, lk = layerOf(store, "tiles", gx, gz, true)
        if t.values[lk] == nil then t.n = t.n + 1 end
        t.values[lk] = v
        return nil
    end)
    if why ~= nil then return nil, why end

    -- THE PARSER MUST ENFORCE THE WRITER'S SORT, not merely the writer apply it. T and O had
    -- their order checked from the start and B and U did not, so two correctly checksummed
    -- baseline records in the opposite order parsed and then re-serialised to different bytes.
    -- The tuple here is exactly bodyOf's: (coarseSize, cgz, cgx, fieldId), strictly ascending,
    -- because an EQUAL tuple is the duplicate case and has its own refusal below.
    local seenBaseline = {}
    local lastB = nil
    for _ = 1, tonumber(nb) do
        local cs, cgx, cgz, fid, glen, rest2 = body:match("^B(%d+),(%-?%d+),(%-?%d+),(%d+),(%d+):()", pos)
        if cs == nil then return nil, "MALFORMED_BASELINE" end
        cs, cgx, cgz, fid, glen = canonInt(cs), canonInt(cgx), canonInt(cgz), canonInt(fid),
            canonInt(glen)
        if cs == nil or cgx == nil or cgz == nil or fid == nil or glen == nil then
            return nil, "NONCANONICAL_BASELINE_NUMBER"
        end
        local gsrc = body:sub(rest2, rest2 + glen - 1)
        if #gsrc ~= glen then return nil, "MALFORMED_BASELINE_SOURCE" end
        local val, rest3 = body:match("^=([^;]+);()", rest2 + glen)
        if val == nil then return nil, "MALFORMED_BASELINE_VALUE" end
        local v = canonNum(val)
        if v == nil then return nil, "MALFORMED_BASELINE_VALUE" end
        if FG.coarseCellSpan(cs) == nil then return nil, "BASELINE_COARSE_SIZE" end
        local span = math.floor(cs / FG.CELL_SIZE)
        -- BOTH corners, as the import checks. Checking only the top-left admitted a record
        -- whose baseline extended past the far edge of the map, which import would have
        -- refused outright.
        if not FG.onGrid(geom, cgx * span, cgz * span)
            or not FG.onGrid(geom, cgx * span + span - 1, cgz * span + span - 1) then
            return nil, "BASELINE_OFF_GRID"
        end
        local key = baselineKey(cs, cgx, cgz, fid, layer)
        if seenBaseline[key] then return nil, "DUPLICATE_BASELINE" end
        seenBaseline[key] = true
        -- Duplicate is checked FIRST, above, so its own reason survives; this catches every
        -- other misordering.
        local thisB = { cs, cgz, cgx, fid }
        if lastB ~= nil then
            local ordered = false
            for i = 1, 4 do
                if thisB[i] ~= lastB[i] then
                    ordered = thisB[i] > lastB[i]
                    break
                end
            end
            if not ordered then return nil, "NONCANONICAL_BASELINE_ORDER" end
        end
        lastB = thisB
        local entry = { coarseSize = cs, cgx = cgx, cgz = cgz, value = v, fieldId = fid,
                        gridSource = gsrc }
        store.baselines[#store.baselines + 1] = entry
        store.baselineCount = store.baselineCount + 1
        store.baselineBySize[cs] = store.baselineBySize[cs] or {}
        store.baselineBySize[cs][key] = entry
        pos = rest3
    end

    why = parseTileSection("O", tonumber(no), function(gx, gz, val)
        local fid = canonInt(val)
        if fid == nil or fid <= 0 then return "MALFORMED_OWNER" end
        store.ownedCount = store.ownedCount + 1
        local t, lk = layerOf(store, "owners", gx, gz, true)
        if t.values[lk] == nil then t.n = t.n + 1 end
        t.values[lk] = fid
        return nil
    end)
    if why ~= nil then return nil, why end

    -- U carries the writer's tuple (fieldId, reason, cells), NON-decreasing rather than
    -- strictly ascending: two imports for one field that leave the same count unresolved for
    -- the same reason are a legitimate pair, and because such entries are byte-identical their
    -- relative order cannot change the record.
    local lastU = nil
    for _ = 1, tonumber(nu) do
        local fid, cells, rlen, rest2 = body:match("^U(%d+),(%d+),(%d+):()", pos)
        if fid == nil then return nil, "MALFORMED_UNRESOLVED" end
        rlen = canonInt(rlen)
        if rlen == nil then return nil, "NONCANONICAL_UNRESOLVED_LENGTH" end
        local reason = body:sub(rest2, rest2 + rlen - 1)
        if #reason ~= rlen then return nil, "MALFORMED_UNRESOLVED" end
        if body:sub(rest2 + rlen, rest2 + rlen) ~= ";" then return nil, "MALFORMED_UNRESOLVED" end
        if canonInt(fid) == nil or canonInt(cells) == nil then
            return nil, "NONCANONICAL_UNRESOLVED_NUMBER"
        end
        local thisU = { tonumber(fid), reason, tonumber(cells) }
        if lastU ~= nil then
            local cmp = 0
            for i = 1, 3 do
                if thisU[i] ~= lastU[i] then
                    cmp = (thisU[i] > lastU[i]) and 1 or -1
                    break
                end
            end
            if cmp < 0 then return nil, "NONCANONICAL_UNRESOLVED_ORDER" end
        end
        lastU = thisU
        store.unresolved[#store.unresolved + 1] = {
            fieldId = tonumber(fid), layer = store.layer, cells = tonumber(cells),
            reason = reason,
        }
        pos = rest2 + rlen + 1
    end

    -- The durable fault, so a refusal the player was shown is still there after a reload.
    for _ = 1, tonumber(nf) do
        local rlen, rest = body:match("^F(%d+):()", pos)
        if rlen == nil then return nil, "MALFORMED_FAULT" end
        rlen = canonInt(rlen)
        if rlen == nil then return nil, "NONCANONICAL_FAULT_LENGTH" end
        local reason = body:sub(rest, rest + rlen - 1)
        if #reason ~= rlen then return nil, "MALFORMED_FAULT" end
        local wlen, rest2 = body:match("^,(%d+):()", rest + rlen)
        if wlen == nil then return nil, "MALFORMED_FAULT" end
        wlen = canonInt(wlen)
        if wlen == nil then return nil, "NONCANONICAL_FAULT_LENGTH" end
        local what = body:sub(rest2, rest2 + wlen - 1)
        if #what ~= wlen then return nil, "MALFORMED_FAULT" end
        local budget, at, rest3 = body:match("^,(%-?%d+),(%-?%d+);()", rest2 + wlen)
        if budget == nil then return nil, "MALFORMED_FAULT" end
        if canonInt(budget) == nil or canonInt(at) == nil then
            return nil, "NONCANONICAL_FAULT_NUMBER"
        end
        store.fault = { reason = reason, what = what,
                        budget = tonumber(budget), at = tonumber(at) }
        store.overBudget = true
        pos = rest3
    end

    -- FULL CONSUMPTION. Anything left over is a record this parser does not understand, and
    -- accepting the part it does understand is how corrupt saved truth gets adopted.
    if pos ~= #body + 1 then return nil, "TRAILING_BODY_BYTES" end

    if plen > 0 then
        -- Validated INDEPENDENTLY, so a corrupt rollback copy is found at load rather than at
        -- the moment it is needed.
        local ok, whyPrev = FG.parse(geom, prev, store.layer, true)
        if ok == nil then return nil, "PREVIOUS_INVALID:" .. tostring(whyPrev) end
        -- A NESTED PREVIOUS DECLARES AND KEEPS ITS OWN FLAVOUR; it cannot borrow the outer one.
        if (ok.sc ~= nil) ~= (store.sc ~= nil) then
            return nil, "PREVIOUS_INVALID:RECORD_FLAVOUR"
        end
        store.previous = prev
    end
    return store
end

-- ---------------------------------------------------------
-- Generations: commit, open, roll back
-- ---------------------------------------------------------
-- No atomic game-save API is established by this source work, so what is claimed is narrower
-- and checkable: the RECORD carries enough to tell a committed generation from an interrupted
-- one and to recover the last committed truth. Nothing here asserts the engine writes files
-- atomically.

function FG.isCommitted(store)
    return (type(store) == "table") and (store.committed == true) or false
end

--- Mark this generation complete.
function FG.commitGeneration(store)
    if type(store) ~= "table" then return nil, "NO_STORE" end
    store.committed = true
    return store
end

--- Open the next generation, keeping the current one whole as serialised BYTES.
---
--- Bytes, not a live table, because a table could be changed afterwards by a later write. The
--- snapshot is taken WITHOUT its own previous, so exactly one generation of rollback is
--- carried and a long-lived save cannot grow a chain.
---@return table|nil newStore, string|nil reason
function FG.beginGeneration(store)
    if type(store) ~= "table" then return nil, "NO_STORE" end
    if not store.committed then return nil, "CURRENT_NOT_COMMITTED" end
    local snapshot, why = FG.serialise(store, true)
    if snapshot == nil then return nil, why or "SERIALISE_FAILED" end
    local opened = FG.parse(store.geom, snapshot, store.layer)
    if opened == nil then return nil, "SNAPSHOT_NOT_READABLE" end
    if store.sc ~= nil then attach(opened, store.sc) end
    opened.generation = store.generation + 1
    opened.committed = false
    opened.previous = snapshot
    return opened
end

--- The complete previous generation's record, or nil when this is the first.
function FG.previousGeneration(store)
    return (type(store) == "table") and store.previous or nil
end

--- Read a record and return the generation that is actually trustworthy.
---
--- A current generation that was never committed is an INTERRUPTED write, so the last
--- committed generation is returned instead and the caller is told it was rolled back. The
--- rolled-back store reports the generation it really is, so a mixed state cannot be mistaken
--- for a current one.
---@return table|nil store, string|nil state  "CURRENT" or "ROLLED_BACK"
function FG.recoverCommitted(geom, blob)
    local store, why = FG.parse(geom, blob)
    if store == nil then return nil, why end
    if store.committed then return store, "CURRENT" end
    if store.sc ~= nil then return nil, "BUNDLE_ROLLBACK_ONLY" end
    local prev = store.previous
    if type(prev) ~= "string" or prev == "" then return nil, "NO_COMMITTED_GENERATION" end
    local rolled, whyPrev = FG.parse(geom, prev, store.layer, true)
    if rolled == nil then return nil, "PREVIOUS_INVALID:" .. tostring(whyPrev) end
    -- PARSEABLE IS NOT COMMITTED. This used to return any readable previous record as
    -- ROLLED_BACK, so a store could be handed back a generation that was itself never
    -- committed and told it was the trustworthy one. The relationship is checked too: the
    -- previous generation must be exactly one behind the interrupted current one, or the pair
    -- is not a generation and its rollback, whatever each one parses as.
    if not rolled.committed then return nil, "PREVIOUS_NOT_COMMITTED" end
    if rolled.generation ~= store.generation - 1 then
        return nil, "PREVIOUS_GENERATION_MISMATCH"
    end
    return rolled, "ROLLED_BACK"
end

-- ---------------------------------------------------------
-- Measured cost, for the bound
-- ---------------------------------------------------------

--- Measured serialised bytes for ONE fully populated tile of exceptions, or nil when the store
--- is not made of full equal-cost tiles.
---
--- A unit cost with a precondition, deliberately: the 16 km figure is populated tiles times
--- this number, and that multiplication is only honest if the thing multiplied was measured on
--- a full tile. A BYTE figure, not a heap figure; the header says why no heap figure exists.
function FG.measuredBytesPerFullTile(store)
    if type(store) ~= "table" or store.tileCount <= 0 then return nil end
    if store.baselineCount > 0 or (own(store).ownerTileCount or 0) > 0 then return nil end
    local full = FG.TILE * FG.TILE
    for _, t in pairs(store.tiles) do
        if t.n ~= full then return nil end
    end
    local body = #LayerRecord.body(store)
    if body % store.tileCount ~= 0 then return nil end
    return body / store.tileCount
end

--- Measured serialised bytes for ONE baseline entry, or nil when they are not equal cost.
--- This is the number that makes migration cost proportional to the LEGACY RECORD COUNT.
function FG.measuredBytesPerBaseline(store)
    if type(store) ~= "table" or store.baselineCount <= 0 then return nil end
    local keep = store.tiles
    local saveOwners, saveUnresolved = store.owners, store.unresolved
    store.tiles, store.owners, store.unresolved = {}, {}, {}
    local body = #LayerRecord.body(store)
    store.tiles, store.owners, store.unresolved = keep, saveOwners, saveUnresolved
    if body % store.baselineCount ~= 0 then return nil end
    return body / store.baselineCount
end

-- ---------------------------------------------------------
-- The registry: one store per carrier layer, one shared membership sidecar, one permission
-- revision and one aggregate byte budget for the whole set.
--
-- WHO IS A CARRIER is not decided here. It is the AuthorityDisposition inventory's own
-- predicate, so the set of stores cannot drift from the set the inventory classifies as
-- fine-authority layers. src/main.lua sources that inventory before this file; if it is absent
-- (or lacks the predicate) a registry is REFUSED with NO_INVENTORY, never built from a guess.
-- ---------------------------------------------------------
local function isCarrierRow(row)
    return AuthorityDisposition.getsFineGridStore(row)
end

local function inventoryAvailable()
    return type(AuthorityDisposition) == "table"
        and type(AuthorityDisposition.getsFineGridStore) == "function"
end

local DEFAULT_CHANNELS = 8
local MAX_CHANNELS = FG.MEMBERSHIP_MAX_CHANNELS

-- The aggregate limit is a serialized-capacity bound, not the number of map cells
-- multiplied by an assumed number of bytes. A packed value cell costs 13 bytes and
-- each populated value tile adds its label and terminator. Membership is a fixed-width
-- bit stream per occupied tile. One prior committed generation is retained in the
-- current record, so reserve two complete copies. The envelope reserve covers each
-- canonical header (including maximum-width exact integers and the previous-length
-- field); it is not allocated in memory.
--
-- The per-layer exception/baseline entry cap remains the existing 4,000,000. This
-- capacity calculation is for the ordinary per-cell migration/write shape. Larger
-- variable-length baseline/unresolved images still pass through the same exact
-- aggregate check and refuse transactionally if they exceed the declared byte cap.
local AGGREGATE_RECORD_ENVELOPE = 512

local function aggregateBudgetFor(geom, layerCount, channels)
    if type(geom) ~= "table" or not isInteger(layerCount) or layerCount < 0
        or layerCount > MAX_EXACT_INT or not isInteger(channels) or channels < 1
        or channels > MAX_CHANNELS or not isInteger(geom.dim) or geom.dim < 1
        or not isInteger(geom.tileDim) or geom.tileDim < 1
        or geom.dim ~= geom.tileDim * FG.TILE then return nil end
    local cells, tiles = FG.cellCount(geom), FG.tileCount(geom)
    if not isInteger(cells) or not isInteger(tiles) or cells > MAX_EXACT_INT
        or tiles > MAX_EXACT_INT then return nil end
    local entries = math.min(cells, FG.DEFAULT_ENTRY_BUDGET)
    local valueTiles = math.min(tiles, entries)
    local sideTiles = math.min(tiles, cells)
    local maxCoord = math.max(0, geom.tileDim - 1)
    local valueTileLabel = #string.format("T%d,%d:", maxCoord, maxCoord) + 1
    local sideTileBytes = #string.format("O%d,%d:", maxCoord, maxCoord)
        + math.ceil(FG.TILE * FG.TILE * channels / 6) + 1
    -- Force double arithmetic also in test runtimes with 32-bit integer arithmetic.
    -- The complete multi-layer bound can exceed 2^31 even on a standard map.
    local valueBody = entries * 13.0 + valueTiles * valueTileLabel
    local sideBody = sideTiles * 1.0 * sideTileBytes
    local memberCount = layerCount + 1 -- shared membership plus each registered layer
    local oneGeneration = sideBody + AGGREGATE_RECORD_ENVELOPE
        + layerCount * (valueBody + AGGREGATE_RECORD_ENVELOPE)
    -- A one-generation snapshot is duplicated once as rollback state. Add a small
    -- arithmetic margin for the outer previous-length fields in all member headers.
    return 2 * oneGeneration + memberCount * 16
end

FG.aggregateBudgetFor = aggregateBudgetFor

-- The persisted hold is a two-bit set: 1 = migration reopened (an unshipped g3 record was found),
-- 2 = a recovery rolled the whole bundle back.
local HOLD = {}
function HOLD.has(h, bit)
    if bit == 1 then return h % 2 == 1 end
    return h >= 2
end
function HOLD.set(h, bit) if HOLD.has(h, bit) then return h end return h + bit end
function HOLD.clear(h, bit) if HOLD.has(h, bit) then return h - bit end return h end
function HOLD.merge(a, b)
    local r = a
    if HOLD.has(b, 1) then r = HOLD.set(r, 1) end
    if HOLD.has(b, 2) then r = HOLD.set(r, 2) end
    return r
end

local function isRegistry(reg)
    return type(reg) == "table" and type(reg.stores) == "table" and type(reg.sc) == "table"
end

function FG.newAuthorityStores(geom, rows, opts)
    if type(geom) ~= "table" then return nil, "NO_GEOMETRY" end
    local ch = DEFAULT_CHANNELS
    if opts ~= nil then
        if type(opts) ~= "table" then return nil, "OPTIONS" end
        if opts.membershipChannels ~= nil then
            ch = opts.membershipChannels
            if not isInteger(ch) or ch < 1 or ch > MAX_CHANNELS then
                return nil, "MEMBERSHIP_CHANNELS"
            end
        end
    end
    if not inventoryAvailable() then return nil, "NO_INVENTORY" end
    if rows == nil then rows = AuthorityDisposition.rows end
    if type(rows) ~= "table" then return nil, "NO_INVENTORY" end
    local sc = newSidecar(geom, ch)
    local reg = {
        geom = geom, stores = {}, layers = {}, migration = { reopened = false, discovered = {} },
        sc = sc, perm = 0,
        agg = { budget = 0, known = nil, slack = 0, fault = nil },
    }
    REG_OF[sc] = reg
    local seen = {}
    for _, row in ipairs(rows) do
        if seen[row.name] then return nil, "DUPLICATE_ROW:" .. tostring(row.name) end
        seen[row.name] = true
        if isCarrierRow(row) then
            local s = FG.newGameplayStore(geom, row.name)
            if s == nil then return nil, "STORE" end
            attach(s, sc)
            reg.stores[row.name] = s
            reg.layers[#reg.layers + 1] = row.name
        end
    end
    table.sort(reg.layers)
    reg.agg.budget = aggregateBudgetFor(geom, #reg.layers, ch)
    if reg.agg.budget == nil then return nil, "AGGREGATE_BUDGET_UNAVAILABLE" end
    return reg
end

--- ONE sidecar transition for all twenty layers, so nothing can be left half-dropped.
function FG.invalidateMembershipAll(reg, cause)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    return FG.invalidateMembership(reg.sc, cause)
end

-- Parcel witnesses account for each live permission notification. A
-- revision change outside that path cannot be attributed to another parcel.
HOLD.parcelPermissions = setmetatable({}, { __mode = "k" })

function FG.pinParcelPermission(reg, farmlandId)
    if not isRegistry(reg) or reg.permissionFault ~= nil or not isInteger(farmlandId) or farmlandId < 1 then
        return nil
    end
    local scope = HOLD.parcelPermissions[reg]
    if scope == nil or scope.revision ~= reg.perm then
        scope = { revision = reg.perm, parcels = setmetatable({}, { __mode = "v" }) }
        HOLD.parcelPermissions[reg] = scope
    end
    local token = scope.parcels[farmlandId] or {}
    scope.parcels[farmlandId] = token
    local retired = false
    return function()
        if retired then return false end
        retired = HOLD.parcelPermissions[reg] ~= scope or scope.revision ~= reg.perm
            or reg.permissionFault ~= nil or not isRegistry(reg) or scope.parcels[farmlandId] ~= token
        return not retired
    end
end

function FG.notePermissionChange(reg, farmlandId)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    if reg.permissionFault ~= nil then return nil, "PERMISSION_HELD" end
    if not isInteger(farmlandId) or farmlandId < 1 then return nil, "FARMLAND_ID" end
    if reg.perm >= MAX_EXACT_INT then return nil, "PERMISSION_REVISION_LIMIT" end
    local scope = HOLD.parcelPermissions[reg]
    if scope ~= nil then
        if scope.revision == reg.perm then
            scope.parcels[farmlandId] = nil
            scope.revision = reg.perm + 1
        else
            HOLD.parcelPermissions[reg] = nil
        end
    end
    reg.perm = reg.perm + 1
    return true
end

-- A failed live ownership notification makes the previous revision unsafe.
-- This runtime-only hold is sticky for this registry and has no acknowledge
-- shortcut: replacement must create a new server authority and discard every
-- transient receipt bound to the old object.
function FG.markPermissionFault(reg, reason)
    if type(reg) ~= "table" then return nil, "NO_REGISTRY" end
    if reg.permissionFault == nil then
        reg.permissionFault = type(reason) == "string" and reason or "PERMISSION_UPDATE_FAILED"
    end
    return true
end

function FG.permissionRevision(reg)
    return isRegistry(reg) and reg.permissionFault == nil and reg.perm or nil
end

function FG.migrationState(reg)
    if type(reg) ~= "table" or type(reg.migration) ~= "table" then return nil end
    local copy = { reopened = reg.migration.reopened or HOLD.has(reg.sc.hold, 1), discovered = {} }
    for k, v in pairs(reg.migration.discovered) do copy.discovered[k] = v end
    return copy
end

-- ---------------------------------------------------------
-- The membership sidecar record
-- ---------------------------------------------------------
do
local function membershipPrefix(x, bodyBytes, previousBytes)
    local sc = x.sc
    return string.format(
        "%s|%s|sc=membership|enc=packed|gen=%d|cm=%d|ch=%d|mv=%d|mg=%d|ob=%s|hd=%d|o=%d|len=%d|p=%d|",
        FG.RECORD_VERSION, x.geom.fingerprint, sc.generation, sc.committed and 1 or 0, sc.ch,
        sc.membershipVersion, sc.mg, writeInt(sc.ownerBudget), sc.hold, sc.ownerTileCount, bodyBytes, previousBytes)
end

function FG.serialiseMembership(x, withoutPrevious)
    if type(x) ~= "table" or x.sc == nil then return nil, "NO_SIDECAR" end
    local sc = x.sc
    local out = {}
    for _, t in ipairs(sortedTiles(sc.owners)) do
        out[#out + 1] = string.format("O%d,%d:", t.tx, t.tz)
        out[#out + 1] = packIds(t.values, sc.ch)
        out[#out + 1] = ";"
    end
    local body = table.concat(out)
    local prev = (not withoutPrevious) and (sc.previous or "") or ""
    local prefix = membershipPrefix(x, #body, #prev)
    return prefix .. "sum=" .. FG.checksum(prefix .. body .. prev) .. "|" .. body .. prev
end

-- Exact packed record lengths for the cold transaction byte budget. Packing
-- the carrier and checksumming it are needed only when publishing its bytes.
function FG.measurePackedRecords(reg)
    local checksumField = #"sum=00000000|"
    local body = 0
    for _, tile in pairs(reg.sc.owners) do
        body = body + FG.tileBytes("membership", tile.tx, tile.tz, tile.n, reg.sc.ch)
    end
    local previousBytes = #(reg.sc.previous or "")
    local total = #membershipPrefix(reg, body, previousBytes) + checksumField + body + previousBytes
    local result = { side = { record = total, body = body }, layers = {}, total = total }
    for _, name in ipairs(reg.layers) do
        local store = reg.stores[name]
        body = 0
        for _, tile in pairs(store.tiles) do
            local count = 0
            for _ in pairs(tile.values) do count = count + 1 end
            body = body + FG.tileBytes("value", tile.tx, tile.tz, count)
        end
        for _, b in ipairs(store.baselines) do body = body + #LayerRecord.baseline(b) end
        for _, u in ipairs(store.unresolved) do body = body + #LayerRecord.unresolved(u) end
        previousBytes = #(store.previous or "")
        local bytes = #LayerRecord.prefix(store, body, previousBytes) + checksumField + body + previousBytes
        result.layers[name] = { record = bytes, body = body }
        result.total = result.total + bytes
    end
    return result
end

local SIDE_TAIL = "^([^|]+)|([^|]+)|sc=membership|enc=([^|]*)|gen=(%d+)|cm=([01])|ch=(%d+)|mv=(%d+)|mg=(%d+)|ob=(%d+)|hd=(%d+)|o=(%d+)|len=(%d+)|p=(%d+)|()sum=(%x%x%x%x%x%x%x%x)|()"

-- The sidecar record SAYS what it is (`enc`), carries its own generation and committed flag,
-- and can carry the previous committed sidecar nested inside it, which declares and validates
-- everything for itself.
local function parseMembership(geom, text, expectCh, insidePrevious)
    if type(text) ~= "string" or text == "" then return nil, "NO_RECORD" end
    local ver, fingerprint = text:match("^([^|]*)|([^|]*)|")
    if ver == nil then return nil, "MALFORMED_MEMBERSHIP_HEADER" end
    if ver ~= FG.RECORD_VERSION then return nil, "RECORD_VERSION:" .. ver end
    if fingerprint ~= geom.fingerprint then return nil, "GEOMETRY_MISMATCH" end
    if text:match("^[^|]*|[^|]*|ly=") then return nil, "MEMBERSHIP_NOT_SIDECAR" end
    local _, _, enc, gen, cm, ch, mv, mg, ob, hd, no, blen, plen, sumStart, sum, headerLen = text:match(SIDE_TAIL)
    if ch == nil then
        if text:match("^[^|]*|[^|]*|sc=membership|") and not text:match("^[^|]*|[^|]*|sc=membership|enc=") then
            return nil, "RECORD_FLAVOUR"
        end
        return nil, "MALFORMED_MEMBERSHIP_HEADER"
    end
    headerLen = headerLen - 1
    for _, txt in ipairs({ gen, ch, mv, mg, ob, hd, no, blen, plen }) do
        if canonInt(txt) == nil then return nil, "NONCANONICAL_HEADER_NUMBER" end
    end
    gen, ch, mv, mg, ob, hd, no, blen, plen = tonumber(gen), tonumber(ch), tonumber(mv), tonumber(mg),
        tonumber(ob), tonumber(hd), tonumber(no), tonumber(blen), tonumber(plen)
    if headerLen + blen + plen ~= #text then return nil, "LENGTH_MISMATCH" end
    local body = text:sub(headerLen + 1, headerLen + blen)
    local prev = text:sub(headerLen + blen + 1)
    if FG.checksum(text:sub(1, sumStart - 1) .. body .. prev) ~= sum then return nil, "CHECKSUM" end
    if enc ~= "packed" then return nil, "RECORD_FLAVOUR" end
    if hd > 3 then return nil, "MEMBERSHIP_HOLD" end
    if insidePrevious and plen > 0 then return nil, "NESTED_PREVIOUS" end
    if ch < 1 or ch > MAX_CHANNELS or (expectCh ~= nil and ch ~= expectCh) then
        return nil, "MEMBERSHIP_WIDTH"
    end
    local sc = newSidecar(geom, ch)
    sc.membershipVersion, sc.mg, sc.ownerBudget = mv, mg, ob
    sc.generation, sc.committed, sc.hold = gen, (cm == "1"), hd
    local packedLen = math.ceil(1024 * ch / 6)
    local pos, lastTid, owned = 1, -1, 0
    for _ = 1, no do
        local tx, tz, rest = body:match("^O(%-?%d+),(%-?%d+):()", pos)
        if tx == nil then return nil, "MALFORMED_MEMBERSHIP_TILE" end
        tx, tz = canonInt(tx), canonInt(tz)
        if tx == nil or tz == nil then return nil, "NONCANONICAL_TILE_NUMBER" end
        local tid = tileIndex(tx, tz)
        if tid <= lastTid then return nil, "NONCANONICAL_TILE_ORDER" end
        lastTid = tid
        local packed = body:sub(rest, rest + packedLen - 1)
        if #packed ~= packedLen or body:sub(rest + packedLen, rest + packedLen) ~= ";" then
            return nil, "MALFORMED_MEMBERSHIP_TILE"
        end
        local vals = unpackIds(packed, ch)
        if vals == nil then return nil, "MALFORMED_MEMBERSHIP_TILE" end
        local t = { tx = tx, tz = tz, values = {}, n = 0 }
        for lk = 0, 1023 do
            if vals[lk] ~= 0 then
                local gx, gz = FG.cellOfTile(tx, tz, lk)
                if not FG.onGrid(geom, gx, gz) then return nil, "CELL_OFF_GRID" end
                t.values[lk] = vals[lk]
                t.n = t.n + 1
            end
        end
        if t.n == 0 then return nil, "EMPTY_TILE" end
        sc.owners[tid] = t
        owned = owned + t.n
        pos = rest + packedLen + 1
    end
    if pos ~= #body + 1 then return nil, "TRAILING_BODY_BYTES" end
    if owned > ob then return nil, "MEMBERSHIP_OVER_BUDGET" end
    sc.ownerTileCount, sc.ownedCount = no, owned
    if plen > 0 then
        local p, whyPrev = parseMembership(geom, prev, ch, true)
        if p == nil then return nil, "PREVIOUS_INVALID:" .. tostring(whyPrev) end
        sc.previous = prev
    end
    return sc
end

-- ---------------------------------------------------------
-- Unshipped g3 anywhere in a bundle
-- ---------------------------------------------------------
-- A STRUCTURAL scan, independent of how any record would parse: the version of the record itself,
-- and the version of the record nested in it as its previous, located by the declared lengths of
-- the header and trusted only when they add up to the text.
local function g3Reason(text)
    if type(text) ~= "string" then return nil end
    if text:match("^([^|]*)|") == "g3" then return "RECORD_VERSION:g3" end
    local s, e = text:find("|sum=%x%x%x%x%x%x%x%x|")
    if s == nil then return nil end
    local prefix = text:sub(1, s)
    local blen, plen = prefix:match("|len=(%d+)|p=(%d+)|$")
    blen, plen = tonumber(blen), tonumber(plen)
    if blen == nil or plen == nil or plen == 0 then return nil end
    if e + blen + plen ~= #text then return nil end
    if text:sub(#text - plen + 1):match("^([^|]*)|") == "g3" then return "PREVIOUS_INVALID:RECORD_VERSION:g3" end
    return nil
end

local function noteG3(reg, key)
    reg.migration.reopened = true
    reg.migration.discovered[key] = (reg.migration.discovered[key] or 0) + 1
    reg.sc.hold = HOLD.set(reg.sc.hold, 1)
end

local function reopenIfG3(reg, layer, why)
    if type(why) == "string" and (why == "RECORD_VERSION:g3" or why == "PREVIOUS_INVALID:RECORD_VERSION:g3") then
        noteG3(reg, layer)
    end
end

--- Every current and every nested previous record of the bundle, sidecar first and then the layers
--- in name order. Each hit is counted and reopens migration; the first one names the refusal.
local function scanG3(reg, bundle)
    local first = nil
    local function visit(key, text)
        local why = g3Reason(text)
        if why ~= nil then
            noteG3(reg, key)
            first = first or why
        end
    end
    visit("sidecar", bundle.membership)
    local keys = {}
    for k in pairs(bundle.layers) do
        if type(k) == "string" and reg.stores[k] ~= nil then keys[#keys + 1] = k end
    end
    table.sort(keys)
    for _, k in ipairs(keys) do visit(k, bundle.layers[k]) end
    return first
end

-- ---------------------------------------------------------
-- Layer records inside a bundle
-- ---------------------------------------------------------
-- Parses ONE registry layer record, mutating nothing. A record that is not registry bound (a
-- standalone Phase 1 text record) is not a member of a bundle.
local function layerParse(reg, layer, blob)
    if type(blob) ~= "string" or blob == "" then return nil, "NO_RECORD" end
    if blob:match("^[^|]*|[^|]*|sc=membership|") then return nil, "LAYER_IS_SIDECAR" end
    local store, why = FG.parse(reg.geom, blob, layer)
    if store == nil then return nil, why end
    if not store.requireMembership then return nil, "MEMBERSHIP_NOT_REQUIRED" end
    if store.sc == nil then return nil, "MEMBERSHIP_BINDING" end
    return store
end

local function bindsTo(store, side)
    return store.sc ~= nil and store.sc.membershipVersion == side.membershipVersion
        and store.sc.mg == side.mg
end

local function layerFromRecord(reg, layer, blob, sc)
    local store, why = layerParse(reg, layer, blob)
    if store == nil then return nil, why end
    if not bindsTo(store, sc) then return nil, "MEMBERSHIP_BINDING" end
    return store
end

function FG.serialiseBundle(reg)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    local layers = {}
    for _, k in ipairs(reg.layers) do layers[k] = FG.serialise(reg.stores[k]) end
    return { membership = FG.serialiseMembership(reg), layers = layers }
end

--- Exact carrier bytes, including the membership and layer rollback copies.
--- The career metadata reservation is accounted separately in the same limit.
function FG.bundleBytes(reg)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    local n = #FG.serialiseMembership(reg)
    for _, k in ipairs(reg.layers) do n = n + #FG.serialise(reg.stores[k]) end
    return n
end

-- P2-C support only. This primitive is deliberately not called by gameplay while the
-- 2M-P2CDE-ACTIVATION barrier is closed. Stage against a private copy, then replay one
-- canonical transaction onto the live registry. A failed live replay restores the
-- existing sidecar, layer and aggregate objects in place and raises a sticky hold.
local BATCH_ACTIVE = setmetatable({}, { __mode = "k" })

local function batchClone(value, seen)
    if type(value) ~= "table" then return value end
    seen = seen or {}
    if seen[value] ~= nil then return seen[value] end
    local copy = {}
    seen[value] = copy
    for k, v in pairs(value) do copy[batchClone(k, seen)] = batchClone(v, seen) end
    return copy
end

local function batchShallow(value)
    local copy = {}
    for k, v in pairs(value) do copy[k] = v end
    return copy
end

local function batchRestore(dst, saved)
    for k in pairs(dst) do dst[k] = nil end
    for k, v in pairs(saved) do dst[k] = v end
end

local function batchCanonical(reg, ops)
    if type(ops) ~= "table" or #ops < 1 or #ops > 8192 then return nil, "BATCH_BAD_OP" end
    local count = 0
    for key in pairs(ops) do
        if not isInteger(key) or key < 1 or key > #ops then return nil, "BATCH_BAD_OP" end
        count = count + 1
    end
    if count ~= #ops then return nil, "BATCH_BAD_OP" end
    local seen, fields, membership, values = {}, {}, {}, {}
    for i = 1, #ops do
        local o = ops[i]
        if type(o) ~= "table" or not isInteger(o.gx) or not isInteger(o.gz)
            or not isInteger(o.fieldId) or o.fieldId < 1 then return nil, "BATCH_BAD_OP" end
        local cell = writeInt(o.gx) .. ":" .. writeInt(o.gz)
        local key
        if o.kind == "membership" then
            key = "m:" .. cell
        elseif o.kind == "value" then
            if type(o.layer) ~= "string" or reg.stores[o.layer] == nil or not isFinite(o.value) then
                return nil, "BATCH_BAD_OP"
            end
            key = "v:" .. o.layer .. ":" .. cell
        else
            return nil, "BATCH_BAD_OP"
        end
        for field in pairs(o) do
            if field ~= "kind" and field ~= "gx" and field ~= "gz" and field ~= "fieldId"
                and field ~= "expected"
                and not (o.kind == "value" and (field == "layer" or field == "value")) then
                return nil, "BATCH_BAD_OP"
            end
        end
        local expected = o.expected
        if expected ~= nil then
            if type(expected) ~= "table" or (expected.owner ~= nil
                and (not isInteger(expected.owner) or expected.owner < 1))
                or (o.kind == "value" and not isFinite(expected.value))
                or (o.kind == "membership" and expected.value ~= nil) then return nil, "BATCH_BAD_OP" end
            for name in pairs(expected) do
                if name ~= "owner" and name ~= "value" then return nil, "BATCH_BAD_OP" end
            end
            expected = { owner = expected.owner, value = expected.value }
        end
        if fields[cell] ~= nil and fields[cell] ~= o.fieldId then return nil, "BATCH_CONFLICT" end
        fields[cell] = o.fieldId
        if seen[key] ~= nil then
            local prior = seen[key]
            if prior.fieldId ~= o.fieldId or prior.value ~= o.value then return nil, "BATCH_CONFLICT" end
            return nil, "BATCH_DUPLICATE"
        end
        local copy = { kind = o.kind, layer = o.layer, gx = o.gx, gz = o.gz,
            value = o.value, fieldId = o.fieldId, expected = expected }
        seen[key] = copy
        if o.kind == "membership" then membership[#membership + 1] = copy
        else values[#values + 1] = copy end
    end
    local function byCell(a, b)
        if a.gx ~= b.gx then return a.gx < b.gx end
        return a.gz < b.gz
    end
    table.sort(membership, byCell)
    table.sort(values, function(a, b)
        if a.layer ~= b.layer then return a.layer < b.layer end
        return byCell(a, b)
    end)
    local out = {}
    for _, o in ipairs(membership) do out[#out + 1] = o end
    for _, o in ipairs(values) do out[#out + 1] = o end
    return out
end

-- Overlay only the map indexes and tile records this batch can mutate. Baselines,
-- previous-generation bytes and other untouched tiles are immutable to set/setMembership.
-- This avoids cloning every historical 2 m value on every sprayer cycle.
local function batchCopyAffected(reg, list)
    local copy = batchShallow(reg)
    copy.sc = batchShallow(reg.sc)
    copy.sc.owners = setmetatable({}, { __index = reg.sc.owners })
    copy.agg = batchShallow(reg.agg)
    copy.stores = setmetatable({}, { __index = reg.stores })
    local ownerTiles, layerTiles = {}, {}
    for _, op in ipairs(list) do
        local tx, tz = FG.tileOf(op.gx, op.gz)
        if tx ~= nil then
            local idx = tileIndex(tx, tz)
            if op.kind == "membership" then ownerTiles[idx] = true
            else
                layerTiles[op.layer] = layerTiles[op.layer] or {}
                layerTiles[op.layer][idx] = true
            end
        end
    end
    for idx in pairs(ownerTiles) do
        if copy.sc.owners[idx] ~= nil then copy.sc.owners[idx] = batchClone(copy.sc.owners[idx]) end
    end
    for _, layer in ipairs(reg.layers) do
        local store = batchShallow(reg.stores[layer])
        store.sc = copy.sc
        if layerTiles[layer] ~= nil then
            store.tiles = setmetatable({}, { __index = store.tiles })
            for idx in pairs(layerTiles[layer]) do
                if store.tiles[idx] ~= nil then store.tiles[idx] = batchClone(store.tiles[idx]) end
            end
        end
        copy.stores[layer] = store
    end
    return copy
end

local function batchJournal(reg, list)
    local journal = { scRef = reg.sc, aggRef = reg.agg,
        sc = batchShallow(reg.sc), agg = batchShallow(reg.agg),
        stores = {}, storeRefs = {}, owners = {}, tiles = {} }
    for _, layer in ipairs(reg.layers) do
        journal.storeRefs[layer] = reg.stores[layer]
        journal.stores[layer] = batchShallow(reg.stores[layer])
    end
    local seenOwners, seenTiles = {}, {}
    for _, op in ipairs(list) do
        local tx, tz = FG.tileOf(op.gx, op.gz)
        if tx ~= nil then
            local idx = tileIndex(tx, tz)
            if op.kind == "membership" then
                if not seenOwners[idx] then
                    local tile = reg.sc.owners[idx]
                    journal.owners[#journal.owners + 1] = { idx = idx, tile = tile,
                        valuesRef = tile and tile.values or nil,
                        state = tile and batchClone(tile) or nil }
                    seenOwners[idx] = true
                end
            else
                local key = op.layer .. ":" .. idx
                if not seenTiles[key] then
                    local tile = reg.stores[op.layer].tiles[idx]
                    journal.tiles[#journal.tiles + 1] = { layer = op.layer, idx = idx,
                        tile = tile, valuesRef = tile and tile.values or nil,
                        state = tile and batchClone(tile) or nil }
                    seenTiles[key] = true
                end
            end
        end
    end
    local view = { sc = batchShallow(journal.sc), stores = {}, layers = reg.layers }
    view.sc.owners = setmetatable({}, { __index = reg.sc.owners })
    for _, entry in ipairs(journal.owners) do view.sc.owners[entry.idx] = entry.state or false end
    for _, layer in ipairs(reg.layers) do
        view.stores[layer] = batchShallow(journal.stores[layer])
        view.stores[layer].tiles = setmetatable({}, { __index = reg.stores[layer].tiles })
    end
    for _, entry in ipairs(journal.tiles) do
        view.stores[entry.layer].tiles[entry.idx] = entry.state or false
    end
    journal.view = view
    return journal
end

local function batchUndo(reg, journal)
    local liveSc, liveAgg = journal.scRef, journal.aggRef
    reg.sc, reg.agg = liveSc, liveAgg
    batchRestore(liveSc, journal.sc)
    batchRestore(liveAgg, journal.agg)
    for _, entry in ipairs(journal.owners) do
        if entry.tile ~= nil then
            batchRestore(entry.valuesRef, entry.state.values)
            entry.state.values = entry.valuesRef
            batchRestore(entry.tile, entry.state)
        end
        liveSc.owners[entry.idx] = entry.tile
    end
    for _, layer in ipairs(reg.layers) do
        local live = journal.storeRefs[layer]
        reg.stores[layer] = live
        batchRestore(live, journal.stores[layer])
        live.sc = liveSc
    end
    for _, entry in ipairs(journal.tiles) do
        if entry.tile ~= nil then
            batchRestore(entry.valuesRef, entry.state.values)
            entry.state.values = entry.valuesRef
            batchRestore(entry.tile, entry.state)
        end
        reg.stores[entry.layer].tiles[entry.idx] = entry.tile
    end
    liveSc.hold = HOLD.set(liveSc.hold or 0, 2)
end

local function batchReplay(reg, list, faultAt)
    if faultAt == 0 then return nil, "INJECTED_LIVE_FAILURE" end
    local first = reg.stores[reg.layers[1]]
    for i, o in ipairs(list) do
        local ok, why
        if o.kind == "membership" then
            ok, why = FG.setMembership(first, o.gx, o.gz, o.fieldId)
        else
            ok = FG.set(reg.stores[o.layer], o.gx, o.gz, o.value, o.fieldId)
        end
        if not ok then return nil, why or "SET_REFUSED" end
        if faultAt == i then return nil, "INJECTED_LIVE_FAILURE" end
    end
    if faultAt == #list + 1 then return nil, "INJECTED_LIVE_FAILURE" end
    return true
end

-- Prime once for a registry, then account only for touched tile bodies and numeric header
-- widths. All other body bytes (including rollback generations) are immutable to a batch.
local function batchByteBase(reg)
    if reg.agg.batchCache ~= nil then return reg.agg.batchCache end
    local cache = FG.measurePackedRecords(reg)
    reg.agg.batchCache = cache
    return cache
end

local function batchTileLength(kind, tile, ch)
    if not tile then return 0 end
    return FG.tileBytes(kind, tile.tx, tile.tz, tile.n, ch)
end

local function batchByteDelta(base, before, after, list)
    local ownerDelta, valueDelta, seenOwner, seenValue = 0, {}, {}, {}
    for _, op in ipairs(list) do
        local tx, tz = FG.tileOf(op.gx, op.gz)
        local idx = tileIndex(tx, tz)
        if op.kind == "membership" then
            if not seenOwner[idx] then
                ownerDelta = ownerDelta
                    + batchTileLength("membership", after.sc.owners[idx], after.sc.ch)
                    - batchTileLength("membership", before.sc.owners[idx], before.sc.ch)
                seenOwner[idx] = true
            end
        else
            local layer = op.layer
            seenValue[layer] = seenValue[layer] or {}
            if not seenValue[layer][idx] then
                local old = before.stores[layer].tiles[idx]
                local new = after.stores[layer].tiles[idx]
                valueDelta[layer] = (valueDelta[layer] or 0)
                    + batchTileLength("value", new) - batchTileLength("value", old)
                seenValue[layer][idx] = true
            end
        end
    end
    local bs, as = before.sc, after.sc
    local sideBody = base.side.body + ownerDelta
    local sideRecord = base.side.record + ownerDelta
        + intDigits(as.membershipVersion) - intDigits(bs.membershipVersion)
        + intDigits(as.mg) - intDigits(bs.mg)
        + intDigits(as.ownerTileCount) - intDigits(bs.ownerTileCount)
        + intDigits(sideBody) - intDigits(base.side.body)
    local out = { side = { body = sideBody, record = sideRecord }, layers = {}, total = sideRecord }
    for _, layer in ipairs(before.layers) do
        local old, new = before.stores[layer], after.stores[layer]
        local oldLen = base.layers[layer]
        local bodyDelta = valueDelta[layer] or 0
        local body = oldLen.body + bodyDelta
        local record = oldLen.record + bodyDelta
            + intDigits(new.tileCount) - intDigits(old.tileCount)
            + intDigits(as.membershipVersion) - intDigits(bs.membershipVersion)
            + intDigits(as.mg) - intDigits(bs.mg)
            + intDigits(body) - intDigits(oldLen.body)
        out.layers[layer] = { body = body, record = record }
        out.total = out.total + record
    end
    return out
end

local function batchSameBytes(a, b, layers)
    if a.total ~= b.total or a.side.body ~= b.side.body or a.side.record ~= b.side.record then return false end
    for _, layer in ipairs(layers) do
        if a.layers[layer].body ~= b.layers[layer].body
            or a.layers[layer].record ~= b.layers[layer].record then return false end
    end
    return true
end

local function batchExpectsCurrent(reg, list)
    local authority = reg.stores[reg.layers[1]]
    for _, op in ipairs(list) do
        local expected = op.expected
        if expected ~= nil then
            if FG.membershipOf(authority, op.gx, op.gz) ~= expected.owner then return false end
            if op.kind == "value" then
                local store = reg.stores[op.layer]
                if not FG.isMeasured(store, op.gx, op.gz) or FG.get(store, op.gx, op.gz) ~= expected.value then
                    return false
                end
            end
        end
    end
    return true
end

--- Atomically publish membership and layer values on an authority registry.
--- Optional expected values refer to the initially observed measured value
--- and owner, with an omitted expected owner meaning no stored membership.
--- `injection` is a test-only failure point; it never chooses policy, rate or debit.
--- No save/load or hold acknowledgement is used by this primitive.
local function batchApply(reg, ops, injection, registerStage)
    local list, code = batchCanonical(reg, ops)
    if list == nil then return nil, code end
    if not batchExpectsCurrent(reg, list) then return nil, "BATCH_EXPECTATION_CHANGED" end
    local base = batchByteBase(reg)
    local staged = batchCopyAffected(reg, list)
    REG_OF[staged.sc] = staged
    registerStage(staged.sc)
    local ran, ok, why = pcall(function()
        staged.agg.known, staged.agg.slack, staged.agg.budget = 0, 0, math.huge
        local applied, reason = batchReplay(staged, list)
        if not applied then return nil, reason end
        return true, batchByteDelta(base, reg, staged, list)
    end)
    if not ran or not ok then return nil, "BATCH_REFUSED", ran and why or ok end
    local candidate = why
    local bytes = candidate.total
    local limit = AG.limit(reg)
    if bytes > limit then
        return nil, "BATCH_OVER_BUDGET", { bytes = bytes, budget = limit }
    end
    if not batchExpectsCurrent(reg, list) then return nil, "BATCH_EXPECTATION_CHANGED" end
    local before = batchJournal(reg, list)
    local faultAt = type(injection) == "table" and injection.faultAtLiveOp or nil
    ran, ok, why = pcall(function()
        reg.agg.known, reg.agg.slack, reg.agg.budget = 0, 0, math.huge
        local applied, reason = batchReplay(reg, list, faultAt)
        if not applied then return nil, reason end
        local actual = batchByteDelta(base, before.view, reg, list)
        if not batchSameBytes(candidate, actual, reg.layers) then return nil, "BATCH_BYTES_MISMATCH" end
        return true, actual
    end)
    if not ran or not ok then
        batchUndo(reg, before)
        return nil, "ROLLBACK_HOLD", ran and why or ok
    end
    reg.agg.budget = before.agg.budget
    reg.agg.known, reg.agg.slack, reg.agg.batchCache = bytes, 0, candidate
    return true, { ops = #list, bytes = bytes }
end


function FG.applyBatch(reg, ops, injection)
    if not isRegistry(reg) or type(reg.layers) ~= "table" or #reg.layers == 0
        or type(reg.agg) ~= "table" or REG_OF[reg.sc] ~= reg then return nil, "BAD_REGISTRY" end
    if BATCH_ACTIVE[reg] then return nil, "BATCH_REFUSED", "REENTRANT" end
    BATCH_ACTIVE[reg] = true
    local stagedSc
    FG._displayMutationBatchDepth = FG._displayMutationBatchDepth + 1
    local ran, ok, result, detail = pcall(batchApply, reg, ops, injection, function(sc) stagedSc = sc end)
    FG._displayMutationBatchDepth = FG._displayMutationBatchDepth - 1
    if stagedSc ~= nil then REG_OF[stagedSc] = nil end
    BATCH_ACTIVE[reg] = nil
    if not ran then return nil, "BATCH_REFUSED", ok end
    if ok == true then
        local owner = SoilFineGridViewOwner
        if type(owner) == "table" and type(owner.onFineGridMutation) == "function" then
            pcall(owner.onFineGridMutation, reg, ops)
        end
    end
    return ok, result, detail
end

function FG.applyUnpublishedMigrationBatch(reg, ops)
    -- The first-run legacy migration owns an unpublished, disposable registry.
    -- Apply its canonical page once in place instead of clone/replay/journal;
    -- no player/save authority can observe this object before successful
    -- migration registration. Any post-write error or budget refusal poisons
    -- the candidate and commitBundle refuses it, so callers must retire it.
    if not isRegistry(reg) or REG_OF[reg.sc] ~= reg or reg.sc.committed == true
        or type(reg.migration) ~= "table" or reg.migration.legacyImport ~= true
        or reg.migration.legacyImportFailed == true then
        return nil, "BATCH_NOT_PRIVATE_MIGRATION"
    end
    if BATCH_ACTIVE[reg] then return nil, "BATCH_REFUSED", "REENTRANT" end
    local list, code = batchCanonical(reg, ops)
    if list == nil then return nil, code end
    if not batchExpectsCurrent(reg, list) then return nil, "BATCH_EXPECTATION_CHANGED" end
    local base, before = batchByteBase(reg), batchCopyAffected(reg, list)
    local budget, limit = reg.agg.budget, AG.limit(reg)
    BATCH_ACTIVE[reg] = true
    FG._displayMutationBatchDepth = FG._displayMutationBatchDepth + 1
    reg.agg.known, reg.agg.slack, reg.agg.budget = 0, 0, math.huge
    local ran, applied, reason = pcall(batchReplay, reg, list)
    FG._displayMutationBatchDepth = FG._displayMutationBatchDepth - 1
    BATCH_ACTIVE[reg] = nil
    reg.agg.budget = budget
    if not ran or not applied then
        reg.migration.legacyImportFailed = true
        reg.agg.known, reg.agg.slack, reg.agg.batchCache = nil, 0, nil
        return nil, "BATCH_REFUSED", ran and reason or applied
    end
    local actual = batchByteDelta(base, before, reg, list)
    if actual.total > limit then
        reg.migration.legacyImportFailed = true
        reg.agg.known, reg.agg.slack, reg.agg.batchCache = nil, 0, nil
        return nil, "BATCH_OVER_BUDGET", { bytes = actual.total, budget = limit }
    end
    reg.agg.known, reg.agg.slack, reg.agg.batchCache = actual.total, 0, actual
    return true, { ops = #list, bytes = actual.total }
end

local function installChosen(reg, side, stores, hold)
    HOLD.parcelPermissions[reg] = nil
    local live = reg.sc
    live.mg, live.membershipVersion, live.ownerBudget = side.mg, side.membershipVersion, side.ownerBudget
    live.owners, live.ownerTileCount, live.ownedCount = side.owners, side.ownerTileCount, side.ownedCount
    live.membershipCause = nil
    live.generation, live.committed, live.previous = side.generation, side.committed, side.previous
    live.hold = hold
    for _, k in ipairs(reg.layers) do
        attach(stores[k], live)
        reg.stores[k] = stores[k]
    end
    reg.agg.known, reg.agg.slack, reg.agg.batchCache = nil, 0, nil
end

local function refuseOver(reg, at)
    AG.receipt(reg, at)
    return nil, "AGGREGATE_BUDGET_EXCEEDED"
end

local function bundleInputBytes(reg, bundle)
    local n = #bundle.membership
    for _, k in ipairs(reg.layers) do n = n + #bundle.layers[k] end
    return n
end

local function shapeOk(bundle)
    return type(bundle) == "table" and type(bundle.membership) == "string" and type(bundle.layers) == "table"
end

local function slotsOk(reg, bundle)
    for k in pairs(bundle.layers) do
        if type(k) ~= "string" or reg.stores[k] == nil then return nil, "NOT_A_CARRIER_SLOT" end
    end
    for _, k in ipairs(reg.layers) do
        if bundle.layers[k] == nil then return nil, "BUNDLE_INCOMPLETE" end
    end
    return true
end

-- A current bundle that carries a rollback copy must carry a COMPLETE and COHERENT one: every
-- one of the twenty-one members has it, it is one committed generation below, and every previous
-- layer binds to the previous sidecar's (mv, mg).
local function checkPreviousBundle(reg, side, stores)
    local any = side.previous ~= nil
    for _, k in ipairs(reg.layers) do any = any or stores[k].previous ~= nil end
    if not any then return true end
    if side.previous == nil then return nil, "PREVIOUS_BUNDLE_INCOMPLETE" end
    for _, k in ipairs(reg.layers) do
        if stores[k].previous == nil then return nil, "PREVIOUS_BUNDLE_INCOMPLETE" end
    end
    local ps, why = parseMembership(reg.geom, side.previous, reg.sc.ch, true)
    if ps == nil then return nil, "PREVIOUS_INVALID:" .. tostring(why) end
    if not ps.committed then return nil, "PREVIOUS_NOT_COMMITTED" end
    if ps.generation ~= side.generation - 1 then return nil, "PREVIOUS_GENERATION_MISMATCH" end
    for _, k in ipairs(reg.layers) do
        local pl, why2 = layerParse(reg, k, stores[k].previous)
        if pl == nil then return nil, "PREVIOUS_INVALID:" .. tostring(why2) end
        if not pl.committed then return nil, "PREVIOUS_NOT_COMMITTED" end
        if pl.generation ~= side.generation - 1 then return nil, "PREVIOUS_GENERATION_MISMATCH" end
        if not bindsTo(pl, ps) then return nil, "MEMBERSHIP_BINDING" end
    end
    return true
end

--- ALL OR NONE, and an EXACT restore. Every current and nested previous record is scanned for an
--- unshipped g3 first, then every record is parsed and bound to the sidecar's (mv, mg), the
--- twenty-one members must be one coherent generation, and the whole must fit the aggregate
--- budget, all before anything in the registry changes. The shared sidecar table is then mutated
--- IN PLACE. It returns exactly `true`, or `nil` and a reason.
function FG.loadBundle(reg, bundle)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    if not shapeOk(bundle) then return nil, "NO_BUNDLE" end
    local hit = scanG3(reg, bundle)
    if hit ~= nil then return nil, hit end
    local side, why = parseMembership(reg.geom, bundle.membership, reg.sc.ch)
    if side == nil then return nil, why end
    local okSlots, whySlots = slotsOk(reg, bundle)
    if okSlots == nil then return nil, whySlots end
    local stores = {}
    for _, k in ipairs(reg.layers) do
        local s, why2 = layerFromRecord(reg, k, bundle.layers[k], side)
        if s == nil then return nil, why2 end
        stores[k] = s
    end
    for _, k in ipairs(reg.layers) do
        if stores[k].generation ~= side.generation or stores[k].committed ~= side.committed then
            return nil, "BUNDLE_INCOHERENT"
        end
    end
    local okPrev, whyPrev = checkPreviousBundle(reg, side, stores)
    if okPrev == nil then return nil, whyPrev end
    local bytes = bundleInputBytes(reg, bundle)
    if bytes > AG.limit(reg) then return refuseOver(reg, bytes) end
    installChosen(reg, side, stores, HOLD.merge(side.hold, reg.sc.hold))
    return true
end

-- A single record may only join a registry when it is a member of the SAME generation as the
-- live sidecar: the same generation and committed flag, and (when the live bundle carries a
-- rollback copy) a complete, committed, binding-consistent previous of its own. Otherwise the
-- registry could be left holding a bundle that its own save then fails to load back.
local function checkLayerAgainstLive(reg, layer, store)
    local live = reg.sc
    if store.generation ~= live.generation or store.committed ~= live.committed then return nil, "LAYER_GENERATION_MISMATCH" end
    if (store.previous ~= nil) ~= (live.previous ~= nil) then return nil, "PREVIOUS_BUNDLE_INCOMPLETE" end
    if store.previous == nil then return true end
    local ps, why = parseMembership(reg.geom, live.previous, live.ch, true)
    if ps == nil then return nil, "PREVIOUS_INVALID:" .. tostring(why) end
    local pl, why2 = layerParse(reg, layer, store.previous)
    if pl == nil then return nil, "PREVIOUS_INVALID:" .. tostring(why2) end
    if not pl.committed then return nil, "PREVIOUS_NOT_COMMITTED" end
    if pl.generation ~= live.generation - 1 then return nil, "PREVIOUS_GENERATION_MISMATCH" end
    if not bindsTo(pl, ps) then return nil, "MEMBERSHIP_BINDING" end
    return true
end

--- Load ONE layer record. It binds only to the registry's exact live sidecar identity (mv, mg),
--- and it installs by replacing that one store. It returns the installed store, or `nil` and a
--- reason. It never rolls a layer back on its own (see recoverBundle).
function FG.loadRecord(reg, layer, blob)
    if type(reg) ~= "table" or type(reg.stores) ~= "table" then return nil, "NO_REGISTRY" end
    if type(layer) ~= "string" or reg.stores[layer] == nil then return nil, "NOT_A_CARRIER_SLOT" end
    local store, why = layerFromRecord(reg, layer, blob, reg.sc)
    if store == nil then
        reopenIfG3(reg, layer, why)
        return nil, why
    end
    local okLive, whyLive = checkLayerAgainstLive(reg, layer, store)
    if okLive == nil then return nil, whyLive end
    local bytes = FG.bundleBytes(reg) - #FG.serialise(reg.stores[layer]) + #blob
    if bytes > AG.limit(reg) then return refuseOver(reg, bytes) end
    attach(store, reg.sc)
    reg.stores[layer] = store
    reg.agg.known, reg.agg.slack, reg.agg.batchCache = nil, 0, nil
    return store
end

-- ---------------------------------------------------------
-- The generation TRANSACTION over the sidecar and all twenty layer records
-- ---------------------------------------------------------
--- Open the next generation for ALL twenty-one members at once. Every member must be committed at
--- one generation. Each keeps the complete current record as its rollback copy, the generation
--- moves, and the rollback bytes are part of the aggregate preflight: a refusal undoes everything.
function FG.beginBundle(reg)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    local sc = reg.sc
    if sc.committed ~= true then return nil, "CURRENT_NOT_COMMITTED" end
    for _, k in ipairs(reg.layers) do
        if reg.stores[k].committed ~= true then return nil, "CURRENT_NOT_COMMITTED" end
        if reg.stores[k].generation ~= sc.generation then return nil, "BUNDLE_INCOHERENT" end
    end
    local gen = sc.generation
    local sideSnap = FG.serialiseMembership(reg, true)
    local snaps, held = {}, #sideSnap
    for _, k in ipairs(reg.layers) do
        snaps[k] = FG.serialise(reg.stores[k], true)
        held = held + #snaps[k]
    end
    local was = { previous = sc.previous, layers = {} }
    for _, k in ipairs(reg.layers) do was.layers[k] = reg.stores[k].previous end
    local function apply()
        sc.previous, sc.generation, sc.committed = sideSnap, gen + 1, false
        for _, k in ipairs(reg.layers) do
            local s = reg.stores[k]
            s.previous, s.generation, s.committed = snaps[k], gen + 1, false
        end
    end
    local function undo()
        sc.previous, sc.generation, sc.committed = was.previous, gen, true
        for _, k in ipairs(reg.layers) do
            local s = reg.stores[k]
            s.previous, s.generation, s.committed = was.layers[k], gen, true
        end
    end
    if not guarded(sc, held + 21 * 8, apply, undo) then return nil, "AGGREGATE_BUDGET_EXCEEDED" end
    return true
end

--- Seal the open generation for all twenty-one members at once. It is byte-neutral, and it KEEPS
--- the rollback copy, because a save that is interrupted part way through writing the files
--- leaves some of them at the new generation and some at the old one.
function FG.commitBundle(reg)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    if reg.permissionFault ~= nil then return nil, "PERMISSION_HELD" end
    if reg.migration ~= nil and reg.migration.legacyImportFailed == true then
        return nil, "LEGACY_MIGRATION_FAILED"
    end
    local sc = reg.sc
    if sc.committed == true then return nil, "ALREADY_COMMITTED" end
    for _, k in ipairs(reg.layers) do
        local s = reg.stores[k]
        if s.generation ~= sc.generation or s.committed == true then return nil, "BUNDLE_INCOHERENT" end
    end
    sc.committed = true
    for _, k in ipairs(reg.layers) do reg.stores[k].committed = true end
    return true
end

--- Recover the last COMMITTED bundle from what a save left behind. Nothing in the registry changes
--- unless the whole recovery is valid. It answers `true, "CURRENT"` when every member is the
--- committed newest generation, `true, "ROLLED_BACK"` when it restored the previous committed
--- generation of the WHOLE bundle, and `nil` and a reason otherwise.
function FG.recoverBundle(reg, bundle, dailyBinding)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    if not shapeOk(bundle) then return nil, "NO_BUNDLE" end
    local okSlots, whySlots = slotsOk(reg, bundle)
    if okSlots == nil then return nil, whySlots end
    local hit = scanG3(reg, bundle)
    if hit ~= nil then return nil, hit end
    local geom, live = reg.geom, reg.sc
    local curSide, why = parseMembership(geom, bundle.membership, live.ch)
    if curSide == nil then return nil, why end
    local cur = {}
    for _, k in ipairs(reg.layers) do
        local s, why2 = layerParse(reg, k, bundle.layers[k])
        if s == nil then return nil, why2 end
        cur[k] = s
    end
    local gmax = curSide.generation
    for _, k in ipairs(reg.layers) do
        if cur[k].generation > gmax then gmax = cur[k].generation end
    end
    local newest = curSide.generation == gmax and curSide.committed
    for _, k in ipairs(reg.layers) do
        newest = newest and cur[k].generation == gmax and cur[k].committed
    end
    if dailyBinding ~= nil and (type(dailyBinding) ~= "table" or not newest
        or curSide.generation ~= dailyBinding.generation or curSide.membershipVersion ~= dailyBinding.membership
        or curSide.mg ~= dailyBinding.mutation
        or not isInteger(dailyBinding.bytes) or dailyBinding.bytes <= 0
        or dailyBinding.permission ~= nil and (not isInteger(dailyBinding.permission)
            or dailyBinding.permission < 0 or dailyBinding.permission > MAX_EXACT_INT)) then
        return nil, "DAILY_BUNDLE_GENERATION_MISMATCH"
    end
    if newest then
        for _, k in ipairs(reg.layers) do
            if not bindsTo(cur[k], curSide) then return nil, "MEMBERSHIP_BINDING" end
        end
        local okPrev, whyPrev = checkPreviousBundle(reg, curSide, cur)
        if okPrev == nil then return nil, whyPrev end
        local bytes = bundleInputBytes(reg, bundle)
        local careerBytes = dailyBinding and dailyBinding.bytes or 0
        if bytes + careerBytes > reg.agg.budget then return refuseOver(reg, bytes + careerBytes) end
        installChosen(reg, curSide, cur, HOLD.merge(curSide.hold, live.hold))
        reg.agg.careerBytes = careerBytes
        if dailyBinding ~= nil and dailyBinding.permission ~= nil then
            reg.perm = math.max(reg.perm, dailyBinding.permission)
        end
        return true, "CURRENT"
    end

    local target = gmax - 1
    local function pick(rec, parsePrevious)
        local got = rec
        if rec.generation == gmax then
            if type(rec.previous) ~= "string" or rec.previous == "" then return nil, "NO_COMMITTED_GENERATION" end
            local p, whyP = parsePrevious(rec.previous)
            if p == nil then return nil, "PREVIOUS_INVALID:" .. tostring(whyP) end
            got = p
        end
        if not got.committed then return nil, "PREVIOUS_NOT_COMMITTED" end
        if got.generation ~= target then return nil, "PREVIOUS_GENERATION_MISMATCH" end
        got.previous = nil
        return got
    end
    local chosenSide, whyS = pick(curSide, function(text) return parseMembership(geom, text, live.ch, true) end)
    if chosenSide == nil then return nil, whyS end
    local chosen = {}
    for _, k in ipairs(reg.layers) do
        local p, whyL = pick(cur[k], function(text) return FG.parse(geom, text, k, true) end)
        if p == nil then return nil, whyL end
        if p.sc == nil then return nil, "PREVIOUS_INVALID:MEMBERSHIP_BINDING" end
        if not p.requireMembership then return nil, "PREVIOUS_INVALID:MEMBERSHIP_NOT_REQUIRED" end
        if not bindsTo(p, chosenSide) then return nil, "MEMBERSHIP_BINDING" end
        chosen[k] = p
    end
    local view = { geom = geom, sc = chosenSide }
    local bytes = #FG.serialiseMembership(view)
    for _, k in ipairs(reg.layers) do
        attach(chosen[k], chosenSide)
        bytes = bytes + #FG.serialise(chosen[k])
    end
    if bytes > reg.agg.budget then return refuseOver(reg, bytes) end
    local hold = HOLD.set(HOLD.merge(HOLD.merge(chosenSide.hold, curSide.hold), live.hold), 2)
    installChosen(reg, chosenSide, chosen, hold)
    reg.agg.careerBytes = nil
    return true, "ROLLED_BACK"
end

-- ---------------------------------------------------------
-- The persisted hold
-- ---------------------------------------------------------
--- What is holding the player's attention, and why: an unshipped g3 record was found (migration
--- reopened) or a recovery rolled the whole bundle back. Both survive a save and load, because
--- both change what the next load may trust, and neither clears itself.
function FG.holdState(reg)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    local migration = reg.migration.reopened == true or HOLD.has(reg.sc.hold, 1)
    local rollback = HOLD.has(reg.sc.hold, 2)
    local permission = reg.permissionFault ~= nil
    return { held = migration or rollback or permission, migration = migration,
             rollback = rollback, permission = permission }
end

function FG.acknowledgeHold(reg, which)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    if which ~= "migration" and which ~= "rollback" then return nil, "HOLD_KIND" end
    local state = FG.holdState(reg)
    if not state[which] then return nil, "NO_HOLD" end
    if which == "migration" then
        reg.sc.hold = HOLD.clear(reg.sc.hold, 1)
        reg.migration.reopened = false
        reg.migration.discovered = {}
    else
        reg.sc.hold = HOLD.clear(reg.sc.hold, 2)
    end
    return true
end

-- ---------------------------------------------------------
-- The aggregate serialised budget
-- ---------------------------------------------------------
function FG.aggregateBudget(reg)
    return isRegistry(reg) and reg.agg.budget or nil
end

-- Reserve exact bytes from the same budget used by authoritative layer writes.
-- This is the uncompressed sealed metadata size, outside the carrier records.
function FG.reserveCareerBytes(reg, bytes)
    if not isRegistry(reg) or not isInteger(bytes) or bytes < 0 then return nil, "BAD_CAREER_RESERVATION" end
    if AG.measure(reg) + bytes > reg.agg.budget then return nil, "AGGREGATE_BUDGET_EXCEEDED" end
    reg.agg.careerBytes = bytes
    return true
end

-- The cursor is fixed-width and a no-effect slice changes no carrier bytes.
-- Use the existing aggregate upper bound while it still proves budget fit.
function FG.canAdvanceCareerMetadata(reg, reserved)
    if not isRegistry(reg) or not isInteger(reserved) or reserved < 1
        or reg.agg.careerBytes ~= reserved then return false end
    local aggregate, limit = reg.agg, AG.limit(reg)
    if aggregate.known ~= nil and aggregate.known + aggregate.slack <= limit then return true end
    return AG.measure(reg) <= limit
end

function FG.careerReservedBytes(reg)
    return isRegistry(reg) and (reg.agg.careerBytes or 0) or nil
end

function FG.setAggregateBudget(reg, n)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    if not isInteger(n) or n < 0 then return nil, "AGGREGATE_BUDGET_INVALID" end
    reg.agg.budget = n
    reg.agg.known, reg.agg.slack = nil, 0
    return true
end

--- CURRENTLY over: the exact bytes of the bundle are above the budget. A derived fact, so a
--- successful shrink or a raised budget clears it; the historical receipt of a refusal does not.
function FG.isOverAggregateBudget(reg)
    if not isRegistry(reg) then return false end
    return FG.bundleBytes(reg) > AG.limit(reg)
end

--- Measure the bundle against the budget without changing anything.
function FG.revalidateAggregate(reg)
    if not isRegistry(reg) then return nil, "NO_REGISTRY" end
    if FG.bundleBytes(reg) > AG.limit(reg) then return nil, "AGGREGATE_BUDGET_EXCEEDED" end
    return true
end

--- The historical receipt of the first refused over-budget operation.
function FG.aggregateBudgetFault(reg)
    return isRegistry(reg) and reg.agg.fault or nil
end
end
