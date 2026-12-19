-- =========================================================
-- SoilScalarSnapshot: the content label of the standalone soilData.xml snapshot (SF #1187).
--
-- A career's standalone scalar document and its fine checkpoint are two halves of one image. The
-- fine checkpoint carries one opaque string, its scalarGeneration. This module builds that
-- string so it names the elected winner, the generation, the save attempt, and a digest plus the
-- length of the exact scalar projection that save wrote. A reader that projects the same document
-- again recomputes the label and compares, so scalar content that was edited, truncated, or
-- replaced by an older file no longer matches its fine half.
--
-- The label is stored on the document as soilData.snapshot#label with #generation and #attemptId.
-- It digests the "s2" projection, which leaves that element out, so the label never covers itself.
-- The ground owner reads it with ^sg2:[A-Z]+:(%d+):(%d+):[^:]+:%d+$ and requires its generation and
-- attempt to equal the attributes, so the form here is a strict subset of that.
--
-- The digest is an EQUALITY DETECTOR for accidental drift. It is not a cryptographic hash and
-- is not tamper proofing. It is arithmetic only (no bit operators) and keeps every product
-- below 2^53, so it is exact on the Lua 5.1 doubles the game runs.
--
-- Pure module: no natives, no files, no manager, no clock. Callers pass strings and numbers in
-- and get strings, numbers or a (nil, reason) pair out.
-- =========================================================

SoilScalarSnapshot = SoilScalarSnapshot or {}
local S = SoilScalarSnapshot

S.LABEL_VERSION = "sg2"
S.WINNER_STANDALONE = "XML"
-- The fine checkpoint accepts a scalarGeneration of 1 to 128 characters with no control character.
S.MAX_LABEL = 128

local MAX_INT = 2147483647
local MAX_WINNER = 16

-- Floats on purpose: the game runs doubles, and an integer typed multiply could wrap on a build
-- with 32 bit integers (the offline harness is one).
local LANE1_MOD, LANE1_MUL, LANE1_SEED = 4294967296.0, 1000003.0, 2166136261.0
local LANE2_MOD, LANE2_MUL, LANE2_SEED = 4294967291.0, 999983.0, 5381.0
local CHUNK = 256

local HEX = "0123456789abcdef"

local function hex8(n)
    local out = {}
    for i = 8, 1, -1 do
        local digit = n % 16
        out[i] = HEX:sub(digit + 1, digit + 1)
        n = (n - digit) / 16
    end
    return table.concat(out)
end

local function isCount(n, low)
    return type(n) == "number" and n == n and n % 1 == 0 and n >= low and n <= MAX_INT
end

--- The 16 character lowercase hex digest of a string.
---@param content string
---@return string|nil digest
---@return string|nil reason
function S.digest(content)
    if type(content) ~= "string" then return nil, "CONTENT_UNAVAILABLE" end
    local h1, h2 = LANE1_SEED, LANE2_SEED
    local length = #content
    local index = 0
    for first = 1, length, CHUNK do
        local last = first + CHUNK - 1
        if last > length then last = length end
        local block = { string.byte(content, first, last) }
        for k = 1, #block do
            index = index + 1
            local b = block[k]
            h1 = (h1 * LANE1_MUL + b + 1 + h2 % 65536) % LANE1_MOD
            h2 = (h2 * LANE2_MUL + b * (index % 251 + 1) + 7) % LANE2_MOD
        end
    end
    return hex8(h1) .. hex8(h2)
end

--- The label for one save: winner, generation, attempt, and the digest and length of the content.
---@return string|nil label
---@return string|nil reason
function S.labelFor(winner, generation, attemptId, content)
    if type(winner) ~= "string" or #winner < 1 or #winner > MAX_WINNER or winner:find("^[A-Z]+$") == nil then
        return nil, "LABEL_WINNER_INVALID"
    end
    if not isCount(generation, 1) then return nil, "LABEL_GENERATION_INVALID" end
    if not isCount(attemptId, 1) then return nil, "LABEL_ATTEMPT_INVALID" end
    if type(content) ~= "string" or content == "" then return nil, "LABEL_CONTENT_INVALID" end
    local digest = S.digest(content)
    local label = string.format("%s:%s:%d:%d:%s:%d", S.LABEL_VERSION, winner, generation, attemptId, digest, #content)
    if #label > S.MAX_LABEL then return nil, "LABEL_TOO_LONG" end
    return label
end

--- Split a label into its parts. Only the exact form labelFor writes is accepted.
---@return table|nil parts  { winner, generation, attemptId, digest, length }
---@return string|nil reason
function S.parseLabel(label)
    if type(label) ~= "string" or #label > S.MAX_LABEL or label:find("%c") ~= nil then
        return nil, "LABEL_MALFORMED"
    end
    local version, winner, generation, attemptId, digest, length =
        label:match("^([^:]+):([^:]+):(%d+):(%d+):(%x+):(%d+)$")
    if version ~= S.LABEL_VERSION then return nil, "LABEL_MALFORMED" end
    generation, attemptId, length = tonumber(generation), tonumber(attemptId), tonumber(length)
    if not isCount(generation, 1) or not isCount(attemptId, 1) or #winner > MAX_WINNER
        or winner:find("^[A-Z]+$") == nil or #digest ~= 16 or digest ~= digest:lower()
        or not isCount(length, 1) then return nil, "LABEL_MALFORMED" end
    local rebuilt = string.format("%s:%s:%d:%d:%s:%d", S.LABEL_VERSION, winner, generation, attemptId, digest, length)
    if rebuilt ~= label then return nil, "LABEL_MALFORMED" end
    return { winner = winner, generation = generation, attemptId = attemptId, digest = digest, length = length }
end

--- Does this label describe exactly this content?
---@return boolean matches
---@return string|nil reason
function S.matchesContent(label, content)
    local parts, why = S.parseLabel(label)
    if parts == nil then return false, why end
    if type(content) ~= "string" or content == "" then return false, "CONTENT_UNAVAILABLE" end
    if parts.length ~= #content then return false, "LENGTH_MISMATCH" end
    if parts.digest ~= S.digest(content) then return false, "DIGEST_MISMATCH" end
    return true
end

--- The label a reader expects for a document: the winner it elected, the generation and attempt
--- the document's own marker declares, and the digest of the content it just projected.
---@return string|nil label
---@return string|nil reason
function S.expectedLabel(winner, marker, content)
    if type(marker) ~= "table" then return nil, "LABEL_MARKER_MISSING" end
    return S.labelFor(winner, marker.generation, marker.attemptId, content)
end

--- One above every generation already seen (loaded, staged, committed). A generation that was
--- staged and then failed stays counted, so a number is never issued twice.
---@return number|nil generation
---@return string|nil reason
function S.nextGeneration(...)
    local highest = 0
    for i = 1, select("#", ...) do
        local seen = select(i, ...)
        if seen ~= nil then
            if not isCount(seen, 0) then return nil, "GENERATION_INVALID" end
            if seen > highest then highest = seen end
        end
    end
    if highest >= MAX_INT then return nil, "GENERATION_EXHAUSTED" end
    return highest + 1
end
