-- SF-T7-hook_cleanup_spec_test.lua: the hooks the manager installs are all undone by
-- uninstallAll, including when installAll never finished.
--
-- T7: installBaleBirthHook (Bale.register), installBaleDeleteHook (Bale.delete) and
--     installBaleStorageFrame (the object storage's bale class addToStorage) replaced an
--     engine function and never wrote a cleanup row, so each mod load in one game session
--     stacked another wrapper on the engine function.
-- T8: uninstallAll returned at once while `installed` was false. `installed` turns true
--     as the LAST line of installAll, but rows are written before that point (the two
--     early installers run before installAll, and every installer ahead of one that
--     stops installAll midway), so those hooks stayed on the engine for good.
--
-- The world: a Bale class and a PlaceableObjectStorage registry shaped as the engine has
-- them (Bale.lua register/delete; PlaceableObjectStorage.lua:881-889, :931), the mod's own
-- installers, and SoilFertilitySystem.delete as the real unload entry for T8.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua

local saved = { Bale = Bale, PlaceableObjectStorage = PlaceableObjectStorage, BalerCollection = BalerCollection,
                g_SoilFertilityManager = g_SoilFertilityManager, removeModEventListener = removeModEventListener,
                debug = SoilLogger.debug, info = SoilLogger.info, warning = SoilLogger.warning }
SoilLogger.debug, SoilLogger.info, SoilLogger.warning = function() end, function() end, function() end
g_SoilFertilityManager = nil
BalerCollection = nil

local function newWorld()
  local w = {}
  w.registerFn = function() end
  w.deleteFn   = function() end
  w.storeFn    = function() end
  Bale = { register = w.registerFn, delete = w.deleteFn }
  w.storageCls = { addToStorage = w.storeFn }
  PlaceableObjectStorage = { ABSTRACT_OBJECTS_BY_CLASS_NAME = { Bale = w.storageCls } }
  return w
end

local function untouched(name, w)
  T.ok(name .. " Bale.register is the engine's own", Bale.register == w.registerFn, "a wrapper is still on Bale.register")
  T.ok(name .. " Bale.delete is the engine's own", Bale.delete == w.deleteFn, "a wrapper is still on Bale.delete")
  T.ok(name .. " addToStorage is the engine's own", w.storageCls.addToStorage == w.storeFn, "a wrapper is still on addToStorage")
end

local function installBale(hm)
  local a = hm:installBaleBirthHook()
  local b = hm:installBaleDeleteHook()
  local c = hm:installBaleStorageFrame()
  T.ok("install: all three bale hooks report success", a and b and c, "one installer refused")
end

-- ---- T7: the bale hooks are cleaned up ----------------------------------------------
do
  local w = newWorld()
  local hm = HookManager.new()
  installBale(hm)
  T.ok("T7 A1: the hooks replaced the engine functions", Bale.register ~= w.registerFn and Bale.delete ~= w.deleteFn and w.storageCls.addToStorage ~= w.storeFn)
  hm.installed = true   -- as the last line of installAll leaves it
  hm:uninstallAll()
  untouched("T7 A2: after uninstallAll", w)
  T.ok("T7 A3: installed is false again, so installAll may run on the next load", hm.installed == false)
end

do  -- the mod loads again in one session: install, unload, install, unload
  local w = newWorld()
  for round = 1, 3 do
    local hm = HookManager.new()
    installBale(hm)
    hm.installed = true
    hm:uninstallAll()
  end
  untouched("T7 B1: after three load/unload rounds", w)
end

do  -- depth: a second load after an unload wraps the engine function once, not twice
  local w = newWorld()
  local hm = HookManager.new()
  installBale(hm)
  hm.installed = true
  hm:uninstallAll()
  local hm2 = HookManager.new()
  installBale(hm2)
  local innerSeen = nil
  -- the wrapper's delegate is the engine function itself, not the first load's wrapper
  hm2.installed = true
  T.ok("T7 C1: the second load's row restores the engine function, not a wrapper",
    hm2.hooks[1].original == w.registerFn and hm2.hooks[2].original == w.deleteFn and hm2.hooks[3].original == w.storeFn)
  hm2:uninstallAll()
  untouched("T7 C2: after the second unload", w)
end

do  -- rows exist and name the hooks
  newWorld()
  local hm = HookManager.new()
  installBale(hm)
  T.eq("T7 D1: three cleanup rows", #hm.hooks, 3)
end

do  -- a refused install writes no row and leaves nothing to undo
  local w = newWorld()
  Bale = nil
  PlaceableObjectStorage = nil
  local hm = HookManager.new()
  T.ok("T7 E1: no Bale class: birth refused", hm:installBaleBirthHook() == false)
  T.ok("T7 E2: no Bale class: delete refused", hm:installBaleDeleteHook() == false)
  T.ok("T7 E3: no storage registry: frame refused", hm:installBaleStorageFrame() == false)
  T.eq("T7 E4: no rows", #hm.hooks, 0)
  hm:uninstallAll()
  T.ok("T7 E5: uninstall with nothing installed is safe", true)
end

-- ---- T8: uninstallAll before installAll finished -------------------------------------
do
  local w = newWorld()
  local hm = HookManager.new()
  installBale(hm)                       -- installed stays false: installAll did not finish
  T.ok("T8 A1: installed is false", hm.installed == false)
  hm:uninstallAll()
  untouched("T8 A2: uninstallAll restored them anyway", w)
  T.eq("T8 A3: the rows are gone", #hm.hooks, 0)
end

do  -- a plain register row (the early installers' kind) and a cleanup row
  local target = { fn = function() end }
  local orig = target.fn
  target.fn = function() end
  local cleaned = 0
  local hm = HookManager.new()
  hm:register(target, "fn", orig, "plain")
  hm:registerCleanup("cb", function() cleaned = cleaned + 1 end)
  hm:uninstallAll()
  T.ok("T8 B1: plain row restored with installed false", target.fn == orig)
  T.eq("T8 B2: cleanup row ran once", cleaned, 1)
  hm:uninstallAll()
  T.eq("T8 B3: a second uninstall runs nothing again", cleaned, 1)
end

do  -- two layers on one function unwind newest first, so the engine function is back
  local t = {}
  local o0 = function() end
  t.fn = o0
  local hm = HookManager.new()
  local w1 = function() end
  hm:register(t, "fn", o0, "layer 1"); t.fn = w1
  local w2 = function() end
  hm:register(t, "fn", w1, "layer 2"); t.fn = w2
  hm:uninstallAll()
  T.ok("T8 F1: both layers unwound to the engine function", t.fn == o0, "restored in the wrong order")
end

do  -- a cleanup that throws does not stop the rows below it or the listener
  local t = { fn = function() end }
  local o = t.fn
  t.fn = function() end
  local removed = 0
  removeModEventListener = function() removed = removed + 1 end
  local hm = HookManager.new()
  hm:register(t, "fn", o, "restorable")
  hm:registerCleanup("throws", function() error("boom") end)
  hm._clientJoinListener = {}
  local ok, err = pcall(hm.uninstallAll, hm)
  T.ok("T8 G0: uninstallAll returns although a cleanup throws", ok, tostring(err))
  T.ok("T8 G1: the row below the failing cleanup was restored", t.fn == o)
  T.eq("T8 G2: the listener was still removed", removed, 1)
  T.eq("T8 G3: the rows are gone", #hm.hooks, 0)
end

do  -- the client-join listener is removed even with no row
  local removed = 0
  removeModEventListener = function(l) removed = removed + 1 end
  local hm = HookManager.new()
  hm._clientJoinListener = {}
  hm:uninstallAll()
  T.eq("T8 C1: the listener was removed", removed, 1)
  T.ok("T8 C2: and forgotten", hm._clientJoinListener == nil)
end

do  -- the real unload entry: SoilFertilitySystem.delete
  local w = newWorld()
  local hm = HookManager.new()
  installBale(hm)
  local sys = { hookManager = hm }
  local ok, err = pcall(SoilFertilitySystem.delete, sys)
  T.ok("T8 D1: SoilFertilitySystem.delete ran (" .. tostring(err) .. ")", ok)
  untouched("T8 D2: after the system's own delete", w)
end

do  -- a never-used manager: nothing to do, still safe, installAll gate untouched
  local hm = HookManager.new()
  hm:uninstallAll()
  T.ok("T8 E1: empty manager stays uninstalled", hm.installed == false and #hm.hooks == 0)
end

Bale, PlaceableObjectStorage, BalerCollection = saved.Bale, saved.PlaceableObjectStorage, saved.BalerCollection
g_SoilFertilityManager, removeModEventListener = saved.g_SoilFertilityManager, saved.removeModEventListener
SoilLogger.debug, SoilLogger.info, SoilLogger.warning = saved.debug, saved.info, saved.warning
