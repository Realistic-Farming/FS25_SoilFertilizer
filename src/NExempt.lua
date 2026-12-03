-- NExempt.lua
-- [#1192] The one read of "is this crop soybean or pea", the crops whose yield and
-- growth soil N does not limit. Every user calls this file; none keeps a crop list
-- of its own. The list is SoilConstants.N_EXEMPT_CROPS.

NExempt = NExempt or {}

--- True when `name` (a fruit name, any letter case) is soybean, pea or peas.
--- Reads no growth state: the yield rule and the growth bands apply by crop.
---@param name string|nil
---@return boolean
function NExempt.isExemptCropName(name)
    if type(name) ~= 'string' then return false end
    local set = SoilConstants and SoilConstants.N_EXEMPT_CROPS
    if type(set) ~= 'table' then return false end
    return set[string.lower(name)] == true
end

--- True when the fruit type with this index is soybean, pea or peas. An unknown
--- index (bare ground reads no fruit) is false.
---@param fruitTypeIndex number|nil
---@return boolean
function NExempt.isExemptFruitIndex(fruitTypeIndex)
    if fruitTypeIndex == nil or g_fruitTypeManager == nil
        or type(g_fruitTypeManager.getFruitTypeByIndex) ~= 'function' then
        return false
    end
    local desc = g_fruitTypeManager:getFruitTypeByIndex(fruitTypeIndex)
    return desc ~= nil and NExempt.isExemptCropName(desc.name)
end
