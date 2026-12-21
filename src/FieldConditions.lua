-- FieldConditions.lua - #1252 (decision R-144): one read of the ground state at a point.
--
-- SoilFertilitySystem:getFieldConditions(x, z) hands out three readings together, each
-- from its owner, with no curve or threshold of its own:
--   water       Seasonal Crop Stress getFieldWater(fieldId, x, z): mm and tawMm pass
--               through. mm is the root zone water measured from 0 (WaterBalance.valueToMm
--               in Seasonal Crop Stress: value 0.8 is field capacity and maps to tawMm),
--               so the water above field capacity is mm - tawMm. aboveFcMm is derived here as max(0, mm - tawMm), because
--               Seasonal Crop Stress's own aboveFcMm field is a per soil class constant,
--               not a reading.
--   frozen      FrozenGround:isFrozen() (a map wide flag).
--   compaction  the value map at the point (0 to 100), else the field value.
-- A reading without a source is nil, never a default. A point outside any field returns
-- nil, and the lookup never creates a field. A client answers from the data it holds, or
-- nil; no sync is added. No Soil rule reads this in version 1.
--
-- Another mod reaches it through g_currentMission.soilFertilityManager.soilSystem.

FieldConditions = FieldConditions or {}

-- One result table and one sources table, reused by every call (the first readers call
-- about once per vehicle per 4 Hz solve, so a call allocates nothing). A caller that
-- needs the values after its next call copies them.
local result = { sources = {} }

local function isFinite(v)
    return type(v) == "number" and v == v and math.abs(v) ~= math.huge
end

--- The world point's field id (a farmland id), or nil outside any field. Never creates.
local function fieldIdAt(soil, x, z)
    local hm = soil.hookManager
    if hm == nil or type(hm.getFieldIdAtWorldPosition) ~= "function" then return nil end
    local ok, fid = pcall(hm.getFieldIdAtWorldPosition, hm, x, z, false)
    if ok and type(fid) == "number" and fid > 0 then return fid end
    return nil
end

--- The Seasonal Crop Stress manager, or nil when absent.
local function waterSource()
    local cs = g_currentMission ~= nil and g_currentMission.cropStressManager or nil
    if cs ~= nil and type(cs.getFieldWater) == "function" then return cs end
    return nil
end

---@param x number world x
---@param z number world z
---@return table|nil { fieldId, mm, tawMm, fieldCapacity, aboveFcMm, frozen, compaction, sources }
function SoilFertilitySystem:getFieldConditions(x, z)
    if not isFinite(x) or not isFinite(z) then return nil end
    local fieldId = fieldIdAt(self, x, z)
    if fieldId == nil then return nil end

    local r, src = result, result.sources
    r.fieldId, r.mm, r.tawMm, r.fieldCapacity = fieldId, nil, nil, nil
    r.aboveFcMm, r.frozen, r.compaction = nil, nil, nil
    src.water, src.frozen, src.compaction = nil, nil, nil

    -- Water: no Seasonal Crop Stress (absent, off, or without getFieldWater) leaves all
    -- three nil. There is no fallback to the 0 to 1 fraction.
    local cs = waterSource()
    if cs ~= nil then
        local ok, w = pcall(cs.getFieldWater, cs, fieldId, x, z)
        if ok and type(w) == "table" and isFinite(w.mm) and isFinite(w.tawMm) then
            r.mm = w.mm
            r.tawMm = w.tawMm
            r.fieldCapacity = isFinite(w.fieldCapacity) and w.fieldCapacity or nil
            r.aboveFcMm = math.max(0, w.mm - w.tawMm)
            src.water = "SeasonalCropStress.getFieldWater (cell or pixel at the point, else the field)"
        end
    end

    -- Frozen: the map wide rule. nil when the rule is not there.
    -- isFrozen() is false both for "thawed" and for "no temperature read yet", so the
    -- answer is a boolean only while a reading exists (hasReading), else nil.
    local fg = self.frozenGround
    if fg ~= nil and type(fg.hasReading) == "function" and fg:hasReading() then
        r.frozen = fg:isFrozen()
        src.frozen = "FrozenGround.isFrozen (map wide two day mean)"
    end

    -- Compaction: the value map at the point, else the field value. The field is only
    -- looked up, never created.
    local vm = self.valueMaps
    if self:vmAvailable() and type(vm.readValueAtWorld) == "function" then
        local okV, v = pcall(vm.readValueAtWorld, vm, "compaction", x, z)
        if okV and isFinite(v) then
            r.compaction = v
            src.compaction = "value map at the point"
        end
    end
    if r.compaction == nil then
        local field = self:getOrCreateField(fieldId, false)
        if field ~= nil and isFinite(field.compaction) then
            r.compaction = field.compaction
            src.compaction = "field value"
        end
    end
    return r
end

local function fmt(v, f)
    if v == nil then return "nil" end
    if type(v) == "number" then return string.format(f or "%.2f", v) end
    return tostring(v)
end

--- Console text for one point (also the check a person can make by hand).
function FieldConditions.describe(soil, x, z)
    if soil == nil then return "soil system not initialised" end
    local c = soil:getFieldConditions(x, z)
    if c == nil then return string.format("no field at %.1f, %.1f", x or 0, z or 0) end
    local s = c.sources
    return table.concat({
        string.format("field %d at %.1f, %.1f", c.fieldId, x, z),
        string.format("  mm %s, tawMm %s, fieldCapacity %s, aboveFcMm %s  [%s]",
            fmt(c.mm), fmt(c.tawMm), fmt(c.fieldCapacity), fmt(c.aboveFcMm), s.water or "no source"),
        string.format("  frozen %s  [%s]", fmt(c.frozen), s.frozen or "no source"),
        string.format("  compaction %s  [%s]", fmt(c.compaction, "%.1f"), s.compaction or "no source"),
    }, "\n")
end

--- sfFieldConditions [x z]: the point given, else the player's position.
function consoleFieldConditions(x, z)
    local mission = g_currentMission
    local sfm = mission ~= nil and mission.soilFertilityManager or nil
    local soil = sfm ~= nil and sfm.soilSystem or nil
    if soil == nil then return "soil system not initialised" end
    local px, pz = tonumber(x), tonumber(z)
    if px == nil or pz == nil then
        local player = g_localPlayer or mission.player
        if player == nil or player.rootNode == nil or getWorldTranslation == nil then
            return "usage: sfFieldConditions [x z]"
        end
        local wx, _, wz = getWorldTranslation(player.rootNode)
        px, pz = wx, wz
    end
    return FieldConditions.describe(soil, px, pz)
end
