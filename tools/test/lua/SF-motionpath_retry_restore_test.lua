-- SF-motionpath_retry_restore_test.lua: the shared-motion-path backup lookup must put the
-- effect object's fill type field back when the retry raises an error.
--
-- THE BUG. HookManager:installEffectTypeHook wraps g_motionPathEffectManager:
-- getSharedMotionPathEffect. When the vanilla lookup finds nothing for a custom fill type,
-- the wrapper writes the vanilla index into the effect object (fillTypeIndex, fillType,
-- sprayTypeIndex or currentFillType), calls the vanilla lookup again, and writes the custom
-- index back. The retry was called directly: an error inside it skipped the write-back, and
-- the effect object kept the vanilla index for the rest of the session.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/hooks/HookManager.lua

local saved = {
  g_fillTypeManager = g_fillTypeManager, g_sprayTypeManager = g_sprayTypeManager,
  g_effectManager = g_effectManager, g_motionPathEffectManager = g_motionPathEffectManager,
  Sprayer = Sprayer,
}

local IDX = { FERTILIZER = 1, LIQUIDFERTILIZER = 2, UAN32 = 50, UREA = 51 }
local NAME = {}
for n, i in pairs(IDX) do NAME[i] = n end
g_fillTypeManager = {
  getFillTypeIndexByName = function(_self, name) return IDX[name] end,
  getFillTypeByIndex = function(_self, idx) if NAME[idx] then return { name = NAME[idx] } end end,
}
g_sprayTypeManager = nil
g_effectManager = nil
Sprayer = nil

-- The vanilla lookup: a shared effect only exists for the two vanilla indexes. An effect
-- object with raise = "a string" or a table makes it raise, but only on the retry (when
-- the field holds a vanilla index), as a lookup that fails on a half-built entry would.
local FOUND = { shared = true }
local calls
local vanillaGet = function(_mgr, effectObj)
  calls = calls + 1
  local idx = effectObj.fillTypeIndex or effectObj.fillType or effectObj.sprayTypeIndex or effectObj.currentFillType
  if effectObj.raiseAlways then error(effectObj.raiseAlways, 0) end
  if idx == IDX.LIQUIDFERTILIZER or idx == IDX.FERTILIZER then
    if effectObj.raise then
      if type(effectObj.raise) == "table" then error(effectObj.raise) end
      error(effectObj.raise, 0)
    end
    return FOUND
  end
  return nil
end
g_motionPathEffectManager = { getSharedMotionPathEffect = vanillaGet }

local hm = setmetatable({ hooks = {} }, { __index = HookManager })
T.eq("MP E0: the effect type hook installs", hm:installEffectTypeHook(), true)
local wrapped = g_motionPathEffectManager.getSharedMotionPathEffect
T.ok("MP E0b: the lookup is wrapped", not rawequal(wrapped, vanillaGet))
local mgr = g_motionPathEffectManager

-- Control: the retry works. The result comes back and the field holds the custom index.
do
  calls = 0
  local eff = { fillTypeIndex = IDX.UAN32 }
  local ok, res = pcall(wrapped, mgr, eff)
  T.ok("MP E1: a custom product is looked up (" .. tostring(res) .. ")", ok)
  T.ok("MP E2: it gets the shared effect of the vanilla product", rawequal(res, FOUND))
  T.eq("MP E3: the field holds the custom index again", eff.fillTypeIndex, IDX.UAN32)
  T.eq("MP E4: the vanilla lookup ran twice (first miss, then retry)", calls, 2)
end

-- A vanilla product is found at once and the wrapper does not retry.
do
  calls = 0
  local eff = { fillTypeIndex = IDX.LIQUIDFERTILIZER }
  T.ok("MP E5: a vanilla product is found", rawequal(wrapped(mgr, eff), FOUND))
  T.eq("MP E6: with one lookup", calls, 1)
  T.eq("MP E7: the field is untouched", eff.fillTypeIndex, IDX.LIQUIDFERTILIZER)
end

-- THE BUG: the retry raises an error.
do
  local eff = { fillTypeIndex = IDX.UAN32, raise = "lookup boom" }
  local ok, err = pcall(wrapped, mgr, eff)
  T.eq("MP E8: the error still reaches the caller", ok, false)
  T.eq("MP E9: with the same message and no added position prefix", err, "lookup boom")
  T.eq("MP E10: after the error the field holds the custom index", eff.fillTypeIndex, IDX.UAN32)
end

-- The same for each of the four fields the wrapper reads.
for _, fname in ipairs({ "fillType", "sprayTypeIndex", "currentFillType" }) do
  local eff = { [fname] = IDX.UREA, raise = "lookup boom" }
  local ok = pcall(wrapped, mgr, eff)
  T.eq("MP E11 " .. fname .. ": the error reaches the caller", ok, false)
  T.eq("MP E12 " .. fname .. ": after the error the field holds the custom index", eff[fname], IDX.UREA)
  T.eq("MP E13 " .. fname .. ": no other field was added", eff.fillTypeIndex, nil)
end

-- A table error object reaches the caller as the same object.
do
  local BOOM = { code = 9 }
  local eff = { fillTypeIndex = IDX.UAN32, raise = BOOM }
  local ok, err = pcall(wrapped, mgr, eff)
  T.eq("MP E14: a table error reaches the caller", ok, false)
  T.ok("MP E15: as the same table", rawequal(err, BOOM))
  T.eq("MP E16: the field holds the custom index", eff.fillTypeIndex, IDX.UAN32)
end

-- Through a Lua caller the message still has no added position prefix.
do
  local eff = { fillTypeIndex = IDX.UAN32, raise = "lookup boom" }
  local function caller() local r = wrapped(mgr, eff) return r end
  local ok, err = pcall(caller)
  T.eq("MP E17: the message is unchanged through a Lua caller", err, "lookup boom")
end

-- A retry that fails once does not poison the next lookup of the same object.
do
  calls = 0
  local eff = { fillTypeIndex = IDX.UAN32, raise = "lookup boom" }
  pcall(wrapped, mgr, eff)
  eff.raise = nil
  local res = wrapped(mgr, eff)
  T.ok("MP E18: the next lookup of the same effect object works", rawequal(res, FOUND))
  T.eq("MP E19: and the field is still the custom index", eff.fillTypeIndex, IDX.UAN32)
end

-- An error in the FIRST lookup is not caught (unchanged): it reaches the caller, field untouched.
do
  local eff = { fillTypeIndex = IDX.UAN32, raiseAlways = "first boom" }
  local ok, err = pcall(wrapped, mgr, eff)
  T.eq("MP E20: an error in the first lookup reaches the caller", err, "first boom")
  T.eq("MP E21: the field was never changed", eff.fillTypeIndex, IDX.UAN32)
end

-- No custom index on the object: nil comes back, nothing is written.
do
  local eff = { fillTypeIndex = 99 }
  calls = 0
  T.eq("MP E22: an unknown index gives nil", wrapped(mgr, eff), nil)
  T.eq("MP E22b: and the lookup is not retried for it", calls, 1)
  T.eq("MP E23: and the field is untouched", eff.fillTypeIndex, 99)
  T.eq("MP E24: an object with no fill type field gives nil", wrapped(mgr, {}), nil)
end

-- Cleanup puts the original lookup back.
do
  for _, h in ipairs(hm.hooks) do
    if h.name == "g_motionPathEffectManager.getSharedMotionPathEffect" then h.cleanup() end
  end
  T.ok("MP E25: cleanup puts the original lookup back", rawequal(g_motionPathEffectManager.getSharedMotionPathEffect, vanillaGet))
end

g_fillTypeManager, g_sprayTypeManager = saved.g_fillTypeManager, saved.g_sprayTypeManager
g_effectManager, g_motionPathEffectManager = saved.g_effectManager, saved.g_motionPathEffectManager
Sprayer = saved.Sprayer
