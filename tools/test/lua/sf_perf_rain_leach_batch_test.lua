-- sf_perf_rain_leach_batch_test.lua - the rain leach runs about once a second, not every frame.
--   While it rained, onEnvironmentUpdate called applyRainEffects (one pass over every owned
--   field, with the SCS reads, the pH writer and the value-map queues) on every frame:
--   0.57 ms and 74 KB of garbage per frame at 109 fields in the perf audit of 2026-12-12.
--   The leach is linear in leach time, so the frames are summed and applied once per
--   RAIN_LEACH_INTERVAL_MS of real time, once per game hour (sleep), and when the rain
--   ends. The rain scale is averaged weighted by leach time, so the TOTAL equals the
--   per-frame result. The tests count the passes (not wall time) and compare the totals
--   with the per-frame calls over a simulated rain minute.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua
--!text: src/ui/SoilSettingsPanel.lua, translations/translation_en.xml, translations/translation_de.xml
g_server = {}

local RAIN = SoilConstants.RAIN
local FIELDS = 109

local rainNow = 0.5
local function mission(ts)
  local env = { currentDay = 1, currentMonotonicDay = 1,
                weather = { getRainFallScale = function() return rainNow end } }
  g_currentMission = { time = 1000, environment = env, missionInfo = { timeScale = ts },
                       getEffectiveTimeScale = function() return ts end }
  return env
end

local function sys(nFields)
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings = { enabled = true, rainEffects = true, weatherSource = 1 }
  s.vmAvailable = function() return false end
  s.activeFieldIds = {}
  s.fieldData = {}
  for i = 1, nFields or 2 do
    s.activeFieldIds[i] = true
    s.fieldData[i] = { nitrogen = 80, potassium = 80, phosphorus = 80, pH = 6.5, organicMatter = 3 }
  end
  s._rainWasFilled = false
  s.lastUpdateDay = 1
  s.passes, s.fieldVisits = 0, 0
  local real = s.applyRainEffects
  s.applyRainEffects = function(self, dt, rs)
    self.passes = self.passes + 1
    self.fieldVisits = self.fieldVisits + (nFields or 2)
    return real(self, dt, rs)
  end
  return s
end

local function state(s)
  local f = s.fieldData[1]
  return { n = f.nitrogen, p = f.phosphorus, k = f.potassium, ph = f.pH }
end

-- ── A. pass count: one rain minute at 1x, 16 ms frames ──
do
  rainNow = 0.5
  local env = mission(1)
  local s = sys(FIELDS)
  local frames = math.floor(60000 / 16 + 0.5)
  for _ = 1, frames do s:onEnvironmentUpdate(env, 16) end
  T.ok("A1 3750 frames of rain run at most 62 passes (was 3750)", s.passes <= 62)
  T.ok("A2 and at least 58 (about one a second; not vacuous)", s.passes >= 58)
  T.ok("A3 at most 62 x 109 field visits (was 408,750)", s.fieldVisits <= 62 * FIELDS)
end

-- ── B. totals: the per-frame result and the batched result agree ──
-- A rain minute with a changing sky: the scale ramps 0.2 -> 1.0, with a short lull below the
-- threshold in the middle (no leach in the lull), at three speeds.
local function sky(frame, frames)
  local t = frame / frames
  if t > 0.45 and t < 0.5 then return 0.05 end
  return 0.2 + 0.8 * t
end
for _, ts in ipairs({ 1, 30, 120, 5000 }) do
  local frames = math.floor(60000 / 16 + 0.5)
  -- the per-frame oracle: the real leach, called every frame as the old code did
  local env = mission(ts)
  local old = sys(2)
  for f = 1, frames do
    rainNow = sky(f, frames)
    if rainNow > RAIN.MIN_RAIN_THRESHOLD then
      local factor = old:_leachTimeFactor()
      old:applyRainEffects(16 * factor, old:getEffectiveRainScale())
    end
  end
  -- the batched path through the real onEnvironmentUpdate, then one dry frame to close
  env = mission(ts)
  local new = sys(2)
  for f = 1, frames do
    rainNow = sky(f, frames)
    new:onEnvironmentUpdate(env, 16)
  end
  rainNow = 0
  new:onEnvironmentUpdate(env, 0)
  local a, b = state(old), state(new)
  T.ok(string.format("B0 %dx: the oracle leached (not vacuous)", ts), a.n < 80)
  T.near(string.format("B1 %dx nitrogen total equals the per-frame total", ts), b.n, a.n, 1e-9)
  T.near(string.format("B2 %dx phosphorus", ts), b.p, a.p, 1e-9)
  T.near(string.format("B3 %dx potassium", ts), b.k, a.k, 1e-9)
  T.near(string.format("B4 %dx pH", ts), b.ph, a.ph, 1e-9)
  T.ok(string.format("B5 %dx fewer passes than frames", ts), new.passes < frames / 10)
end

-- ── C. the window: nothing is applied before the interval, the rain end applies it ──
do
  rainNow = 0.5
  local env = mission(30)
  local s = sys(2)
  for _ = 1, 10 do s:onEnvironmentUpdate(env, 16) end
  T.eq("C1 160 ms of rain: no pass yet", s.passes, 0)
  T.eq("C2 and no nutrient moved yet", s.fieldData[1].nitrogen, 80)
  rainNow = 0
  s:onEnvironmentUpdate(env, 16)
  T.eq("C3 the rain ends: the open window is applied (one pass)", s.passes, 1)
  T.ok("C4 and the nutrient moved", s.fieldData[1].nitrogen < 80)
  s:onEnvironmentUpdate(env, 16)
  T.eq("C5 dry frames after it run no pass", s.passes, 1)
  local n = s.fieldData[1].nitrogen
  s:onEnvironmentUpdate(env, 16)
  T.eq("C6 and move nothing", s.fieldData[1].nitrogen, n)
end

-- ── D. the pass at 1000 ms exactly, and the game-hour pass for sleep ──
do
  rainNow = 0.5
  local env = mission(1)
  local s = sys(2)
  s:onEnvironmentUpdate(env, 999)
  T.eq("D1 999 ms: no pass", s.passes, 0)
  s:onEnvironmentUpdate(env, 1)
  T.eq("D2 1000 ms: one pass", s.passes, 1)
  env = mission(5000)
  s = sys(2)
  for _ = 1, 3 do s:onEnvironmentUpdate(env, 200) end   -- 600 ms real, 3,000,000 game ms
  T.eq("D3 sleep: under an hour of game time, under 1 s: no pass", s.passes, 0)
  s:onEnvironmentUpdate(env, 200)                       -- 4,000,000 game ms: over an hour
  T.eq("D4 sleep: a game hour passed: one pass", s.passes, 1)
end

-- ── E. paused and off ──
do
  rainNow = 0.5
  local env = mission(0)
  local s = sys(2)
  for _ = 1, 200 do s:onEnvironmentUpdate(env, 16) end
  T.eq("E1 time scale 0: nothing leaches", s.fieldData[1].nitrogen, 80)
  T.ok("E2 time scale 0: no pass runs with zero leach time", s.fieldData[1].nitrogen == 80)
  env = mission(30)
  s = sys(2)
  s.settings.rainEffects = false
  for _ = 1, 200 do s:onEnvironmentUpdate(env, 16) end
  T.eq("E3 rainEffects off: no pass", s.passes, 0)
  rainNow = 0.05
  env = mission(30)
  s = sys(2)
  for _ = 1, 200 do s:onEnvironmentUpdate(env, 16) end
  T.eq("E4 rain under the threshold: no pass", s.passes, 0)
end

-- ── F. SCS moisture is read at the pass (irrigation drive inside the window) ──
-- The pass takes the leach time and the mean rain scale as two numbers; with moisture the
-- drive is max(rain scale, irrigation drive), so a mean scaled by the wrong time gives a
-- different total. Checked at a slow, the reference and a fast speed.
for _, ts in ipairs({ 1, 30, 120 }) do
  local function scs() return { getMoisture = function() return 0.95 end, getIrrigationRate = function() return 0 end } end
  rainNow = 0.2
  local env = mission(ts)
  g_currentMission.cropStressManager = scs()
  local s, oldS = sys(2), sys(2)
  local frames = 125
  for _ = 1, frames do s:onEnvironmentUpdate(env, 16) end
  rainNow = 0
  s:onEnvironmentUpdate(env, 0)    -- the rain ends: the open window is applied, moisture still read
  for _ = 1, frames do oldS:applyRainEffects(16 * oldS:_leachTimeFactor(), 0.2) end
  T.ok(string.format("F1 %dx moist field: both paths leached", ts), s.fieldData[1].nitrogen < 80 and oldS.fieldData[1].nitrogen < 80)
  T.near(string.format("F2 %dx constant moisture: batched total equals per-frame total", ts), s.fieldData[1].nitrogen, oldS.fieldData[1].nitrogen, 1e-9)
  g_currentMission.cropStressManager = nil
end

-- ── G. window edges (review findings) ──
-- G1 rainEffects switched off in the middle of a window: the window is dropped, not applied later.
do
  rainNow = 0.5
  local env = mission(30); local s = sys(2)
  for _ = 1, 10 do s:onEnvironmentUpdate(env, 16) end
  s.settings.rainEffects = false
  s:onEnvironmentUpdate(env, 16)
  s.settings.rainEffects = true
  rainNow = 0
  s:onEnvironmentUpdate(env, 16)
  T.eq("G1 switched off mid-window: nothing is applied when it comes back", s.fieldData[1].nitrogen, 80)
end
-- G2 the day rule (real rain / filled) is kept per window.
do
  rainNow = 0.5
  local env = mission(30); local s = sys(2)
  local seen = {}
  local real = s.applyRainEffects
  s.applyRainEffects = function(self, dt, rs) seen[#seen + 1] = { filled = self._rainWasFilled, dt = dt }; return real(self, dt, rs) end
  s.getEffectiveRainScale = function(self) return rainNow end   -- the test sets the flag itself
  s._rainWasFilled = false
  for _ = 1, 10 do s:onEnvironmentUpdate(env, 16) end
  s._rainWasFilled = true
  for _ = 1, 10 do s:onEnvironmentUpdate(env, 16) end
  rainNow = 0
  s:onEnvironmentUpdate(env, 16)
  T.eq("G2 a rule change closes the window: two passes", #seen, 2)
  T.eq("G3 the first window is applied under the real-rain rule", seen[1] and seen[1].filled, false)
  T.eq("G4 the second window under the filled rule", seen[2] and seen[2].filled, true)
  T.eq("G5 the flag is back to what the system had", s._rainWasFilled, true)
end
-- G6 a day change applies the open window before the daily pass.
do
  rainNow = 0.5
  local env = mission(30); local s = sys(2)
  s.updateDailySoil = function(self) self.sawN = self.fieldData[1].nitrogen end
  s._currentMonotonicDay = function() return 2 end
  s.lastUpdateMonotonicDay = 1
  for _ = 1, 10 do s:onEnvironmentUpdate(env, 16) end
  env.currentDay = 2
  s:onEnvironmentUpdate(env, 16)
  T.ok("G6 the window was applied before the daily pass of the new day", s.sawN ~= nil and s.sawN < 80)
end
