-- sf_soilstatus_console_test.lua - soilStatus as a real engine console command.
--   soilStatus was only a global Lua function (getfenv(0)["soilStatus"]), never passed to
--   addConsoleCommand, and the engine console only runs registered commands. It is now
--   registered by SoilSettingsGUI:registerConsoleCommands and returns the report that
--   soilStatus() prints. Read-only: it never writes a setting.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/FrozenGround.lua, src/SoilFertilitySystem.lua, src/settings/SoilSettingsGUI.lua
--!text: src/main.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end

-- main.lua cannot be sourced whole: run the status functions from its own text.
local MAIN = ((SOURCE_TEXT and SOURCE_TEXT["src/main.lua"]) or ""):gsub("\r\n", "\n")
local a = MAIN:find("function soilStatus()", 1, true)
local b = a and MAIN:find("\nfunction SoilSprayerDebug()", a, true)
T.ok("main.lua status block found", a ~= nil and b ~= nil)
assert(load(MAIN:sub(a, b), "=src/main.lua status", "t"))()

-- The engine: addConsoleCommand stores (name, funcName, target); a call runs target[funcName](target, ...).
local registry = {}
addConsoleCommand = function(name, _, funcName, target) registry[name] = { f = funcName, t = target } end
local function engineCall(name, ...)
  local r = registry[name]
  if r == nil then return "Unknown command" end
  return r.t[r.f](r.t, ...)
end

local gui = SoilSettingsGUI.new()
gui:registerConsoleCommands()
T.ok("soilStatus is registered as an engine console command", registry["soilStatus"] ~= nil)
T.ok("the other status commands are still registered",
     registry["soilfertility"] ~= nil and registry["SoilShowSettings"] ~= nil)

local function fgFrozen()
  local fg = FrozenGround.new()
  fg:fromTable({ frozen = true, warmDays = 1 }); fg:sample(1, -3)
  return fg
end
local function mgr(enabled)
  return {
    settings = { enabled = enabled, getDifficultyName = function() return "Realistic" end },
    soilSystem = { frozenGround = fgFrozen() },
  }
end
local function captured(fn)
  local out, real = {}, print
  print = function(x) out[#out + 1] = tostring(x) end
  local ok, res = pcall(fn)
  print = real
  if not ok then error(res, 0) end
  return res, out
end

-- Server: the command answers with the same report soilStatus() prints.
g_SoilFertilityManager = mgr(true); g_server = {}
local ans = engineCall("soilStatus")
local _, printed = captured(function() soilStatus() end)
T.ok("server: answers with the status report", type(ans) == "string" and ans:find("=== Soil & Fertilizer Status ===", 1, true) ~= nil)
T.ok("server: shows Role Server and the ground line",
     ans:find("Role: Server", 1, true) ~= nil and ans:find("Ground: frozen, leaching paused (1/2 warm days to thaw)", 1, true) ~= nil)
T.eq("server: same text as soilStatus() prints", ans, printed[1])

-- Client: own role and the client note.
g_server = nil; g_client = {}
ans = engineCall("soilStatus")
T.ok("client: Role Client and the client note",
     ans:find("Role: Client", 1, true) ~= nil and ans:find("[this client's own reading; the server's soil values apply]", 1, true) ~= nil)

-- Mod switched off: still reports, says Enabled: false.
g_server = {}; g_client = nil
g_SoilFertilityManager = mgr(false)
ans = engineCall("soilStatus")
T.ok("mod off: reports Enabled: false", ans:find("Enabled: false", 1, true) ~= nil)

-- No soil system (no fields yet): reports ground unknown, does not raise.
g_SoilFertilityManager = { settings = mgr(true).settings }
ans = engineCall("soilStatus")
T.ok("no soil system: Ground: unknown", ans:find("Ground: unknown", 1, true) ~= nil)

-- Mission or manager not started: a plain answer, no error.
g_SoilFertilityManager = nil
ans = engineCall("soilStatus")
T.eq("before the mod is initialised: plain answer", ans, "Soil & Fertilizer Mod not initialized")
local _, p2 = captured(function() soilStatus() end)
T.eq("before init: soilStatus() prints the same", p2[1], "Soil & Fertilizer Mod not initialized")

-- Read-only: the command leaves every setting alone.
local m = mgr(true)
g_SoilFertilityManager = m
local before = {}
for k, v in pairs(m.settings) do before[k] = v end
engineCall("soilStatus")
local same = true
for k, v in pairs(m.settings) do if before[k] ~= v then same = false end end
for k, v in pairs(before) do if m.settings[k] ~= v then same = false end end
T.ok("read-only: settings unchanged", same)
g_SoilFertilityManager, g_server, g_client = nil, nil, nil

-- Help text lists it.
local _, help = captured(function() gui:consoleCommandHelp() end)
local listed = false
for _, l in ipairs(help) do if l:find("^soilStatus %-") then listed = true end end
T.ok("soilfertility help lists soilStatus", listed)
