-- SF-T6-server_farmland_field_lookup_spec_test.lua
--
-- The server finds the engine Field for a Soil field id (a FARMLAND id) in three places
-- that took `g_fieldManager.fields[id]` whenever that entry had any farmland, even one
-- with another id: applyWeedMapState (the weed-map write), restoreGrassSward (the sward
-- restore after a deep pass) and _findFieldObject (the growth-stage read and the
-- tillage decomposition read). g_fieldManager.fields is an array in the map's own
-- order, so on a map where the index and the farmland id differ the weed map and the
-- grass of ANOTHER field were rewritten, and a farmland with no Field read the Field
-- at its array index. The shared SoilUtils.getFieldByFarmlandId (SF-T5) fixes all three.
--
-- THE ENTRY-POINT BAR IS EVERY ROW: each row calls the real method of the real
-- SoilFertilitySystem. The engine is a recorder: FieldUpdateTask keeps the Field it was
-- given, FieldState keeps the position it was asked to read.
--
--!env: modenv
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/utils/SoilUtils.lua, src/SoilFertilitySystem.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

-- index:    1  2  3  4
-- farmland: 5  3  1  2      farmland 4 has no Field; fields[4] belongs to farmland 2
local FARMLAND_AT_INDEX = { 5, 3, 1, 2 }

local function world()
    local fields = {}
    for i, fid in ipairs(FARMLAND_AT_INDEX) do
        fields[i] = { name = "idx" .. i, farmland = { id = fid }, posX = i * 100, posZ = i * 100 + 1,
            getDensityMapPolygon = function() return "poly" .. i end }
    end
    g_fieldManager = { fields = fields }
    local rec = { tasks = {}, reads = {} }
    g_server = { }
    g_currentMission = g_currentMission or {}
    g_currentMission.time = 100000
    g_currentMission.weedSystem = {
        getMapHasWeed = function() return true end,
        getHerbicideReplacements = function() return { weed = { replacements = { [1] = 5 } } } end,
    }
    FruitType = FruitType or { UNKNOWN = 0 }
    FieldState = { new = function()
        return { isValid = false, update = function(_, x, z) rec.reads[#rec.reads + 1] = x .. "," .. z end }
    end }
    FieldUpdateTask = { new = function()
        local t = {}
        function t:setField(f) self.field = f end
        function t:setArea(a) self.area = a end
        function t:setWeedState(s) self.weedState = s end
        function t:setFruit(f, g) self.fruit = f; self.growth = g end
        function t:enqueue() rec.tasks[#rec.tasks + 1] = self end
        return t
    end }
    local sys = setmetatable({ log = function() end, fieldData = {} }, { __index = SoilFertilitySystem })
    return sys, rec
end
local CLEAR = SoilConstants.WEED_PRESSURE.WEED_STATE_CLEAR

-- A. applyWeedMapState writes the weed map of the right Field.
do
    local sys, rec = world()
    sys:applyWeedMapState(1, CLEAR)
    T.eq("A1 [reached] farmland 1 enqueues one task", #rec.tasks, 1)
    T.eq("A2 over the Field of farmland 1 (index 3), not the one at array index 1", rec.tasks[1] and rec.tasks[1].field.name, "idx3")
    T.eq("A3 and over that Field's polygon", rec.tasks[1] and rec.tasks[1].area, "poly3")
    sys, rec = world()
    sys:applyWeedMapState(3, CLEAR)
    T.eq("A4 farmland 3 is the Field at index 2, not index 3", rec.tasks[1] and rec.tasks[1].field.name, "idx2")
    sys, rec = world()
    sys:applyWeedMapState(4, CLEAR)
    T.eq("A5 a farmland with no Field writes nothing (index 4 holds farmland 2)", #rec.tasks, 0)
    sys, rec = world()
    sys:applyWeedMapState(2, CLEAR)
    T.eq("A6 a farmland found at its own array index still works (farmland 2 is at index 4)", rec.tasks[1] and rec.tasks[1].field.name, "idx4")
    sys, rec = world()
    g_fieldManager.fields[1].farmland = nil
    sys:applyWeedMapState(5, CLEAR)
    T.eq("A7 a Field with no farmland is skipped, not an error", #rec.tasks, 0)
    sys, rec = world()
    g_fieldManager = nil
    local okA8 = pcall(sys.applyWeedMapState, sys, 1, CLEAR)
    T.eq("A8 no field manager does not raise and writes nothing", tostring(okA8) .. "/" .. #rec.tasks, "true/0")
end

-- B. restoreGrassSward restores the grass of the right Field.
do
    local sys, rec = world()
    sys:restoreGrassSward(1, 9, 3)
    T.eq("B1 [reached] farmland 1 enqueues one task", #rec.tasks, 1)
    T.eq("B2 over the Field of farmland 1 (index 3), not index 1", rec.tasks[1] and rec.tasks[1].field.name, "idx3")
    T.eq("B3 with the sampled fruit and growth state", (rec.tasks[1] and rec.tasks[1].fruit or 0) * 10 + (rec.tasks[1] and rec.tasks[1].growth or 0), 93)
    sys, rec = world()
    sys:restoreGrassSward(4, 9, 3)
    T.eq("B4 a farmland with no Field restores nothing", #rec.tasks, 0)
end

-- C. _findFieldObject and the growth read.
do
    local sys = world()
    T.eq("C1 farmland 1 is the Field at index 3", sys:_findFieldObject(1).name, "idx3")
    T.eq("C2 farmland 4 has no Field: nil, not the Field at index 4", sys:_findFieldObject(4), nil)
    local sys2, rec = world()
    sys2:_getFieldGrowthFraction(1)
    T.eq("C3 the growth read samples the centre of the Field of farmland 1 (index 3)", rec.reads[1], "300,301")
    sys2, rec = world()
    sys2:_getFieldGrowthFraction(4)
    T.eq("C4 the growth read of a farmland with no Field samples nothing", #rec.reads, 0)
end
