-- Repeated low-dose boom strips must bank sub-step pH on the same raster cell.
-- The whole-field pH writer already banks its remainders; this covers the
-- installed positional strip path that was losing each frame independently.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua

local oldServer = g_server
g_server = true

local def = PositionalPH.phDef()
local upr = PositionalPH.unitsPerRaw()
local appliedSteps = 0
local vm = {
    available = true,
    terrainSize = 2048,
    getGrainMetres = function() return 2 end,
    getLayerEntry = function(_, key)
        if key == PositionalPH.PH_LAYER then return { def = def } end
    end,
    setPolygonWhere = function() return true end,
    applyRawDeltaToPolygonBand = function(_, _, _, delta)
        appliedSteps = appliedSteps + delta
        return {}
    end,
}
PositionalPH.centresInQuad = function() return { { x = 1, z = 1 } } end
local field = { _phSeedScalar = 5 }
local s = setmetatable({ fieldData = { [13] = field }, valueMaps = vm,
    _phDomainKey = function() return 'field-13-domain-1' end,
    _phRefreshScalar = function() end,
}, { __index = SoilFertilitySystem })

local function strip(y, now)
    local sd = { product = 'LIME', dPH = upr * 0.3 * 0.0002, area = 1, isTrueLime = true }
    return s:_phPassStrip(13, field, sd, 0, y, 2, y, 2, now)
end

T.eq('first strip only establishes its anchor', strip(0, 1), 'seeded')
T.eq('first sub-step strip stays on its cell', strip(1, 2), 'held')
T.eq('a later pass starts a fresh anchor', strip(2, 2000), 'seeded')
T.eq('first post-pause sub-step stays on its cell', strip(3, 2001), 'held')
T.eq('second post-pause sub-step stays on its cell', strip(4, 2002), 'held')
T.eq('later pass completes the same cell dose', strip(5, 2003), 'written')
T.eq('banked strips produce one raw step, not zero or multiple', appliedSteps, 1)
local bank = field._phStripPending
local pending = bank and bank.cells and bank.cells['512:512']
T.ok('sub-step remainder remains attached to the same cell', pending ~= nil)
T.near('remainder stays below one raw step', math.abs(pending and pending.amount or 0), upr * 0.2, upr * 1e-7)

g_server = oldServer
