-- sf_leach_server_only_test.lua - rain and irrigation leaching run on the server only.
--   environment.update runs on every machine, and HookManager:installWeatherHook calls
--   SoilFertilitySystem:onEnvironmentUpdate on each one. A multiplayer client holds a copy
--   of fieldData that the server's sync events replace; the leach wrote N, P, K and pH
--   into that copy between syncs, so the client drifted from the server. The engine sets
--   g_server on single player, on a listen-server host and on a dedicated server, and
--   leaves it nil on a client.
--   File: tools/test/lua/sf_leach_server_only_test.lua (the mutation script selects it by this path).
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua

local RAIN = SoilConstants.RAIN
PositionalPH = PositionalPH or { OP_DELTA = 1 }   -- the pH call reads its op code (A4 counts the call)

local function mission(opts)
  opts = opts or {}
  local env = { currentDay = 1, currentMonotonicDay = 1,
                weather = { getRainFallScale = function() return opts.rain or 0 end } }
  g_currentMission = { time = 1000, environment = env, missionInfo = { timeScale = 30 } }
  g_currentMission.getEffectiveTimeScale = function() return 30 end
  if opts.moisture then
    g_currentMission.cropStressManager = {
      getMoisture = function() return opts.moisture end,
      getIrrigationRate = function() return 0 end,
    }
  end
  return env
end

local function sys()
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings = { enabled = true, rainEffects = true, weatherSource = 1 }
  s.vmAvailable = function() return false end
  s.activeFieldIds = { [1] = true }
  s.fieldData = { [1] = { nitrogen = 80, potassium = 80, phosphorus = 80, pH = 6.5, organicMatter = 3 } }
  s._rainWasFilled = false
  s.lastUpdateDay = 1
  return s
end

local function snap(s)
  local f = s.fieldData[1]
  return string.format("%.9f/%.9f/%.9f/%.9f", f.nitrogen, f.potassium, f.phosphorus, f.pH)
end
local START = "80.000000000/80.000000000/80.000000000/6.500000000"

local function frames(s, env, n, ms)
  for _ = 1, n do s:onEnvironmentUpdate(env, ms) end
end

-- ── A. a client (g_server nil) ──
g_server = nil
do
  local env = mission({ rain = 0.5 }); local s = sys()
  frames(s, env, 200, 16)
  T.eq("A1 client, rain: N, K, P and pH are unchanged", snap(s), START)
  env = mission({ moisture = 0.95 }); s = sys()
  frames(s, env, 40, 1000)
  T.eq("A2 client, irrigation pass (wet field, no rain, 40 s): unchanged", snap(s), START)
  mission(); s = sys()
  s:applyRainEffects(1e6, 0.5)
  T.eq("A3 client, a direct applyRainEffects call: unchanged", snap(s), START)
  local calls = 0
  env = mission({ rain = 0.5 }); s = sys()
  s._phApplyField = function() calls = calls + 1 end
  frames(s, env, 50, 16)
  T.eq("A4 client: no pH write call", calls, 0)
end

-- ── B. single player, a listen-server host and a dedicated server (g_server set) ──
g_server = {}
do
  local env = mission({ rain = 0.5 }); local s = sys()
  frames(s, env, 200, 16)
  T.ok("B1 server, rain: N falls (not vacuous)", s.fieldData[1].nitrogen < 80)
  T.ok("B2 server, rain: K, P and pH fall", s.fieldData[1].potassium < 80 and s.fieldData[1].phosphorus < 80 and s.fieldData[1].pH < 6.5)
  env = mission({ moisture = 0.95 }); s = sys()
  frames(s, env, 40, 1000)
  T.ok("B3 server, irrigation pass: N falls", s.fieldData[1].nitrogen < 80)
  mission(); s = sys()
  s:applyRainEffects(1e6, 0.5)
  T.near("B4 server, direct call: the amount of the old build",
    80 - s.fieldData[1].nitrogen, 1e6 * RAIN.LEACH_BASE_FACTOR * 0.5 * RAIN.NITROGEN_MULTIPLIER, 1e-9)
end

-- ── C. the client and the server see the same frames: the client stays at the start ──
do
  local env = mission({ rain = 0.5 })
  g_server = nil; local c = sys(); frames(c, env, 100, 16)
  g_server = {};  local h = sys(); frames(h, env, 100, 16)
  T.eq("C1 same frames: the client copy is the start", snap(c), START)
  T.ok("C2 same frames: the server copy lost N, K, P and pH", h.fieldData[1].nitrogen < 80 and h.fieldData[1].potassium < 80 and h.fieldData[1].phosphorus < 80 and h.fieldData[1].pH < 6.5)
end

-- ── D. a value a sync wrote into a client copy is not leached away ──
do
  g_server = nil
  local env = mission({ rain = 0.5 }); local s = sys()
  s.fieldData[1].nitrogen = 55   -- what a sync wrote
  frames(s, env, 100, 16)
  T.eq("D1 client: an N of 55 (as a sync wrote it) stays 55 through rain frames", s.fieldData[1].nitrogen, 55)
end

g_server = nil
g_currentMission = nil
