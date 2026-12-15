-- sf_perf_biomass_probe_idle_test.lua - the crop-biomass probe does nothing for a tool
-- with no active work area.
--   WorkArea:onUpdateTick raises onStartWorkAreaProcessing every tick for every ticking
--   tool, parked or raised included. The probe used to read the tool's position and the
--   crop density maps on each of those ticks (perf audit 2026-12-12: 6 to 9 microseconds
--   and about half of the mod's garbage per frame with two parked tools). It now asks the
--   engine's own getIsWorkAreaActive first and returns when no work area is active.
--   The tests count the probe's reads (getWorldTranslation and sampleCropBiomassAt), not
--   time. A working tool must still be sampled (the green-manure credit), the stash is
--   reset on every tick, and a tool the probe cannot judge is sampled as before.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/hooks/HookManager.lua

-- Utils.appendedFunction is the engine's own body (utils/Utils.lua:380-401).
Utils = Utils or {}
function Utils.appendedFunction(oldFunc, newFunc)
  return oldFunc ~= nil and function(...)
    oldFunc(...)
    return newFunc(...)
  end or newFunc
end
local reads, samples = 0, 0
getWorldTranslation = function(_node) reads = reads + 1; return 5, 0, 7 end
local settings = { enabled = true, residueIncorporation = true, compactionEnabled = true }
g_SoilFertilityManager = { settings = settings }

local function newHM()
  local hm = HookManager.new()
  hm.sampleCropBiomassAt = function(_self, _x, _z) samples = samples + 1; return 0.6 end
  hm.sampleGrassStateAt = function() return "grass" end
  hm.isDeepGrasslandTool = function() return true end
  return hm
end
local function tool(areas, activeFn)
  return { isServer = true, rootNode = 1, spec_workArea = { workAreas = areas },
           getIsWorkAreaActive = activeFn }
end
local function install()
  local C = { onStartWorkAreaProcessing = function() end }
  newHM():installCropBiomassProbe(C, "Cultivator")
  return C
end
local function reset() reads, samples = 0, 0 end

-- A. a parked tool: every tick is free
do
  local C = install()
  local v = tool({ { type = 1 } }, function() return false end)
  v._sfCropBiomass = 0.9           -- a stale value from an earlier working tick
  v._sfGrassRestore = "stale"
  reset()
  for _ = 1, 100 do C.onStartWorkAreaProcessing(v, 16) end
  T.eq("A1 100 parked ticks read no position", reads, 0)
  T.eq("A2 100 parked ticks sample no crop biomass", samples, 0)
  T.eq("A3 the stash is still reset on a parked tick", v._sfCropBiomass, 0)
  T.eq("A4 the grass snapshot is cleared on a parked tick", v._sfGrassRestore, nil)
end

-- B. a working tool is sampled, once per tick
do
  local C = install()
  local v = tool({ { type = 1 } }, function() return true end)
  reset()
  for _ = 1, 10 do C.onStartWorkAreaProcessing(v, 16) end
  T.eq("B1 10 working ticks read the position 10 times", reads, 10)
  T.eq("B2 10 working ticks sample 10 times", samples, 10)
  T.eq("B3 the sampled factor is stashed", v._sfCropBiomass, 0.6)
  T.eq("B4 the grass snapshot is taken when a deep grassland tool works", v._sfGrassRestore, "grass")
end

-- C. several areas: one active area is enough; auxiliary areas do not count
do
  WorkAreaType = { AUXILIARY = 99 }
  local C = install()
  local v = tool({ { type = 1, on = false }, { type = 1, on = true } }, function(_s, a) return a.on end)
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("C1 the second of two areas is active: sampled", samples, 1)
  v = tool({ { type = 1, on = false }, { type = 99, on = true } }, function(_s, a) return a.on end)
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("C2 only an auxiliary area is 'active': not sampled", samples, 0)
  v = tool({}, function() return true end)
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("C3 no work areas at all: not sampled", samples, 0)
  WorkAreaType = nil
end

-- D. what the probe cannot judge is sampled as before
do
  local C = install()
  local v = { isServer = true, rootNode = 1 }
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("D1 no work-area spec: sampled as before", samples, 1)
  v = { isServer = true, rootNode = 1, spec_workArea = { workAreas = { { type = 1 } } } }
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("D2 no getIsWorkAreaActive: sampled as before", samples, 1)
  v = tool({ { type = 1 } }, function() error("boom") end)
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("D3 getIsWorkAreaActive throws: sampled as before", samples, 1)
  v = tool({ { type = 1 } }, function() return true end); v.isServer = false
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("D4 a client reads nothing either way", reads + samples, 0)
end

-- E. the settings gates still come first
do
  local C = install()
  local v = tool({ { type = 1 } }, function() return true end)
  settings.residueIncorporation = false; settings.compactionEnabled = false
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("E1 residue setting off, no grass tool: nothing read", reads + samples, 0)
  settings.residueIncorporation = true; settings.compactionEnabled = true
  settings.enabled = false
  reset(); C.onStartWorkAreaProcessing(v, 16)
  T.eq("E2 mod disabled: nothing read", reads + samples, 0)
  settings.enabled = true
end

-- F. a tool raised, then lowered: the first lowered tick is sampled
do
  local C = install()
  local lowered = false
  local v = tool({ { type = 1 } }, function() return lowered end)
  reset()
  for _ = 1, 5 do C.onStartWorkAreaProcessing(v, 16) end
  lowered = true
  C.onStartWorkAreaProcessing(v, 16)
  T.eq("F1 five raised ticks and one lowered tick: one sample", samples, 1)
  T.eq("F2 the lowered tick stashes the factor", v._sfCropBiomass, 0.6)
end
