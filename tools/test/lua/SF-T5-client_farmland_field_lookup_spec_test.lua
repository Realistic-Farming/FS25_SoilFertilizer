-- SF-T5-client_farmland_field_lookup_spec_test.lua
--
-- A pure client paints the soil layers from the field data the server sends. That data
-- is keyed by FARMLAND id (the server finds the Field by `field.farmland.id`, see
-- SoilFertilityManager:seedGRLEFromFieldData and SoilFertilitySystem:_fsFieldFor), but the three
-- client paths (the batch sync, the single field update and the NetworkSync bridge)
-- handed `g_fieldManager.fields[farmlandId]` to writeFieldToLayers. fields is an array
-- in the map's own order, so on a map whose array index differs from the farmland id
-- the client painted another field's polygon.
--
-- THE ENTRY-POINT BAR IS EVERY ROW: each row delivers a real event through
-- writeStream -> readStream (which runs), or calls the bridge's real _onReadState on a
-- real serialized payload. The layer system is a recorder that keeps the Field it was
-- given, the one thing the production painter reads.
--
--!env: modenv
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/OrganicCertification.lua, src/ResistanceBands.lua, src/utils/SoilUtils.lua, src/network/NetworkEvents.lua, src/integrations/SoilNetworkSyncBridge.lua, src/PlannedCrop.lua

SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.error = function() end

local CONN = { getIsServer = function() return true end }   -- a pure client's server connection

local function sampleField(nitrogen)
    return {
        fieldArea = 3.5, nitrogen = nitrogen or 55, phosphorus = 40, potassium = 30,
        organicMatter = 4.2, pH = 6.4,
        lastCrop = "wheat", lastCrop2 = "barley", lastCrop3 = "canola",
        rotationBonusDaysLeft = 3, lastHarvest = 12, fertilizerApplied = 220,
        weedPressure = 5, herbicideDaysLeft = 2, pestPressure = 3, insecticideDaysLeft = 1,
        diseasePressure = 17, fungicideDaysLeft = 4, dryDayCount = 6, burnDaysLeft = 2,
        coverageFraction = 0.5, compaction = 11, amendBurnPenalty = 0.42,
        nutrientBuffer = { [12] = 4.5, [3] = 1.25 },
        activeDisease = "septoria", diseaseDiscovered = true, fieldEverScouted = true,
        organic = { state = SoilConstants.ORGANIC.STATE_CONVENTIONAL, startDay = 0, certifiedDay = 0, breaches = 0 },
        resistance = { ["3"] = 10, ["M2"] = 3.5 },
        zoneData = {},
    }
end

-- The map: an array of seven engine Fields in the map's own order. The array index and
-- the farmland id differ for every one of them, and fields[3], fields[7] and fields[5]
-- (the indexes the old code read for farmland 3, 7 and 5) belong to other farmlands.
--   index:    1  2  3  4  5  6  7
--   farmland: 9  3  7  1  2  4  5
local FARMLAND_AT_INDEX = { 9, 3, 7, 1, 2, 4, 5 }
local function world(opts)
    opts = opts or {}
    local fields = {}
    for i, fid in ipairs(FARMLAND_AT_INDEX) do
        fields[i] = { name = "idx" .. i, farmland = { id = fid }, polygonPoints = { i * 10, i * 10 + 1, i * 10 + 2 } }
    end
    if opts.holes then fields[2] = nil; fields[5] = nil end   -- a map whose table has gaps
    g_fieldManager = { fields = fields }
    local painted = {}
    local layerSystem = { available = true,
        writeFieldToLayers = function(_, fieldId, _, fsField) painted[#painted + 1] = { id = fieldId, field = fsField } end }
    local soilSystem = { fieldData = {}, activeFieldIds = {}, layerSystem = layerSystem,
        _addToActiveSet = function(self, id) self.activeFieldIds[id] = true end }
    local minimap = { dirty = 0, markDirty = function(self) self.dirty = self.dirty + 1 end }
    g_SoilFertilityManager = { soilSystem = soilSystem, soilMinimapLayer = minimap,
        soilMapOverlay = { requestRefresh = function() end },
        settings = { debugMode = false }, settingsUI = { refreshUI = function() end } }
    g_farmlandManager = nil
    g_server = nil
    return painted
end

local function deliver(event, class)
    local s = _sfMockStream()
    event:writeStream(s, CONN)
    local dst = class.emptyNew()
    dst:readStream(s, CONN)
    return dst
end
local function painted(list)
    local out = {}
    for _, p in ipairs(list) do out[#out + 1] = p.id .. ">" .. (p.field and p.field.name or "nil") end
    table.sort(out)
    return table.concat(out, ",")
end

-- A. The shared lookup, on its own.
do
    world()
    T.eq("A1 farmland 3 is the Field at array index 2", SoilUtils.getFieldByFarmlandId(3).name, "idx2")
    T.eq("A2 farmland 7 is the Field at array index 3", SoilUtils.getFieldByFarmlandId(7).name, "idx3")
    T.eq("A3 farmland 5 is the Field at array index 7", SoilUtils.getFieldByFarmlandId(5).name, "idx7")
    T.eq("A4 a farmland with no Field is nil, never the Field at that array index (index 6 exists)",
        SoilUtils.getFieldByFarmlandId(6), nil)
    T.eq("A5 a nil id is nil", SoilUtils.getFieldByFarmlandId(nil), nil)
    world({ holes = true })
    T.eq("A6 a fields table with gaps still finds farmland 7 (index 3)", SoilUtils.getFieldByFarmlandId(7).name, "idx3")
    T.eq("A7 and a farmland whose Field is gone is nil", SoilUtils.getFieldByFarmlandId(3), nil)
    g_fieldManager = nil
    T.eq("A8 no field manager is nil", SoilUtils.getFieldByFarmlandId(3), nil)
    g_fieldManager = {}
    T.eq("A9 a field manager with no fields table is nil", SoilUtils.getFieldByFarmlandId(3), nil)
    g_fieldManager = { fields = { { farmland = nil }, { farmland = { id = 4 } } } }
    local okA10, gotA10 = pcall(SoilUtils.getFieldByFarmlandId, 99)
    T.eq("A10 a Field with no farmland is skipped, not an error, whatever the walk order", tostring(okA10) .. "/" .. tostring(gotA10), "true/nil")
    T.eq("A11 and the Field after it is still found", SoilUtils.getFieldByFarmlandId(4) == g_fieldManager.fields[2], true)
end

-- B. SoilFieldBatchSyncEvent (the join sync) seeds the layers from the right Fields.
do
    local p = world()
    deliver(SoilFieldBatchSyncEvent.new({ [3] = sampleField(60), [7] = sampleField(61), [5] = sampleField(62) }, true), SoilFieldBatchSyncEvent)
    T.eq("B1 the batch paints farmland 3, 7 and 5 with their own Fields", painted(p), "3>idx2,5>idx7,7>idx3")
    T.eq("B2 the minimap is marked dirty once", g_SoilFertilityManager.soilMinimapLayer.dirty, 1)
    p = world()
    deliver(SoilFieldBatchSyncEvent.new({ [6] = sampleField(60) }, true), SoilFieldBatchSyncEvent)
    T.eq("B3 a farmland with no Field is handed no Field (not the one at index 6)", painted(p), "6>nil")
end

-- C. SoilFieldUpdateEvent (the routine delta) paints the right Field.
do
    local p = world()
    deliver(SoilFieldUpdateEvent.new(3, sampleField(70)), SoilFieldUpdateEvent)
    T.eq("C1 an update for farmland 3 paints the Field at index 2", painted(p), "3>idx2")
    p = world()
    deliver(SoilFieldUpdateEvent.new(5, sampleField(71)), SoilFieldUpdateEvent)
    T.eq("C2 an update for farmland 5 paints the Field at index 7", painted(p), "5>idx7")
    p = world()
    deliver(SoilFieldUpdateEvent.new(6, sampleField(72)), SoilFieldUpdateEvent)
    T.eq("C3 an update for a farmland with no Field paints no Field", painted(p), "6>nil")
    g_server = {}
    p = world(); g_server = {}
    deliver(SoilFieldUpdateEvent.new(3, sampleField(73)), SoilFieldUpdateEvent)
    T.eq("C4 a host (g_server set) paints nothing from the event, as before", #p, 0)
end

-- D. The NetworkSync bridge applies a whole field map the same way.
do
    local p = world()
    local B = SoilNetworkSyncBridge
    B._onReadState(B.serializeFields({ [3] = sampleField(80), [7] = sampleField(81), [5] = sampleField(82) }))
    T.eq("D1 the bridge paints farmland 3, 7 and 5 with their own Fields", painted(p), "3>idx2,5>idx7,7>idx3")
    T.eq("D2 the field data landed", g_SoilFertilityManager.soilSystem.fieldData[7].nitrogen, 81)
    p = world()
    B._onReadState(B.serializeFields({ [6] = sampleField(80) }))
    T.eq("D3 a farmland with no Field is handed no Field", painted(p), "6>nil")
    g_server = {}
    p = world(); g_server = {}
    B._onReadState(B.serializeFields({ [3] = sampleField(80) }))
    T.eq("D4 a listen host paints nothing from the bridge, as before", #p, 0)
end
