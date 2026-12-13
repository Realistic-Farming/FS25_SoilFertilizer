-- The strip carry bank is per raster cell and per pH domain, whole raw steps are
-- grouped by their own size, a refused footprint ends the pass without replaying
-- cells, and a missing terrain size writes nothing. SOIL-PH-strip-substep-carry
-- covers the sub-step accumulation on one cell; this covers the edges around it.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua

local oldServer = g_server
g_server = true
local oldCentres = PositionalPH.centresInQuad

local def = PositionalPH.phDef()
local upr = PositionalPH.unitsPerRaw()

local function rig(cells)
  local r = { calls = {}, refuse = false, domain = 'd1' }
  r.vm = {
    available = true,
    terrainSize = 2048,
    getGrainMetres = function() return 2 end,
    getLayerEntry = function(_, key)
      if key == PositionalPH.PH_LAYER then return { def = def } end
    end,
    setPolygonWhere = function() return true end,
    applyRawDeltaToPolygonBand = function(_, _, _, delta)
      r.calls[#r.calls + 1] = delta
      if r.refuse then return nil end
      return {}
    end,
  }
  r.field = { _phSeedScalar = 5 }
  r.sys = setmetatable({ fieldData = { [13] = r.field }, valueMaps = r.vm,
    _phDomainKey = function() return r.domain end,
    _phRefreshScalar = function() end,
  }, { __index = SoilFertilitySystem })
  PositionalPH.centresInQuad = function() return cells end
  r.strip = function(y, now, k)
    local sd = { product = 'LIME', dPH = upr * k * 0.0002, area = 1, isTrueLime = true }
    return r.sys:_phPassStrip(13, r.field, sd, 0, y, 2, y, 2, now)
  end
  return r
end
local function sorted(list)
  local c = {}
  for i = 1, #list do c[i] = list[i] end
  table.sort(c)
  return table.concat(c, ',')
end

-- k is the dose a frame leaves on a cell, in raw steps.

-- A changed pH domain starts a new bank rather than carrying the old remainder.
local r = rig({ { x = 1, z = 1 } })
T.eq('domain: first strip seeds', r.strip(0, 1, 0.4), 'seeded')
T.eq('domain: sub-step strip banks', r.strip(1, 2, 0.4), 'held')
r.domain = 'd2'
T.eq('domain: sub-step strip after the change banks', r.strip(2, 3, 0.4), 'held')
local bank = r.field._phStripPending
T.eq('domain: the bank is bound to the new domain', bank and bank.domainKey, 'd2')
local cell = bank and bank.cells and bank.cells['512:512']
T.near('domain: only the new domain dose is banked', cell and cell.amount or -1, upr * 0.4, upr * 1e-7)
T.eq('domain: nothing was written', #r.calls, 0)

-- Cells with different banked totals leave as different raw steps, each keeping its own remainder.
r = rig({ { x = 1, z = 1 }, { x = 5, z = 1 } })
r.field._phStripPending = { domainKey = 'd1', cells = { ['514:512'] = { x = 5, z = 1, amount = upr * 1.0 } } }
T.eq('grouping: first strip seeds', r.strip(0, 1, 1.2), 'seeded')
T.eq('grouping: whole-step strip writes', r.strip(1, 2, 1.2), 'written')
T.eq('grouping: each cell leaves as its own raw step', sorted(r.calls), '1,2')
bank = r.field._phStripPending
local a = bank and bank.cells and bank.cells['512:512']
local b = bank and bank.cells and bank.cells['514:512']
T.near('grouping: first cell keeps its remainder', a and a.amount or -1, upr * 0.2, upr * 1e-7)
T.near('grouping: second cell keeps its remainder', b and b.amount or -1, upr * 0.2, upr * 1e-7)

-- A refused footprint ends the pass: later frames write nothing, even once the map accepts again.
r = rig({ { x = 1, z = 1 } })
T.eq('refusal: first strip seeds', r.strip(0, 1, 1.2), 'seeded')
r.refuse = true
T.eq('refusal: a refused footprint holds the pass', r.strip(1, 2, 1.2), 'held')
T.eq('refusal: the refused write was attempted once', #r.calls, 1)
r.refuse = false
T.eq('refusal: the pass stays held after the map accepts again', r.strip(2, 3, 1.2), 'held')
T.eq('refusal: the held pass replays no cells', #r.calls, 1)

-- Without a terrain size the cells cannot be keyed, so the strip writes nothing.
r = rig({ { x = 1, z = 1 } })
T.eq('terrain: first strip seeds', r.strip(0, 1, 1.2), 'seeded')
r.vm.terrainSize = nil
T.eq('terrain: a missing terrain size holds', r.strip(1, 2, 1.2), 'held')
T.eq('terrain: nothing was written', #r.calls, 0)

PositionalPH.centresInQuad = oldCentres
g_server = oldServer
