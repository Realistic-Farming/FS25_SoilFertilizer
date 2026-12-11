-- SF-1249-traffic_gate_mm_scale_test.lua
--
-- Realistic-Farming/FS25_SoilFertilizer#1249, rule 1 (the traffic bruise gate).
--
-- THE DEFECT THIS PINS (development c03fc5eb): the bruise gate read the blended wetness against 0.5 whatever the
-- scale. On SCS water part A (SCS publishes getFieldWater) getMoisture is a millimetre value (0 = wilting
-- point, 0.8 = field capacity, 1 = saturation), where a normal field sits at 0.6 to 0.8, so the gate is open
-- on about 88 percent of days instead of the 29 percent of the old scale. DECIDED: on the millimetre scale
-- the gate is 0.65 (90 percent of field-capacity water, the sourced trafficability limit); the old scale
-- keeps 0.5; the compaction multiplier keeps receiving the raw blend.
--
-- ENTRY: SoilFertilityManager:_checkVehicleCompaction (the pass update() runs), the vehicle moved between two
-- samples so the drag write runs, as in production. The write is observed on the value map, the wetness the
-- compaction model got is recorded.
--
--   G0  world: a field above the gate writes, below does not (old scale and no SCS, today's numbers)
--   G1  mm scale: 0.60 is below 0.65, no write (fails on development)
--   G2  mm scale: 0.65 writes, 0.66 writes, 0.649 does not (edge)
--   G3  old scale (getFieldWater absent): 0.5 holds, 0.55 writes, 0.45 does not
--   G4  rule 2 receives the raw blend on both scales (0.6 stays 0.6)
--   G5  getFieldWater present but raises when called: still the mm scale (never called)
--   G6  getFieldWater present, SCS answers nil for the field (untracked or switched off): blend is the rain scalar
--   G7  getFieldWater a non-function: old scale
--   G8  no SCS at all: rain scalar at the old gate
--   G9  SCS only on the bare global (mission has none): still detected
--   G10 getMoisture raises: rain scalar, gate by scale
--
--!env: modenv
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/TrafficDrag.lua, src/SoilFertilityManager.lua

local SOIL_ENV = _ENV
local REAL_G = getmetatable(SOIL_ENV).__index

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local POS = { x = 100, z = 100 }
local vehicle = { id = 1, rootNode = "veh1",
    spec_wheels = { wheels = { { physics = { hasGroundContact = true } } } } }
function vehicle:getTotalMass() return 20 end
REAL_G.getWorldTranslation = function(node) return POS.x, 0, POS.z end
REAL_G.FSDensityMapUtil = { getFruitTypeIndexAtWorldPos = function() return 3, 4 end }
local DAY = 1
local savedMission = REAL_G.g_currentMission
local mission = {
    environment = { currentDay = 10, dayTime = 12 * 3600000 },
    vehicleSystem = { vehicles = { vehicle } },
    timeGuard = { getContext = function() return { monotonicDay = DAY } end },
}
function mission:getIsServer() return true end
REAL_G.g_currentMission = mission

local MOISTURE = nil
local csm
local function setScs(kind)
    mission.cropStressManager = nil
    REAL_G.g_cropStressManager = nil
    csm = nil
    if kind == nil then return end
    csm = {}
    function csm:getMoisture(fid) if kind == "raise" then error("boom") end return MOISTURE end
    if kind == "mm" or kind == "mm-global" then
        function csm:getFieldWater(fid) return { fieldCapacity = 0.8 } end
    elseif kind == "mm-raise" then
        function csm:getFieldWater(fid) error("getFieldWater raised") end
    elseif kind == "nonfn" then
        csm.getFieldWater = true
    end
    if kind == "mm-global" then REAL_G.g_cropStressManager = csm else mission.cropStressManager = csm end
end

local WRITES = {}
local RAIN = 0.0
local mgr = setmetatable({
    settings = { compactionEnabled = true },
    soilSystem = {
        hookManager = { getFieldIdAtWorldPosition = function() return 5 end },
        vmAvailable = function() return true end,
        valueMaps = nil,
        compactStrip = function() end,
    },
}, { __index = SoilFertilityManager })
mgr.soilSystem.valueMaps = {
    readValueAtWorld = function() return 0 end,
    writeValueAtWorld = function(_, layer, x, z, v) WRITES[#WRITES + 1] = { layer = layer, v = v } end,
}
mgr._updateSoilWetness = function(self) self._soilWetness01 = RAIN end
mgr.valueMaps = mgr.soilSystem.valueMaps

local WET
SoilCompactionModel = { pointsForVehicle = function(_v, wet) WET = wet; return 1.0, "bench" end }

-- One pass with a fresh moved vehicle and a new day: returns (wrote, wetnessGivenToCompaction)
local nextX = 100
local function pass(scsKind, moisture, rain)
    setScs(scsKind); MOISTURE = moisture; RAIN = rain
    DAY = DAY + 1
    mgr._trafficDragDays = nil; mgr._compactionLast = nil
    WRITES = {}; WET = nil
    POS.x = 100; mgr:_checkVehicleCompaction()      -- first sample: lays nothing
    POS.x = 105; mgr:_checkVehicleCompaction()      -- moved 5 m: drag runs
    return #WRITES > 0, WET
end

group("G0", function()
    T.eq("G0 no SCS, rain 0.55: writes", (pass(nil, nil, 0.55)), true)
    T.eq("G0 no SCS, rain 0.45: no write", (pass(nil, nil, 0.45)), false)
end)

group("G1", function()
    T.eq("G1 mm scale, SCS 0.60: below 0.65, no write", (pass("mm", 0.60, 0.1)), false)
    T.eq("G1 mm scale, SCS 0.50, no write", (pass("mm", 0.50, 0.1)), false)
end)

group("G2", function()
    T.eq("G2 mm scale 0.66 writes", (pass("mm", 0.66, 0.1)), true)
    T.eq("G2 mm scale 0.65 writes (at the gate)", (pass("mm", 0.65, 0.1)), true)
    T.eq("G2 mm scale 0.649 does not", (pass("mm", 0.649, 0.1)), false)
    T.eq("G2 mm scale field capacity 0.8 writes", (pass("mm", 0.8, 0.0)), true)
    T.eq("G2 mm scale: the rain scalar 0.7 alone (SCS dry) still writes", (pass("mm", 0.1, 0.7)), true)
end)

group("G3", function()
    T.eq("G3 old scale 0.55 writes", (pass("old", 0.55, 0.1)), true)
    T.eq("G3 old scale 0.50 writes (at the gate)", (pass("old", 0.50, 0.1)), true)
    T.eq("G3 old scale 0.45 does not", (pass("old", 0.45, 0.1)), false)
end)

group("G4", function()
    local _, w = pass("mm", 0.6, 0.1)
    T.eq("G4 mm scale: compaction gets the raw blend 0.6, not rescaled", w, 0.6)
    local _, w2 = pass("old", 0.6, 0.1)
    T.eq("G4 old scale: compaction gets 0.6", w2, 0.6)
    local _, w3 = pass("mm", 0.2, 0.55)
    T.eq("G4 mm scale: the rain scalar wins the blend, passed raw", w3, 0.55)
end)

group("G5", function()
    T.eq("G5 getFieldWater raising is never called: mm gate, 0.6 no write", (pass("mm-raise", 0.6, 0.1)), false)
    T.eq("G5 same, 0.7 writes", (pass("mm-raise", 0.7, 0.1)), true)
end)

group("G6", function()
    T.eq("G6 untracked field (nil moisture), rain 0.55 on the mm scale: no write", (pass("mm", nil, 0.55)), false)
    T.eq("G6 untracked field, rain 0.7: writes", (pass("mm", nil, 0.7)), true)
end)

group("G7", function()
    T.eq("G7 getFieldWater a non-function: old scale, 0.55 writes", (pass("nonfn", 0.55, 0.1)), true)
end)

group("G8", function()
    T.eq("G8 no SCS, rain 0.5 writes", (pass(nil, nil, 0.5)), true)
end)

group("G9", function()
    T.eq("G9 only the bare global: 0.6 no write", (pass("mm-global", 0.6, 0.1)), false)
    T.eq("G9 only the bare global: 0.7 writes", (pass("mm-global", 0.7, 0.1)), true)
end)

group("G10", function()
    T.eq("G10 getMoisture raising: rain scalar 0.55, old scale (no getFieldWater) writes", (pass("raise", nil, 0.55)), true)
end)

REAL_G.g_currentMission = savedMission
REAL_G.g_cropStressManager = nil
