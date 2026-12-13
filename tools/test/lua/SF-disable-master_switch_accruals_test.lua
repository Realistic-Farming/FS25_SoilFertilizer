-- SF-disable-master_switch_accruals_test.lua: SoilDisable (settings.enabled = false)
-- must stop the Time Guard day passes this mod registered, and the compost clock.
--
-- THE BUG. SoilDisable / the Enable Mod setting only flips settings.enabled. The per-frame
-- update, the environment day hook, the harvest and tillage hooks all test it, but every
-- Time Guard accrual the mod registered at load (establishment kill, viability pass,
-- growth credit, material age and maintenance, material condition, hay, yard ladder,
-- scouting age) and the compost day tick call their body without reading it. With Time
-- Guard installed, a mod switched off mid-session therefore kept settling its day passes
-- (the establishment pass kills crops).
--
-- Each row registers the real accrual against a fake Time Guard, takes the onSettle the
-- mod handed it, switches the mod off, fires it, and asks whether the body ran.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/EstablishmentFailure.lua, src/ViabilityMask.lua, src/GrowthCredit.lua, src/CompostManager.lua, src/integrations/SoilMaterialDownBridge.lua, src/integrations/SoilScoutingBridge.lua, src/DogEarlyWarning.lua

local saved = { g_server = g_server, g_currentMission = g_currentMission, g_timeGuard = g_timeGuard,
                g_SoilFertilityManager = g_SoilFertilityManager }

g_server = {}
local captured = {}
local tg = { registerAccrual = function(_, id, spec) captured[id] = spec; return true end }
g_currentMission = { timeGuard = tg, getIsServer = function() return true end }
g_timeGuard = tg
local function setEnabled(v) g_SoilFertilityManager = { settings = { enabled = v } } end

local function fire(id, ctx)
  local spec = captured[id]
  if spec == nil then return false end
  spec.onSettle(ctx or { boundariesCrossed = 1, monotonicDay = 5, daysPerPeriod = 1 })
  return true
end

-- Each case: how to register, the accrual id, and a counter the body bumps.
local runs = {}
local function counter(name) return function() runs[name] = (runs[name] or 0) + 1; return 0 end end

local cases = {}
cases[#cases + 1] = { "establishment", EstablishmentFailure.DAILY_ACCURAL_ID, function()
  local o = EstablishmentFailure.new({}); o.dailyKillCheck = counter("establishment"); o:registerDailyAccrual() end }
cases[#cases + 1] = { "viability", ViabilityMask.DAILY_ACCURAL_ID, function()
  local o = ViabilityMask.new({}); o.startPass = counter("viability"); o:registerDailyAccrual() end }
cases[#cases + 1] = { "growthCredit", GrowthCredit.DAILY_ACCURAL_ID, function()
  local o = GrowthCredit.new({}); o.runDailyPass = counter("growthCredit"); o:registerDailyAccrual() end }
cases[#cases + 1] = { "materialAge", SoilMaterialDownBridge.ACCRUAL_AGE, function()
  SoilMaterialDownBridge.registerAccruals({ onAgeTick = counter("materialAge"), onMaintenanceTick = counter("materialMaint") }) end }
cases[#cases + 1] = { "materialMaint", SoilMaterialDownBridge.ACCRUAL_MAINTENANCE, false, "materialMaint" }
cases[#cases + 1] = { "materialCondition", SoilMaterialDownBridge.ACCRUAL_CONDITION, function()
  SoilMaterialDownBridge.registerConditionAccrual({ onConditionAccrual = counter("materialCondition") }) end }
cases[#cases + 1] = { "hay", SoilMaterialDownBridge.ACCRUAL_HAY_MEMBER, function()
  SoilMaterialDownBridge.registerHayMember({ isArmed = function() return true end, onSettle = counter("hay") }) end }
cases[#cases + 1] = { "yardLadder", SoilMaterialDownBridge.ACCRUAL_LADDER, function()
  SoilMaterialDownBridge.registerLadderPass({ isArmed = function() return true end, onLadderPass = counter("yardLadder") }) end }
cases[#cases + 1] = { "scoutingAge", SoilScoutingBridge.ACCRUAL_AGE, function()
  SoilScoutingBridge.registerAccruals({ age = counter("scoutingAge") }) end }
cases[#cases + 1] = { "compost", CompostManager.ACCURAL_ID, function()
  local o = CompostManager.new(); o.tickDay = counter("compost"); o:_ensureAccrual() end }

for _, c in ipairs(cases) do
  local name, id, register, runKey = c[1], c[2], c[3], c[4] or c[1]
  if register then register() end
  T.ok(name .. " registered with Time Guard", captured[id] ~= nil)

  setEnabled(true); runs[runKey] = 0
  fire(id)
  T.eq(name .. ": enabled runs its day pass", runs[runKey], 1)

  setEnabled(false); runs[runKey] = 0
  fire(id)
  T.eq(name .. ": SoilDisable (enabled = false) stops its day pass", runs[runKey], 0)

  setEnabled(true); runs[runKey] = 0
  fire(id)
  T.eq(name .. ": SoilEnable resumes it", runs[runKey], 1)

  g_SoilFertilityManager = nil; runs[runKey] = 0
  fire(id)
  T.eq(name .. ": no manager (bench, load order) is not a disable", runs[runKey], 1)

  g_SoilFertilityManager = { settings = {} }; runs[runKey] = 0
  fire(id)
  T.eq(name .. ": settings with no enabled value yet (load order) is not a disable", runs[runKey], 1)
end

-- The compost clock also has the Time Guard free fallback.
do
  local o = CompostManager.new(); o._tgAccrualRegistered = false
  local n = 0; o.tickDay = function() n = n + 1 end
  g_currentMission.environment = { currentMonotonicDay = 10 }
  setEnabled(false); o:updateDayFallback()
  T.eq("compost fallback: disabled, no tick", n, 0)
  setEnabled(true); o.lastProcessedDay = nil; o:updateDayFallback()
  T.eq("compost fallback: enabled ticks", n, 1)
  -- disabled for 30 days, then enabled: today's one day, never the 30 replayed at once
  local ticked
  o.tickDay = function(_, days) ticked = days end
  g_currentMission.environment = { currentMonotonicDay = 11 }; setEnabled(true); o:updateDayFallback()
  setEnabled(false)
  for d = 12, 40 do g_currentMission.environment = { currentMonotonicDay = d }; o:updateDayFallback() end
  ticked = nil
  setEnabled(true)
  g_currentMission.environment = { currentMonotonicDay = 41 }; o:updateDayFallback()
  T.eq("compost fallback: SoilEnable after 29 disabled days ticks one day, not a replay", ticked, 1)
end

-- The dog early warning scan (HUD warnings) is pumped from the mission update, not Time Guard.
do
  local dog = DogEarlyWarning.new({})
  local scans = 0
  dog.scan = function() scans = scans + 1 end
  dog._refreshContext = function() end
  g_currentMission.environment = nil
  local savedFm = g_farmManager
  g_farmManager = { getFarms = function() return { { farmId = 1 } } end }
  local function pump() dog.lastScan = DogEarlyWarning.CADENCE_MS; dog:update(16) end
  setEnabled(true); scans = 0; pump()
  T.eq("dog warning: enabled scans", scans, 1)
  setEnabled(false); scans = 0; pump()
  T.eq("dog warning: SoilDisable stops the scan (no HUD warnings)", scans, 0)
  g_SoilFertilityManager = { settings = {} }; scans = 0; pump()
  T.eq("dog warning: settings with no enabled value yet is not a disable", scans, 1)
  g_farmManager = savedFm
end

g_server, g_currentMission, g_timeGuard, g_SoilFertilityManager = saved.g_server, saved.g_currentMission, saved.g_timeGuard, saved.g_SoilFertilityManager
