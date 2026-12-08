-- SF-section_rate_weight_share_test.lua
--
-- How the sprayer area hook (installSprayerAreaHook) shares one tick's litres across the
-- active sections by their Variable Rate weights, for a section that has no weight.
--
-- The Variable Rate hook stores no weight for a centre section (it skips isCenter) and See &
-- Spray stores none for a section with no readable ground. The area hook used 1.0 for such a
-- section. While every stored weight was a blend from 1.0 (0.72 to 1.20) that gave a centre
-- section up to 1.4 times a side section's share. With the blend fixed (0.30 to 1.50) it would
-- give it 3.3 times over ground at the N target. A section with no weight now takes the mean
-- of the stored weights, so it neither draws nor gives away credit.
--
-- THE ENTRY-POINT BAR: the REAL installSprayerAreaHook and installSectionStatePreserver in
-- production's order, driven through Sprayer.onStartWorkAreaProcessing and
-- onEndWorkAreaProcessing (MAINT-229-section_boom_world.lua). The stored weights are written
-- each tick by an append on onStartWorkAreaProcessing, through the REAL SoilSensorManager, where
-- the Variable Rate hook writes them; the litres are read where the area hook hands them to the
-- soil system (onFertilizerApplied). No committed test runs the real Variable Rate hook and the
-- area hook together.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/SoilSensorManager.lua, src/SoilFertilitySystem.lua, src/hooks/HookManager.lua, tools/test/lua/MAINT-229-section_boom_world.lua

local centreBoom, cpBoom, run = SBW.centreBoom, SBW.cpBoom, SBW.run

--- Drive a lane; an append stores these weights each tick through the REAL SoilSensorManager,
--- as the Variable Rate hook does (clear with the product, then set). opts.source: the product
--- the weights are stored for (default: the sprayer's own); opts.onceOnly: store on the first
--- tick only. Returns the litres per onFertilizerApplied call in the last tick, and per fill type.
local function share(v, weightFor, opts, multiTank)
    opts = opts or {}
    local calls, last, sm, ticks = {}, nil, nil, 0
    run(v, multiTank == true, function(sprayer)
        ticks = ticks + 1
        if sm == nil then
            sm = SoilSensorManager.new()
            g_SoilFertilityManager.sensorManager = sm
        end
        if not opts.onceOnly or ticks == 1 then
            local ft = opts.source or sprayer.spec_sprayer.workAreaParameters.sprayFillType
            sm:clearSectionRates(sprayer.id, ft)
            for _, s in ipairs(sprayer.spec_variableWorkWidth.sections) do
                local w = weightFor(s)
                if w ~= nil then sm:setSectionRate(sprayer.id, s, w) end
            end
        end
        local ss = g_SoilFertilityManager.soilSystem
        if not ss._spy then
            ss._spy = true
            local orig = ss.onFertilizerApplied
            ss.onFertilizerApplied = function(self, fId, ft, litres, ...)
                calls[#calls + 1] = { ft = ft, l = litres }
                return orig(self, fId, ft, litres, ...)
            end
        end
        last = #calls
    end)
    local out, byFt = {}, {}
    for i = (last or 0) + 1, #calls do
        out[#out + 1] = calls[i].l
        byFt[calls[i].ft] = byFt[calls[i].ft] or {}
        table.insert(byFt[calls[i].ft], calls[i].l)
    end
    return out, byFt
end
local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) <= 1e-9 * math.max(1, math.abs(b)) end
local function fmt(x) return x and string.format("%.5f", x) or "nil" end

do
    local v = centreBoom()
    local l = share(v, function(s) if s.isCenter then return nil end return 0.30 end)
    T.eq("C0 the bench: one call per section in the last tick (11)", #l, 11)
    T.ok("C1 NAMED: every side section at 0.30 and a centre section with no weight: the centre gets a side's share ("
         .. fmt(l[6]) .. " and " .. fmt(l[1]) .. ")", near(l[6], l[1]))
    local total = 0
    for _, x in ipairs(l) do total = total + x end
    T.ok("C2 the eleven shares add up to eleven equal parts", near(total, 11 * l[1]))
end
do
    -- the weights only share the tick's litres: the total is the same with and without them
    local function total(l) local t = 0; for _, x in ipairs(l) do t = t + x end; return t end
    local without = total(share(centreBoom(), function() return nil end))
    local with = total(share(centreBoom(), function(s) if s.isCenter then return nil end return 0.30 end))
    T.ok("C2b NAMED: the weights do not change the tick's total (" .. fmt(with) .. " L with them, " .. fmt(without)
         .. " L without)", without > 0 and near(with, without))
end
do
    local v = centreBoom()
    local l = share(v, function(s)
        if s.isCenter then return nil end
        return (s.lat > 0) and 0.30 or 1.50
    end)
    -- mean of the stored weights: (5 x 0.30 + 5 x 1.50) / 10 = 0.90; the sum is 9.0 + 0.9 = 9.9
    T.ok("C3 sides at 0.30 and 1.50: the centre takes the mean weight 0.90 (share 0.90 / 9.9 of the tick, "
         .. fmt(l[6] and l[1] and l[6] / l[1] * 0.30) .. ")", l[6] ~= nil and near(l[6] / l[1], 0.90 / 0.30))
end
do
    local v = cpBoom()
    local l = share(v, function() return nil end)
    local same = #l == 12
    for i = 2, #l do if not near(l[i], l[1]) then same = false end end
    T.ok("C4 no stored weights at all (Variable Rate off): every section an equal share, as before", same)
end
do
    local v = cpBoom()
    local l = share(v, function(s) return (s.lat == 3) and 1.50 or 0.30 end)
    T.ok("C5 stored weights on every section: the shares follow them (1.50 against 0.30 is 5 times)",
         #l == 12 and near(l[6] / l[1], 5))
end

local function allEqual(l, n)
    if #l ~= n then return false end
    for i = 2, #l do if not near(l[i], l[1]) then return false end end
    return true
end
do
    -- the multi-tank path: a second tank of FERTILIZER gets even shares, since the stored
    -- rates are the main product's
    local v = centreBoom()
    v.spec_fillUnit.fillUnits[2] = { fillLevel = 1200, fillType = 42 }   -- FERTILIZER (the world's FT)
    v.spec_sprayer.workAreaParameters.sprayVehicle = v
    v.spec_sprayer.workAreaParameters.sprayVehicleFillUnitIndex = 1
    local _, byFt = share(v, function(s)
        if s.isCenter then return nil end
        return (s.lat > 0) and 0.30 or 1.50
    end, nil, true)
    local main, second = byFt[45] or {}, byFt[42] or {}
    T.ok("C6 the main tank follows its weights (1.50 against 0.30)", #main == 11 and near(main[11] / main[1], 5))
    T.ok("C7 NAMED: the second tank, another product: even shares, not the main product's weights (" .. #second .. " calls)",
         allEqual(second, 11))
end
do
    local l = share(centreBoom(), function(s) return (s.lat > 0) and 0.30 or 1.50 end, { source = 99 })
    T.ok("C8 NAMED: rates stored for another product share nothing: even shares", allEqual(l, 11))
end
do
    local l = share(centreBoom(), function(s) return (s.lat > 0) and 0.30 or 1.50 end, { onceOnly = true })
    T.ok("C9 NAMED: rates from an earlier tick (no store this tick) share nothing: even shares", allEqual(l, 11))
end

SBW.restore()
T.summary()
