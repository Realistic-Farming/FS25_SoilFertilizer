-- SF-sprayer_remap_restore_test.lua: the sprayer end-of-work remap must put the
-- FillType and SprayType globals back, also when the wrapped call raises an error.
--
-- THE BUG. HookManager:installEffectTypeHook wraps Sprayer.onEndWorkAreaProcessing.
-- For a custom product it puts copies of FillType and SprayType into the globals, so
-- that FillType.LIQUIDFERTILIZER is the custom index during the call. Then it calls
-- the original and restores the globals. The original was called directly: an error
-- inside it skipped the restore, and the swapped tables stayed for the session.
-- Also, FillType was swapped BEFORE the spray-type lookup and the SprayType copy, so
-- an error there left FillType swapped too.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/hooks/HookManager.lua

local saved = {
  g_fillTypeManager = g_fillTypeManager, g_sprayTypeManager = g_sprayTypeManager,
  g_effectManager = g_effectManager, g_motionPathEffectManager = g_motionPathEffectManager,
  Sprayer = Sprayer, FillType = FillType, SprayType = SprayType,
}

local IDX = { FERTILIZER = 1, LIQUIDFERTILIZER = 2, UAN32 = 50, UREA = 51 }
local NAME = {}
for n, i in pairs(IDX) do NAME[i] = n end

g_fillTypeManager = {
  getFillTypeIndexByName = function(_self, name) return IDX[name] end,
  getFillTypeByIndex = function(_self, idx) if NAME[idx] then return { name = NAME[idx] } end end,
}
local sprayTypeLookupFails = false
g_sprayTypeManager = {
  getSprayTypeByFillTypeIndex = function(_self, idx)
    if sprayTypeLookupFails then error("spray type lookup failed", 0) end
    if idx == IDX.UAN32 then return { index = 60 } end
    return nil
  end,
}
g_effectManager = nil
g_motionPathEffectManager = nil

local ORIG_FT = { FERTILIZER = 1, LIQUIDFERTILIZER = 2, UAN32 = 50, UREA = 51 }
local ORIG_ST = { FERTILIZER = 10, LIQUIDFERTILIZER = 11 }
FillType = ORIG_FT
SprayType = ORIG_ST

-- The vanilla function: records what it sees, and raises when the vehicle asks it to.
-- vehicle.raise = true raises the string "sprayer boom"; a table raises that table.
-- vehicle.inner calls the (wrapped) function again from inside the original.
local seen
local wrapped
Sprayer = {
  onEndWorkAreaProcessing = function(vehicle, dt, hasProcessed)
    seen = { ft = FillType.LIQUIDFERTILIZER, ftFert = FillType.FERTILIZER, st = SprayType.LIQUIDFERTILIZER,
             dt = dt, hasProcessed = hasProcessed, vehicle = vehicle }
    if vehicle.inner then wrapped(vehicle.inner, dt, hasProcessed) end
    if type(vehicle.raise) == "table" then error(vehicle.raise) end
    if vehicle.raise then error("sprayer boom", 0) end
  end,
}

local function vehicleWith(fillType, raise)
  return { raise = raise, spec_sprayer = { workAreaParameters = { sprayFillType = fillType } } }
end

local vanillaOnEnd = Sprayer.onEndWorkAreaProcessing
local hm = setmetatable({ hooks = {} }, { __index = HookManager })
T.eq("SR E0: the effect type hook installs", hm:installEffectTypeHook(), true)
wrapped = Sprayer.onEndWorkAreaProcessing

-- Control: a custom liquid product sees the remap, and the globals come back.
do
  seen = nil
  local v = vehicleWith(IDX.UAN32, false)
  local ok, err = pcall(wrapped, v, 16, true)
  T.ok("SR E1: a normal call runs (" .. tostring(err) .. ")", ok)
  T.eq("SR E2: during the call FillType.LIQUIDFERTILIZER is the custom index", seen and seen.ft, IDX.UAN32)
  T.eq("SR E3: during the call SprayType.LIQUIDFERTILIZER is the custom spray type", seen and seen.st, 60)
  T.eq("SR E4: the arguments reach the original", seen and seen.dt, 16)
  T.eq("SR E5: all of the arguments reach the original", seen and seen.hasProcessed, true)
  T.ok("SR E6: after a normal call FillType is the original table", rawequal(FillType, ORIG_FT))
  T.ok("SR E7: after a normal call SprayType is the original table", rawequal(SprayType, ORIG_ST))
end

-- THE BUG: the original raises an error.
do
  seen = nil
  local v = vehicleWith(IDX.UAN32, true)
  local ok, err = pcall(wrapped, v, 16, true)
  T.eq("SR E8: the error still reaches the caller", ok, false)
  T.eq("SR E9: the caller gets the same error message, with no new position prefix", err, "sprayer boom")
  T.ok("SR E10: after an error FillType is the original table", rawequal(FillType, ORIG_FT))
  T.ok("SR E11: after an error SprayType is the original table", rawequal(SprayType, ORIG_ST))
  T.eq("SR E12: after an error FillType.LIQUIDFERTILIZER is vanilla again", FillType.LIQUIDFERTILIZER, IDX.LIQUIDFERTILIZER)
  T.eq("SR E13: after an error SprayType.LIQUIDFERTILIZER is vanilla again", SprayType.LIQUIDFERTILIZER, 11)
  FillType, SprayType = ORIG_FT, ORIG_ST
end

-- An error in the spray-type lookup must not leave FillType swapped either.
do
  sprayTypeLookupFails = true
  local ok = pcall(wrapped, vehicleWith(IDX.UAN32, false), 16, true)
  sprayTypeLookupFails = false
  T.eq("SR E14: a failed spray-type lookup still reaches the caller", ok, false)
  T.ok("SR E15: after a failed spray-type lookup FillType is the original table", rawequal(FillType, ORIG_FT))
  T.ok("SR E16: after a failed spray-type lookup SprayType is the original table", rawequal(SprayType, ORIG_ST))
  FillType, SprayType = ORIG_FT, ORIG_ST
end

-- A custom product with no custom spray type: FillType swaps, SprayType is not touched.
do
  seen = nil
  local ok = pcall(wrapped, vehicleWith(IDX.UREA, true), 16, true)
  T.eq("SR E17: a product with no spray type still raises its error", ok, false)
  T.eq("SR E18: during that call FillType.FERTILIZER was the custom index", seen and seen.ftFert, IDX.UREA)
  T.ok("SR E19: after that error FillType is the original table", rawequal(FillType, ORIG_FT))
  T.ok("SR E20: SprayType is not touched for a product with no spray type", rawequal(SprayType, ORIG_ST))
  FillType, SprayType = ORIG_FT, ORIG_ST
end

-- A vanilla product goes straight through, with no swap, and its error too.
do
  seen = nil
  local ok, err = pcall(wrapped, vehicleWith(IDX.LIQUIDFERTILIZER, true), 16, true)
  T.eq("SR E21: a vanilla product raises its own error", err, "sprayer boom")
  T.eq("SR E22: a vanilla product sees the vanilla index", seen and seen.ft, IDX.LIQUIDFERTILIZER)
  T.ok("SR E23: a vanilla product leaves FillType alone", rawequal(FillType, ORIG_FT))
  T.eq("SR E24: and the error is not hidden", ok, false)
end

-- A vehicle with no sprayer spec goes straight through.
do
  local ok, err = pcall(wrapped, { raise = false }, 16, true)
  T.ok("SR E25: a vehicle with no sprayer spec runs (" .. tostring(err) .. ")", ok)
  T.ok("SR E26: and leaves FillType alone", rawequal(FillType, ORIG_FT))
end

-- A table error object reaches the caller as the same object, not as a string.
do
  local BOOM = { code = 7 }
  local ok, err = pcall(wrapped, vehicleWith(IDX.UAN32, BOOM), 16, true)
  T.eq("SR E28: a table error still reaches the caller", ok, false)
  T.ok("SR E29: the caller gets the same table error object", rawequal(err, BOOM))
  T.ok("SR E30: after a table error FillType is the original table", rawequal(FillType, ORIG_FT))
  FillType, SprayType = ORIG_FT, ORIG_ST
end

-- Called from a Lua function (not straight from pcall), the message gets no position
-- prefix. error(err, 2) would add the position of that Lua caller here.
do
  local function caller(v, dt, hp)
    local r = wrapped(v, dt, hp)
    return r
  end
  local ok, err = pcall(caller, vehicleWith(IDX.UAN32, true), 16, true)
  T.eq("SR E31: through a Lua caller the error still reaches the caller", ok, false)
  T.eq("SR E32: through a Lua caller the message has no added position prefix", err, "sprayer boom")
  FillType, SprayType = ORIG_FT, ORIG_ST
end

-- The SprayType copy fails (no SprayType table, for a product that has a spray type).
-- Intended: the error reaches the caller, and no global changes, because both copies
-- are built before either global is set.
do
  SprayType = nil
  local ok = pcall(wrapped, vehicleWith(IDX.UAN32, false), 16, true)
  local ft, st = FillType, SprayType
  FillType, SprayType = ORIG_FT, ORIG_ST
  T.eq("SR E33: a failed SprayType copy reaches the caller", ok, false)
  T.ok("SR E34: after a failed SprayType copy FillType is the original table", rawequal(ft, ORIG_FT))
  T.eq("SR E35: and SprayType is still absent", st, nil)
end

-- Re-entry: the original calls the wrapper again, and the inner call raises.
do
  local outer = vehicleWith(IDX.UAN32, false)
  outer.inner = vehicleWith(IDX.UREA, true)
  local ok, err = pcall(wrapped, outer, 16, true)
  T.eq("SR E36: an error in a nested call reaches the caller", ok, false)
  T.eq("SR E37: with the same message", err, "sprayer boom")
  T.ok("SR E38: after a nested error FillType is the original table", rawequal(FillType, ORIG_FT))
  T.ok("SR E39: after a nested error SprayType is the original table", rawequal(SprayType, ORIG_ST))
  FillType, SprayType = ORIG_FT, ORIG_ST
end

-- The original comes back on cleanup.
do
  for _, h in ipairs(hm.hooks) do
    if h.name == "Sprayer.onEndWorkAreaProcessing (constant remap)" then h.cleanup() end
  end
  T.ok("SR E27: cleanup puts the original function back", rawequal(Sprayer.onEndWorkAreaProcessing, vanillaOnEnd))
end

g_fillTypeManager, g_sprayTypeManager = saved.g_fillTypeManager, saved.g_sprayTypeManager
g_effectManager, g_motionPathEffectManager = saved.g_effectManager, saved.g_motionPathEffectManager
Sprayer, FillType, SprayType = saved.Sprayer, saved.FillType, saved.SprayType
