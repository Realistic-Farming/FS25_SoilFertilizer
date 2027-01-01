-- Two implements on one field. Use the installed start/end callbacks and the
-- nutrient writer. Count the 2 m cells receiving K, ignoring sub-step fallback dots.
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/utils/DurationScaling.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua, tools/test/lua/SF-1098-coverage_2m_world.lua

C2W.registerFillType("POTASH", 51)
C2W.registerFillType("LIQUID_POTASH", 52)
g_fillTypeManager:getFillTypeByIndex(51).massPerLiter = 0.001

local function run(label, secondProduct)
    local ss, hm = C2W.install("overlap", { enabled = true, overlapPrevention = false })
    ss.settings.enabled = true
    ss.onFertilizerApplied, ss.paintBoomStrip, hm.getBoomLineEndpoints = nil, nil, nil
    local field = C2W.addField(ss, 7, 10)
    local cells, count = {}, 0
    ss.valueMaps = {
        available = true, terrainSize = 2048,
        getGrainMetres = function() return 2 end,
        getLayerEntry = function() return { def = { minVal = 0, maxVal = 100 } } end,
        addPaintStrip = function(_, key, x, z, wx, wz, hx, hz, delta)
            if key ~= "potassium" or delta < 100 / 254 then return end
            local cx, cz = (x + wx) / 2, (z + hz) / 2
            local id = cx + 2048 * cz
            cells[id] = (cells[id] or 0) + math.floor(delta * 254 / 100)
            count = count + 1
        end,
    }
    local function planter(product)
        local v = C2W.boom12({ sections = false, fillType = product, fwd = 0 })
        v.spec_sowingMachine = {}
        v.spec_workArea.workAreas[1].functionName = "processSowingMachineArea"
        v.movingDirection, v.lastSpeed = 1, 12 / 3600
        -- 225 L/ha over 12 x 0.5 m, dry density 1 kg/L.
        v.spec_sprayer.workAreaParameters.usage = 0.135
        g_currentMission.vehicleSystem:addVehicle(v)
        return v
    end
    local a, b = planter(51), planter(secondProduct)
    for step = 0, 20 do
        C2W.place(a, 0, step * 0.5, 0, 1)
        C2W.tick(a, 150)
        -- Both implements process the same mission tick.
        g_currentMission.time = g_currentMission.time - 150
        C2W.place(b, 100, step * 0.5, 0, 1)
        C2W.tick(b, 150)
    end
    T.near(label .. " both doses booked", field.fertilizerApplied or 0, 42 * 0.135, 0.00001)
    T.eq(label .. " two 12 x 10 m strips, once per cell", count, 60)
    -- At K=100 per 1000 units, each strip gains 22.5 points, or 57 raw steps.
    for _, center in ipairs({ 0, 100 }) do
        local correct = 0
        for x = center - 5, center + 5, 2 do
            for z = 1, 9, 2 do
                if cells[x + 2048 * z] == 57 then correct = correct + 1 end
            end
        end
        T.eq(label .. " full dose in lane at x=" .. center, correct, 30)
    end
end

run("different products", 52)
run("same product", 51)
C2W.restore()
