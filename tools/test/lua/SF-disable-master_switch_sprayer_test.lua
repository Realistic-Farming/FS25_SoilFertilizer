-- SF-disable-master_switch_sprayer_test.lua: SoilDisable (settings.enabled = false) must
-- stop the sprayer start hooks.
--
-- THE BUG. The rate-multiplier hook, the section sensor (field boundary and smart sensor),
-- See & Spray, the variable-rate hook and overlap prevention each looked only at their own
-- feature switch (fieldBoundaryControl, smartSensorEnabled, variableRateEnabled,
-- overlapPrevention) or at nothing. A mod switched off mid-session therefore kept scaling a
-- sprayer's usage by the per-vehicle rate set earlier and kept switching boom sections.
--
-- Each row installs the REAL hook on a stand-in Sprayer and fires onStartWorkAreaProcessing
-- with the mod on and off. The rate row reads the dose. The others read whether the hook got
-- past its master gate: each one's first step after the gate is the Target Application
-- check (hm:getTargetApplication), or for overlap prevention the overlapPrevention
-- switch, so a hook that was stopped never reaches it.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua

local saved = { Utils = Utils, Sprayer = Sprayer, g_server = g_server, g_SoilFertilityManager = g_SoilFertilityManager,
                g_fillTypeManager = g_fillTypeManager }

Utils = {
  prependedFunction = function(orig, new) return function(...) new(...) if orig then return orig(...) end end end,
  appendedFunction  = function(orig, new) return function(...) local r = orig and { orig(...) } or {} new(...) return unpack(r) end end,
}
g_server = true
g_fillTypeManager = g_fillTypeManager or { getFillTypeByName = function() return nil end, getFillTypeByIndex = function() return nil end }

local function newSprayer()
  return { id = 7, isServer = true,
           spec_sprayer = { workAreaParameters = { sprayFillType = 3, usage = 0.5, usagePerMin = 30 } },
           spec_workArea = { workAreas = {} } }
end

-- A manager whose settings table counts reads of `watch`.
local function setManager(enabled, reads, mult)
  local settings = { enabled = enabled, overlapPrevention = true }
  local proxy = setmetatable({}, {
    __index = function(_, k) reads[k] = (reads[k] or 0) + 1; return settings[k] end })
  g_SoilFertilityManager = {
    settings = proxy,
    soilSystem = {}, sensorManager = setmetatable({}, { __index = function() return function() return false end end }),
    sprayerRateManager = { getMultiplier = function() return mult or 1.0 end },
  }
end

local function newHm(counts)
  return setmetatable({ hooks = {}, register = function() end, registerCleanup = function() end,
                        getTargetApplication = function() counts.ta = (counts.ta or 0) + 1; return nil end },
                      { __index = HookManager })
end

local function installed(installer, counts)
  Sprayer = { onStartWorkAreaProcessing = function() end }
  local hm = newHm(counts)
  installer(hm)
  return Sprayer.onStartWorkAreaProcessing
end

-- ── rate multiplier: the dose ──
do
  local counts, reads = {}, {}
  local start = installed(HookManager.installSprayerStartHook, counts)
  setManager(true, reads, 2.0)
  local sp = newSprayer(); pcall(start, sp, 16)
  T.near("rate multiplier: enabled scales usage by the per-vehicle rate", sp.spec_sprayer.workAreaParameters.usage, 1.0, 1e-9)
  setManager(false, reads, 2.0)
  sp = newSprayer(); pcall(start, sp, 16)
  T.near("rate multiplier: SoilDisable leaves the native usage alone", sp.spec_sprayer.workAreaParameters.usage, 0.5, 1e-9)
  T.near("rate multiplier: SoilDisable leaves usagePerMin alone", sp.spec_sprayer.workAreaParameters.usagePerMin, 30, 1e-9)
  T.eq("rate multiplier: SoilDisable records a 1.0 multiplier for the litre estimate", sp.spec_sprayer.workAreaParameters.sfRateMult, 1.0)
end

-- ── hooks that reach the Target Application check right after their gate ──
for _, h in ipairs({
  { "section sensor (field boundary, smart sensor)", HookManager.installSectionControlHook },
  { "See & Spray", HookManager.installSeeAndSprayHook },
  { "variable rate", HookManager.installVariableRateHook },
}) do
  local name, installer = h[1], h[2]
  local counts, reads = {}, {}
  local start = installed(installer, counts)
  setManager(true, reads)
  pcall(start, newSprayer(), 16)
  T.ok(name .. ": enabled gets past its master gate (harness reaches the hook body)", (counts.ta or 0) >= 1)
  counts.ta = 0
  setManager(false, reads)
  pcall(start, newSprayer(), 16)
  T.eq(name .. ": SoilDisable stops the hook at its master gate", counts.ta, 0)
  setManager(true, reads)
  pcall(start, newSprayer(), 16)
  T.ok(name .. ": SoilEnable resumes it", (counts.ta or 0) >= 1)
end

-- ── overlap prevention: its own switch is read only past the gate; the blocked flag still clears ──
do
  local counts, reads = {}, {}
  local start = installed(HookManager.installOverlapPreventionHook, counts)
  setManager(true, reads)
  pcall(start, newSprayer(), 16)
  T.ok("overlap prevention: enabled reads its own switch (harness reaches the hook body)", (reads.overlapPrevention or 0) >= 1)
  reads.overlapPrevention = 0
  setManager(false, reads)
  local sp = newSprayer(); sp._sfOverlapBlockedPass = true
  pcall(start, sp, 16)
  T.eq("overlap prevention: SoilDisable stops the hook before its own switch", reads.overlapPrevention, 0)
  T.eq("overlap prevention: SoilDisable still clears a block left by the previous pass", sp._sfOverlapBlockedPass, nil)
end

Utils, Sprayer, g_server, g_SoilFertilityManager, g_fillTypeManager = saved.Utils, saved.Sprayer, saved.g_server, saved.g_SoilFertilityManager, saved.g_fillTypeManager
