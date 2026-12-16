-- SOIL-HELPER-BUY-double_booking_test.lua: validates secondary product credit
-- against the sprayer source recorded for the current pass.
--
--   H1  external-fill pass and same-product local unit: primary product once;
--   H2  external-fill pass and different-product secondary: both products once;
--   H3  self-sourced pass: driving unit excluded, different secondary retained;
--   H4  two local tanks of one product: the distinct secondary still replays;
--   H5  nurse-vehicle source: a local same-product secondary still replays;
--   H6  no-fill pass: the inactive work area performs no application or replay.
--
-- This source-model fixture tests Soil's installed work-area hook. It does not
-- measure native external-fill billing or physical tank movement.
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, src/ui/SoilHUD.lua

FillType = FillType or { UNKNOWN = 0 }

local FT = {
  UREA    = { name = "UREA",    index = 50, massPerLiter = 0.00077 },
  COMPOST = { name = "COMPOST", index = 51, massPerLiter = 0.0006  },
}
local BY_INDEX, BY_NAME = {}, {}
for _, ft in pairs(FT) do BY_INDEX[ft.index] = ft; BY_NAME[ft.name] = ft end
local savedFtm = g_fillTypeManager
g_fillTypeManager = {
  getFillTypeByIndex = function(_, i) return BY_INDEX[i] end,
  getFillTypeByName  = function(_, n) return BY_NAME[n] end,
}

local savedSprayer, savedUtils, savedSfm = Sprayer, Utils, g_SoilFertilityManager
FillType = FillType or { UNKNOWN = 0 }
ToolType = ToolType or { UNDEFINED = 0 }
-- The engine's composition helpers, as RSF-F226d models them: the installer
-- appends the real hook through these.
Utils = {
  prependedFunction = function(orig, new)
    return function(...) new(...) if orig then return orig(...) end end
  end,
  appendedFunction = function(orig, new)
    return function(...)
      local r = orig and { orig(...) } or {}
      new(...)
      return unpack(r)
    end
  end,
}
local function newWorld()
  local seen = { calls = {}, coverage = {} }
  local soilSys = {
    fieldData = { [7] = { sessionCoverageCells = { ["1:1"] = true }, sessionCoverageFraction = 0.0 } },
    onFertilizerApplied = function(_s, fid, ftIdx, liters) seen.calls[#seen.calls + 1] = { fid = fid, ft = ftIdx, liters = liters } end,
    trackSprayerCoverage = function(_s, fid, liters, name) seen.coverage[#seen.coverage + 1] = { name = name, liters = liters } end,
    markBoomCells = function() end, paintBoomStrip = function() end,
    applyBurnEffect = function() end, applyScorchEffect = function() end,
    onHerbicideAppliedDirect = function() end, onInsecticideAppliedDirect = function() end, onFungicideAppliedDirect = function() end,
  }
  g_SoilFertilityManager = { settings = { enabled = true, overlapPrevention = false, debugMode = false }, soilSystem = soilSys }
  local hookMgr = setmetatable({
    hooks = {}, register = function() end, registerCleanup = function() end,
    getFieldIdAtWorldPosition = function() return 7 end,
    getBoomCellPositions = function() return { { x = 10, z = 10 } } end,
    getBoomLineEndpoints = function() return nil end,
    _sectionScratch = {},
    customFillTypePrices = {},
    customProductIndices = { [50] = true, [51] = true, [52] = true },
    refusedProducts = {},
  }, { __index = HookManager })
  return seen, hookMgr
end
--- opts.units: the local fill units; opts.source: "self" | "other" | "none";
--- opts.sourceIndex: what native wrote into sprayVehicleFillUnitIndex;
--- opts.ownIndex: what getSprayerFillUnitIndex() answers.
local function newSprayer(opts)
  local v = {
    isServer = true, id = "veh1",
    spec_workArea = { workAreas = {} },
    spec_variableWorkWidth = { sections = { { isActive = true } } },
    _sfRootX = 10, _sfRootZ = 10,
    getIsTurnedOn = function() return true end,
    getLastSpeed  = function() return 8.0 end,
    getSprayerFillUnitIndex = function() return opts.ownIndex or 1 end,
    getFillUnitFillLevel = function(_s, i) local u = opts.units[i]; return u and u.fillLevel or 0 end,
    getFillUnitFillType  = function(_s, i) local u = opts.units[i]; return u and u.fillType or 0 end,
    getOwnerFarmId = function() return 1 end,
    addFillUnitFillLevel = function() return 0 end,
    raiseDirtyFlags = function() end,
  }
  local source = nil
  if opts.source == "self" then source = v elseif opts.source == "other" then source = { id = "nurse" } end
  v.spec_sprayer = {
    workAreaParameters = {
      sprayFillType = opts.drivingType or 50, usage = 2.0,
      sprayFillLevel = opts.sprayFillLevel == nil and 900 or opts.sprayFillLevel,
      isActive = opts.isActive ~= false,
      sprayVehicle = source, sprayVehicleFillUnitIndex = opts.sourceIndex,
    },
    effects = {}, sprayTypes = {},
  }
  v.spec_fillUnit = { fillUnits = opts.units }
  local classTable = {}
  classTable.processSprayerArea = function(self)
    if self.spec_sprayer.workAreaParameters.sprayFillLevel <= 0 then return 0, 0 end
    return 250, 3
  end
  v.processSprayerArea = classTable.processSprayerArea
  local wa = { functionName = "processSprayerArea" }
  wa.processingFunction = v.processSprayerArea
  table.insert(v.spec_workArea.workAreas, wa)
  return v
end
local function runPass(opts)
  Sprayer = { onStartWorkAreaProcessing = function() end, onEndWorkAreaProcessing = function() end }
  local seen, hookMgr = newWorld()
  HookManager.installSprayerAreaHook(hookMgr)
  local v = newSprayer(opts)
  Sprayer.onStartWorkAreaProcessing(v, 16)
  v.spec_workArea.workAreas[1].processingFunction(v, v.spec_workArea.workAreas[1], 16)
  Sprayer.onEndWorkAreaProcessing(v, 16, true)
  return seen, v
end
local function countOf(seen, ftIdx)
  local n = 0
  for _, c in ipairs(seen.calls) do if c.ft == ftIdx then n = n + 1 end end
  return n
end

-- helper buy: nothing is drained from a local unit, the product is bought
do
  local units = { [1] = { fillLevel = 900, fillType = 50 } }
  local seen = runPass({ units = units, source = "none", sourceIndex = nil, ownIndex = 1 })
  T.eq("H1a: a helper-bought pass with the pass product in the local tank credits it exactly ONCE", countOf(seen, 50), 1)
  T.eq("H1b: and books nothing else", #seen.calls, 1)
  T.eq("H1c: the full tank is left as it was", units[1].fillLevel, 900)
end
do
  local units = { [1] = { fillLevel = 900, fillType = 50 }, [2] = { fillLevel = 500, fillType = 51 } }
  local seen = runPass({ units = units, source = "none", sourceIndex = nil, ownIndex = 1 })
  T.eq("H2a: helper buy: the pass product once", countOf(seen, 50), 1)
  T.eq("H2b: helper buy: a secondary of a different product still replays, once", countOf(seen, 51), 1)
  T.eq("H2c: two credits in all", #seen.calls, 2)
end
do
  local units = { [1] = { fillLevel = 900, fillType = 50 }, [2] = { fillLevel = 500, fillType = 51 } }
  local seen = runPass({ units = units, source = "self", sourceIndex = 1, ownIndex = 1 })
  T.eq("H3a: hand-driven, driving tank excluded by identity: pass product once", countOf(seen, 50), 1)
  T.eq("H3b: hand-driven, the secondary once", countOf(seen, 51), 1)
  T.ok("H3c: hand-driven, the secondary is really drained (no helper refund)", units[2].fillLevel < 500)
end
do
  local units = { [1] = { fillLevel = 900, fillType = 50 }, [2] = { fillLevel = 500, fillType = 50 } }
  local seen = runPass({ units = units, source = "self", sourceIndex = 1, ownIndex = 1 })
  T.eq("H4a: hand-driven with two distinct tanks of one product: the second tank still replays", countOf(seen, 50), 2)
  T.ok("H4b: and is drained", units[2].fillLevel < 500)
end
do
  local units = { [1] = { fillLevel = 0, fillType = 50 }, [2] = { fillLevel = 500, fillType = 50 } }
  local seen = runPass({ units = units, source = "other", sourceIndex = 1, ownIndex = 1 })
  T.eq("H5a: a nurse vehicle is a distinct native source, so local same-product secondary credit remains", countOf(seen, 50), 2)
  T.ok("H5b: the local secondary is still drained", units[2].fillLevel < 500)
end
do
  local units = { [1] = { fillLevel = 0, fillType = 50 }, [2] = { fillLevel = 500, fillType = 50 } }
  local seen = runPass({ units = units, source = "none", sourceIndex = nil, ownIndex = 1,
    sprayFillLevel = 0, isActive = false })
  T.eq("H6a: empty native fill level produces no Soil application", #seen.calls, 0)
  T.eq("H6b: and the local same-product unit is left untouched", units[2].fillLevel, 500)
end

Sprayer, Utils, g_SoilFertilityManager = savedSprayer, savedUtils, savedSfm
g_fillTypeManager = savedFtm
