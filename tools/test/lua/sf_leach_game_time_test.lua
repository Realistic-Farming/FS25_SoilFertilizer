-- sf_leach_game_time_test.lua - rain and irrigation leaching follow GAME time.
--   The engine hands environment.update REAL milliseconds, and moves the game clock by
--   dt * getEffectiveTimeScale() (in-game probe, 1x / 5x / 120x / sleep). The leach
--   multiplied its rate by the raw dt, so one game hour of rain at 1x (3,600,000 real
--   ms) leached 120 times more than the same game hour at 120x (30,000 real ms).
--   onEnvironmentUpdate now turns the frame into "leach time": dt * timeScale / 30.
--   There is no setting.
--   Both callers (rain, and the SeasonalCropStress irrigation pass) are driven here
--   through the real onEnvironmentUpdate.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua
--!text: src/ui/SoilSettingsPanel.lua, translations/translation_en.xml, translations/translation_de.xml
g_server = {}   -- the leach runs on the server only (single player, host, dedicated); a client has g_server nil

local RAIN = SoilConstants.RAIN
local HOUR = 3600000

-- A mission whose time scale the test controls. ts == nil leaves the method off.
local function mission(ts, opts)
  opts = opts or {}
  local env = { currentDay = 1, currentMonotonicDay = 1, daysPerPeriod = opts.dpp,
                weather = { getRainFallScale = function() return opts.rain or 0 end } }
  g_currentMission = { time = 1000, environment = env, missionInfo = { timeScale = opts.infoTs } }
  if ts ~= nil then
    g_currentMission.getEffectiveTimeScale = function(_self)
      if opts.throws then error("boom") end
      return ts
    end
  end
  if opts.moisture then
    g_currentMission.cropStressManager = {
      getMoisture = function(_self, _fid) return opts.moisture end,
      getIrrigationRate = function(_self, _fid) return 0 end,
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
  s.lastUpdateDay = 1       -- same day: no daily pass
  return s
end

-- The per-call N amount for `ms` of leach time at rain scale `rs` (no SCS, tuning 1.0).
local function oldN(ms, rs)
  return ms * RAIN.LEACH_BASE_FACTOR * rs * RAIN.NITROGEN_MULTIPLIER
end

-- N lost when `realMs` real ms of frames of `frameMs` run through onEnvironmentUpdate.
local function runFrames(s, env, realMs, frameMs)
  local n = math.floor(realMs / frameMs + 0.5)
  for _ = 1, n do s:onEnvironmentUpdate(env, frameMs) end
  if s._flushRainLeach then s:_flushRainLeach() end   -- the rain pass runs about once a second: close the open window
  return 80 - s.fieldData[1].nitrogen
end

local function factor(ts, opts) mission(ts, opts); return (sys():_leachTimeFactor()) end

-- ── A. the constants, and no setting ──
T.eq("A1 the reference speed is 30x", RAIN.LEACH_REFERENCE_SPEED, 30)
T.eq("A2 no leach setting in the schema", SettingsSchema.byId.leachReferenceSpeed, nil)

-- ── B. the factor ──
T.near("B1 120x gives 120 / 30 = 4", factor(120), 4, 1e-12)
T.near("B2 1x gives 1/30", factor(1), 1 / 30, 1e-12)
T.near("B3 sleep (5000x) gives 5000/30", factor(5000), 5000 / 30, 1e-9)
T.eq("B4 time scale 0 gives 0 (no game time passes)", factor(0), 0)
T.near("B5 no getEffectiveTimeScale: missionInfo.timeScale (60) / 30 = 2", factor(nil, { infoTs = 60 }), 2, 1e-12)
T.near("B6 a throwing getEffectiveTimeScale falls back to missionInfo (15)", factor(120, { throws = true, infoTs = 15 }), 0.5, 1e-12)
T.eq("B7 no scale known at all: 1 (the 30x amount)", factor(nil), 1)
g_currentMission = nil; T.eq("B8 no mission: 1", (sys():_leachTimeFactor()), 1)
T.eq("B9 NaN scale: 1", factor(0 / 0), 1)
T.eq("B10 infinite scale: 1", factor(math.huge), 1)
T.eq("B11 negative scale: 1", factor(-5), 1)
T.near("B12 both known: getEffectiveTimeScale (120) wins over missionInfo (1)", factor(120, { infoTs = 1 }), 4, 1e-12)
T.eq("B13 no effective scale, missionInfo NaN: 1", factor(nil, { infoTs = 0 / 0 }), 1)
T.eq("B14 no effective scale, missionInfo infinite: 1", factor(nil, { infoTs = math.huge }), 1)
T.eq("B15 no effective scale, missionInfo negative: 1", factor(nil, { infoTs = -1 }), 1)
-- ── C. rain through onEnvironmentUpdate: one game hour, any speed, same N ──
local function hourAt(ts)
  local env = mission(ts, { rain = 0.5 })
  return runFrames(sys(), env, HOUR / ts, 16)
end
do
  local at30 = hourAt(30)
  T.ok("C0 one game hour of rain leaches some N (not vacuous)", at30 > 0.01)
  T.near("C1 one game hour of rain at 0.5 = 1.44 x 0.5 / 30 = 0.024 N points", at30, 0.024, 1e-6)
  for _, ts in ipairs({ 1, 5, 120 }) do
    T.near(string.format("C2 one game hour of rain at %dx leaches the same N as at 30x", ts), hourAt(ts), at30, at30 * 1e-6)
  end
  local env = mission(30, { rain = 0.5 }); local s = sys()
  s:onEnvironmentUpdate(env, 16); if s._flushRainLeach then s:_flushRainLeach() end
  T.near("C3 at 30x one frame leaches the amount of its raw dt", 80 - s.fieldData[1].nitrogen, oldN(16, 0.5), 1e-12)
  env = mission(0, { rain = 0.5 }); s = sys()
  s:onEnvironmentUpdate(env, 16)
  T.eq("C4 time scale 0: no N lost", s.fieldData[1].nitrogen, 80)
  -- Paused: the engine's effective scale stays at the set speed (in-game probe), the clock stands.
  env = mission(5, { rain = 0.5 }); g_currentMission.paused = true; s = sys()
  s:onEnvironmentUpdate(env, 16)
  T.eq("C5 paused (getEffectiveTimeScale still 5): no N lost", s.fieldData[1].nitrogen, 80)
  T.eq("C6 paused: the factor is 0", (s:_leachTimeFactor()), 0)
  local sleepN = hourAt(5000) * 19
  T.near("C7 sleep (5000x): 19 game hours of rain leach 19x one game hour at 30x", sleepN, at30 * 19, at30 * 19 * 1e-6)
end

-- ── D. P, K and pH take the same factor as N ──
do
  local function run(ts)
    local env = mission(ts, { rain = 0.5 }); local a = sys(); runFrames(a, env, HOUR / ts, 1000 / ts); return a.fieldData[1]
  end
  local a, b = run(1), run(120)
  T.near("D1 potassium: one game hour at 1x = at 120x", a.potassium, b.potassium, 1e-9)
  T.near("D2 phosphorus: one game hour at 1x = at 120x", a.phosphorus, b.phosphorus, 1e-9)
  T.near("D3 pH: one game hour at 1x = at 120x", a.pH, b.pH, 1e-9)
  T.ok("D4 pH did go down (not vacuous)", a.pH < 6.5)
end

-- ── E. the SeasonalCropStress irrigation pass (no rain, wet field) ──
local function counted(s)
  local c = { n = 0 }
  local orig = s.applyRainEffects
  s.applyRainEffects = function(self, ...) c.n = c.n + 1; return orig(self, ...) end
  return c
end
do
  local function irrigHour(ts, frameMs)
    local env = mission(ts, { moisture = 0.95 })
    local s = sys()
    local c = counted(s)
    for _ = 1, math.floor(HOUR / ts / frameMs + 0.5) do s:onEnvironmentUpdate(env, frameMs) end
    return 80 - s.fieldData[1].nitrogen, c.n
  end
  local slow, c1 = irrigHour(1, 1000)
  local fast, c120 = irrigHour(120, 1000)
  T.eq("E0 the pass fired 120 times at 1x and once at 120x", c1 .. "/" .. c120, "120/1")
  T.ok("E1 irrigation leached N in one game hour (not vacuous)", fast > 0.0001)
  T.near("E2 irrigation: one game hour at 1x = at 120x", slow, fast, fast * 1e-9)
  local sl, cs = irrigHour(5000, 16)
  T.ok("E3 sleep (5000x): the pass fires once per game hour, not once per 30 real s", cs >= 1)
  T.near("E4 sleep (5000x): one game hour leaches the same N as at 120x", sl, fast, fast * 1e-3)
  local env = mission(5000, { moisture = 0.95 }); local s = sys(); local c = counted(s)
  local frames = math.floor(19 * HOUR / 5000 / 16 + 0.5)
  for _ = 1, frames do s:onEnvironmentUpdate(env, 16) end
  T.ok("E5 sleep over 19 game hours: 18 to 19 passes", c.n >= 18 and c.n <= 19, "calls=" .. c.n)
  -- At 30x one game hour is 120 real s: the 30-real-second limit fires first, 4 passes.
  local _, c30 = irrigHour(30, 1000)
  T.eq("E6 at 30x the 30-real-second limit still applies: 4 passes in a game hour", c30, 4)
  env = mission(120, { moisture = 0.95 }); s = sys()
  s:onEnvironmentUpdate(env, 1000)
  T.ok("E7 the window holds leach time while it is open", (s._irrigLeachAccumLeachMs or 0) > 0)
  env.weather.getRainFallScale = function() return 0.5 end
  s:onEnvironmentUpdate(env, 16)
  T.eq("E8 rain resets the irrigation window", (s._irrigLeachAccumLeachMs or 0) + (s._irrigLeachAccumGameMs or 0) + (s._irrigLeachAccumMs or 0), 0)
  env = mission(nil, { moisture = 0.95 }); s = sys()
  local okNil, errNil = pcall(function() for _ = 1, 31 do s:onEnvironmentUpdate(env, 1000) end end)
  T.ok("E9 no time scale known: the irrigation pass raises no error", okNil, tostring(errNil))
  T.ok("E10 no time scale known: the pass still runs on the 30 s limit", 80 - s.fieldData[1].nitrogen > 0)
end

-- ── F. direct callers: applyRainEffects takes leach time, as before ──
do
  mission(120)
  local s = sys()
  s:applyRainEffects(1e6, 0.5)
  T.near("F1 a direct applyRainEffects(1e6, 0.5) leaches the old amount (no second factor)", 80 - s.fieldData[1].nitrogen, oldN(1e6, 0.5), 1e-9)
end

-- ── G. no player-facing leftover of a setting ──
do
  for _, path in ipairs({ "src/ui/SoilSettingsPanel.lua", "translations/translation_en.xml", "translations/translation_de.xml" }) do
    local txt = SOURCE_TEXT[path] or ""
    T.ok("G1 " .. path .. " is loaded", #txt > 100)
    T.ok("G2 " .. path .. " has no leach setting", not txt:find("leachReferenceSpeed", 1, true) and not txt:find("sf_lrs", 1, true))
  end
end

g_currentMission = nil
