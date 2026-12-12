-- The three One Ground consumers read the Option-Scaling profile with
-- the wrong argument list, so the profile was always nil and every Agronomy dial change was ignored.
--
-- The vendored contract is `OptionScalingResolver.readProfile(settingsHub)` (src/integrations/
-- OptionScalingResolver.lua, readProfile): a plain function call with the hub as its one argument.
-- GrowthBlock, GrowthCredit and ZoneYield each wrapped it as
-- `pcall(OptionScalingResolver.readProfile, OptionScalingResolver, hub)`, which hands the resolver
-- table in as the hub. The resolver then asks that table for :getValue, finds none, and answers
-- "spine absent" (nil), the neutral. The earlier bars (SF-53, SF-78, SF-14) pass a hand-built
-- profile table straight to the effective* functions, so they never ran the read.
--
-- These rows go through the three classes' own `_readProfile`, the only entry the mod uses, with a
-- hub that follows the real getValue(module, key) contract and refuses a call whose self is not the hub.
--!load: src/utils/Logger.lua, src/maps/SoilValueMaps.lua, src/ViabilityMask.lua, src/integrations/OptionScalingResolver.lua, src/GrowthBlock.lua, src/GrowthCredit.lua, src/ZoneYield.lua

local R = OptionScalingResolver

-- A hub shaped like SettingsHub: getValue is a method and reads its own tables through self.
local function makeHub(opts)
    local hub = { calls = 0, wrongSelf = 0 }
    local values = {
        [R.PRESET_KEY] = opts.preset,
        [R.dialKey("agronomy")] = opts.agronomy,
        [R.switchKey("agronomy")] = opts.agronomySwitch,
    }
    hub.values = values
    hub.getValue = function(self, module, key)
        hub.calls = hub.calls + 1
        if self ~= hub or module ~= R.MODULE then hub.wrongSelf = hub.wrongSelf + 1 return nil end
        return self.values[key]
    end
    return hub
end

local classes = {
    { name = "GrowthBlock",  obj = GrowthBlock.new({}) },
    { name = "GrowthCredit", obj = GrowthCredit.new({}) },
    { name = "ZoneYield",    obj = ZoneYield.new({}) },
}

local oldMission = g_currentMission

local function withHub(hub, fn)
    g_currentMission = { settingsHub = hub }
    local ok, err = pcall(fn)
    g_currentMission = oldMission
    if not ok then error(err, 0) end
end

-- ── Punishing: Agronomy dial at 2.0 reaches every consumer ───────────────────────
for _, c in ipairs(classes) do
    local hub = makeHub({ preset = "punishing", agronomy = 2, agronomySwitch = true })
    withHub(hub, function()
        local profile = c.obj:_readProfile()
        T.eq(c.name .. " read returns a profile when the spine is registered", type(profile), "table")
        T.eq(c.name .. " read carries the Agronomy intensity", profile and profile.dials.agronomy, 2)
        T.eq(c.name .. " read carries the preset", profile and profile.preset, "punishing")
        T.eq(c.name .. " read calls getValue on the hub itself", hub.wrongSelf, 0)
    end)
end

withHub(makeHub({ preset = "punishing", agronomy = 2, agronomySwitch = true }), function()
    T.eq("GrowthBlock restore cap follows the dial (Punishing)",
        GrowthBlock.effectiveRestoreSteps(classes[1].obj:_readProfile()), 2)
    local periods = GrowthCredit.effectiveThresholdDays(classes[2].obj:_readProfile(), 1)
    T.eq("GrowthCredit threshold follows the dial (Punishing)", periods, 3)
    T.eq("ZoneYield variation scale follows the dial (Punishing)",
        ZoneYield.effectiveVariationScale(classes[3].obj:_readProfile()), 1.5)
end)

-- ── Relaxed: dial at 0 lowers the variation scale ────────────────────────────────
withHub(makeHub({ preset = "relaxed", agronomy = 0, agronomySwitch = true }), function()
    T.eq("ZoneYield variation scale follows the dial (Relaxed)",
        ZoneYield.effectiveVariationScale(classes[3].obj:_readProfile()), 0.5)
    T.eq("GrowthBlock restore cap stays at its floor (Relaxed)",
        GrowthBlock.effectiveRestoreSteps(classes[1].obj:_readProfile()), 1)
end)

-- ── The default dial (1.0, Standard) is the neutral for all three ────────────────
withHub(makeHub({ preset = "standard", agronomy = 1, agronomySwitch = true }), function()
    T.eq("GrowthBlock restore cap is neutral at the default dial", GrowthBlock.effectiveRestoreSteps(classes[1].obj:_readProfile()), 1)
    T.eq("GrowthCredit threshold is neutral at the default dial", (GrowthCredit.effectiveThresholdDays(classes[2].obj:_readProfile(), 1)), 2)
    T.eq("ZoneYield variation scale is neutral at the default dial", ZoneYield.effectiveVariationScale(classes[3].obj:_readProfile()), 1)
end)

-- ── Edge cases: neutral stays neutral ────────────────────────────────────────────
-- Dial switched off: a profile is read, the value resolves to the declared neutral.
withHub(makeHub({ preset = "punishing", agronomy = 2, agronomySwitch = false }), function()
    for _, c in ipairs(classes) do
        T.eq(c.name .. " switch off still reads a profile", type(c.obj:_readProfile()), "table")
    end
    T.eq("GrowthBlock switch off is neutral", GrowthBlock.effectiveRestoreSteps(classes[1].obj:_readProfile()), 1)
    T.eq("GrowthCredit switch off is neutral", (GrowthCredit.effectiveThresholdDays(classes[2].obj:_readProfile(), 1)), 2)
    T.eq("ZoneYield switch off is neutral", ZoneYield.effectiveVariationScale(classes[3].obj:_readProfile()), 1)
end)

-- Spine not registered (hub answers nil for the preset): no profile.
withHub(makeHub({}), function()
    for _, c in ipairs(classes) do
        T.eq(c.name .. " unregistered spine reads nil", c.obj:_readProfile(), nil)
    end
end)

-- No hub on the mission, and no mission: no profile, no error.
withHub(nil, function()
    for _, c in ipairs(classes) do
        T.eq(c.name .. " no hub reads nil", c.obj:_readProfile(), nil)
    end
end)
g_currentMission = nil
for _, c in ipairs(classes) do
    T.eq(c.name .. " no mission reads nil", c.obj:_readProfile(), nil)
end
g_currentMission = oldMission

-- Resolver absent (a build without the vendored file): no profile, no error.
do
    local saved = OptionScalingResolver
    OptionScalingResolver = nil
    withHub(makeHub({ preset = "punishing", agronomy = 2, agronomySwitch = true }), function()
        for _, c in ipairs(classes) do
            T.eq(c.name .. " no resolver reads nil", c.obj:_readProfile(), nil)
        end
    end)
    OptionScalingResolver = saved
end
