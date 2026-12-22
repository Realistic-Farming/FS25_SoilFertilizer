-- SF-sprayer-debug-console_test.lua: sfSprayerDebug as a real engine console command that
-- prints what a swath-width diagnosis needs.
--   SoilSprayerDebug was only a global Lua function; the engine console runs registered
--   commands only, so the player could not run it. main.lua now registers sfSprayerDebug
--   (addConsoleCommand, as sfCompostStatus), finds the sprayer on the controlled vehicle or
--   its attached implement, and prints the active spray type (index, fill type names), the
--   current fill type name, each spray type's usageScale.workingWidth, each work area's
--   getWorkAreaWidth, and the width Soil uses for its footprint with the path taken.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/utils/SoilUtils.lua, src/hooks/HookManager.lua
--!text: src/main.lua

local function textOf(path) return ((SOURCE_TEXT and SOURCE_TEXT[path]) or ""):gsub("\r\n", "\n") end
local MAIN = textOf("src/main.lua")

-- Run main.lua's own console block: the function, its console wrapper and the registration.
local a = MAIN:find("\nfunction SoilSprayerDebug()", 1, true)
local b = a and MAIN:find("\n-- Expose global console functions", a, true)
T.ok("main.lua holds the sprayer debug block", a ~= nil and b ~= nil)

local registry = {}
addConsoleCommand = function(name, _, funcName, target) registry[name] = { f = funcName, t = target } end
assert(load(MAIN:sub(a, b), "=main.lua sprayer debug", "t", _ENV))()

T.ok("sfSprayerDebug is registered as an engine console command", registry["sfSprayerDebug"] ~= nil)

local function capture(fn)
  local lines, real = {}, print
  print = function(...) local t = {} for k = 1, select("#", ...) do t[k] = tostring((select(k, ...))) end lines[#lines + 1] = table.concat(t, " ") end
  local ok, err = pcall(fn)
  print = real
  return table.concat(lines, "\n"), ok, err
end
local function has(out, s) return out:find(s, 1, true) ~= nil end

g_fillTypeManager = { getFillTypeByIndex = function(_, idx) return { name = "FT" .. tostring(idx) } end }

local function sprayer(nodesAtCentre, withWorkAreas)
  local was = { { start = 11, width = 12, height = 13, sprayType = nil }, { start = 14, sprayType = 2 } }
  if nodesAtCentre == 'one' then was = { { start = 11 } } end
  return {
    configFileName = "data/vehicles/spreader.xml",
    spec_sprayer = {
      workAreaParameters = { sprayType = 2, isActive = true },
      effects = {},
      sprayTypes = {
        { index = 1, fillTypes = { [5] = true, [6] = true }, usageScale = { workingWidth = 18 } },
        { index = 2, fillTypes = { 7 }, usageScale = { workingWidth = 24, workAreaIndex = 1 } },
      },
      usageScale = { workingWidth = 12 },
    },
    spec_workArea = { workAreas = withWorkAreas and was or {} },
    getSprayerFillUnitIndex = function() return 1 end,
    getFillUnitFillType = function() return 7 end,
    getAreEffectsVisible = function() return true end,
    getActiveSprayType = function(self) return self.spec_sprayer.sprayTypes[2] end,
    getWorkAreaWidth = function(_, i) return i == 1 and 15.5 or 17.25 end,
    rootNode = 1, components = { { node = 1 } },
  }
end

local function run(veh)
  g_localPlayer = { getCurrentVehicle = function() return veh end, getIsInVehicle = function() return veh ~= nil end }
  g_SoilFertilityManager = { soilSystem = { hookManager = HookManager.new() } }
  local out, ok, err = capture(function() return registry["sfSprayerDebug"].t[registry["sfSprayerDebug"].f](registry["sfSprayerDebug"].t) end)
  return out, ok, err
end

-- Fallback path: no node span (all nodes at one point), width from the active spray type.
getWorldTranslation = function() return 0, 0, 0 end
localToLocal = function() return 0, 0, 0 end
localToWorld = function(_, x, y, z) return x, y, z end
local out, ok, err = run(sprayer(true, true))
T.ok("console run raises nothing", ok == true)
T.ok("prints the active spray type index and its fill type names", has(out, "activeSprayType.index=2  fillTypes=[FT7]") and has(out, "sprayType[1]: fillTypes=[FT5,FT6]"))
T.ok("prints the current fill type name", has(out, "currentFillType=FT7"))
T.ok("prints each spray type's usageScale.workingWidth",
  has(out, "usageScale.workingWidth=18") and has(out, "usageScale.workingWidth=24"))
T.ok("prints each work area's getWorkAreaWidth", has(out, "workArea[1]: getWorkAreaWidth=15.5") and has(out, "workArea[2]: getWorkAreaWidth=17.25  sprayType=2"))
out = run(sprayer(true, false))
T.ok("names the path taken (fallback) and the width used",
  has(out, "path=fallback (working width)") and has(out, "implWorkingWidth=15.5") and has(out, "sprayTypeWorkingWidth=15.5") and has(out, "Soil footprint span=15.50 m"))

-- A single work-area node is no span: the fallback is used even though one node exists.
out = run(sprayer('one', true))
T.ok("one node is a fallback, not a boom", has(out, "boomNodes=1  ") and has(out, "path=fallback (working width)"))

-- Engine shape: sprayType.fillTypes is an array of fill type NAME strings.
local named = sprayer(true, true)
named.spec_sprayer.sprayTypes[1].fillTypes = { "LIQUIDFERTILIZER", "MANURE" }
named.spec_sprayer.sprayTypes[2].fillTypes = { "UREA" }
out = run(named)
T.ok("prints fill type names given as strings (engine shape)",
  has(out, "sprayType[1]: fillTypes=[LIQUIDFERTILIZER,MANURE]") and has(out, "activeSprayType.index=2  fillTypes=[UREA]"))

-- Implement case: the player drives a tractor, the spreader is attached.
local impl = sprayer(true, true)
local tractor = { configFileName = "data/vehicles/tractor.xml",
  spec_attacherJoints = { attachedImplements = { { object = impl } } } }
out = run(tractor)
T.ok("a tractor with an attached spreader dumps the spreader", has(out, "Vehicle: data/vehicles/spreader.xml"))

-- Boom path: two spread nodes.
local pos = { [11] = { -6, 0, -8 }, [12] = { 6, 0, 8 }, [13] = { -6, 0, -8 } }
getWorldTranslation = function(n) local p = pos[n] or { 0, 0, 0 } return p[1], p[2], p[3] end
localToLocal = function(n) local p = pos[n] or { 0, 0, 0 } return p[1], 0, 0 end
out = run(sprayer(false, true))
T.ok("names the boom nodes path", has(out, "path=boom nodes"))
T.ok("prints the footprint span", has(out, "Soil footprint span=20.00 m"))
