-- SF-field_event_session_tail_test.lua - the batch sync and the single-field update
-- events carry the per-pass coverage, the product, the geometric-owner flag and the
-- just-sown crop. Both events replace the client's field table wholesale, and the
-- client's field info reads these values: before this, a client got a table with none
-- of them, so the HUD Pass line was 0 and the crop name fell back to last year's crop.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/maps/SoilValueMaps.lua, src/OrganicCertification.lua, src/ResistanceBands.lua, src/config/SettingsSchema.lua, src/network/NetworkEvents.lua, src/PlannedCrop.lua

local CONN = { getIsServer = function() return true end }

local function rt(name, src, class)
  local s = _sfMockStream()
  src:writeStream(s, CONN)
  local wrote = #s.q
  local dst = class.emptyNew()
  dst:readStream(s, CONN)
  T.eq(name .. ": no type mismatches", s.typeErrors, 0)
  T.eq(name .. ": no stream underflow", s.underflows, 0)
  T.eq(name .. ": stream fully drained", s.r, wrote + 1)
  return dst
end

local function field(over)
  local f = {
    fieldArea = 3.5, nitrogen = 55, phosphorus = 40, potassium = 30,
    organicMatter = 4.2, pH = 6.4, lastCrop = "wheat",
    sessionCoverageFraction = 0.63, sessionLastProduct = "LIQUIDFERTILIZER",
    _geometricCoverageOwner = true, sownCrop = "barley",
    -- server-only flags: must NOT cross
    tilledSinceHarvest = true, noTillActive = true,
  }
  for k, v in pairs(over or {}) do f[k] = v end
  return f
end

local function check(name, b)
  T.ok(name .. ": field present", b ~= nil)
  if b == nil then return end
  T.near(name .. ": sessionCoverageFraction", b.sessionCoverageFraction, 0.63)
  T.eq(name .. ": sessionLastProduct", b.sessionLastProduct, "LIQUIDFERTILIZER")
  T.eq(name .. ": geometric owner flag", b._geometricCoverageOwner, true)
  T.eq(name .. ": sownCrop", b.sownCrop, "barley")
  T.eq(name .. ": lastCrop still arrives", b.lastCrop, "wheat")
  T.near(name .. ": nitrogen still arrives", b.nitrogen, 55)
end

-- batch event
do
  local d = rt("batch", SoilFieldBatchSyncEvent.new({ [7] = field(), [9] = field({ sownCrop = "canola" }) }, true), SoilFieldBatchSyncEvent)
  check("batch f7", d.batchFields[7])
  T.eq("batch f9: second field keeps its own sownCrop (stream stays aligned)", d.batchFields[9] and d.batchFields[9].sownCrop, "canola")
  T.ok("batch: tilledSinceHarvest stays off the wire", d.batchFields[7].tilledSinceHarvest == nil)
  T.ok("batch: noTillActive stays off the wire", d.batchFields[7].noTillActive == nil)
end

-- update event
do
  local d = rt("update", SoilFieldUpdateEvent.new(7, field()), SoilFieldUpdateEvent)
  check("update", d.field)
  T.ok("update: tilledSinceHarvest stays off the wire", d.field.tilledSinceHarvest == nil)
end

-- edge cases: nothing sown, no pass, no owner
for _, ev in ipairs({ "batch", "update" }) do
  local f = field()
  f.sessionCoverageFraction, f.sessionLastProduct, f._geometricCoverageOwner, f.sownCrop = nil, nil, nil, nil
  local b
  if ev == "batch" then b = rt(ev .. " empty", SoilFieldBatchSyncEvent.new({ [7] = f }, true), SoilFieldBatchSyncEvent).batchFields[7]
  else b = rt(ev .. " empty", SoilFieldUpdateEvent.new(7, f), SoilFieldUpdateEvent).field end
  T.eq(ev .. " empty: coverage reads 0", b.sessionCoverageFraction, 0)
  T.ok(ev .. " empty: no product", b.sessionLastProduct == nil)
  T.ok(ev .. " empty: no owner flag", b._geometricCoverageOwner == nil)
  T.ok(ev .. " empty: no sown crop (an empty string never hides lastCrop)", b.sownCrop == nil)
end

-- clamp: a hostile or corrupt fraction cannot leave 0..1
for _, v in ipairs({ 7.5, -3, 0/0 }) do
  local b = rt("clamp", SoilFieldUpdateEvent.new(7, field({ sessionCoverageFraction = v })), SoilFieldUpdateEvent).field
  T.ok("clamp " .. tostring(v) .. ": inside 0..1", b.sessionCoverageFraction >= 0 and b.sessionCoverageFraction <= 1)
end

-- the real run(): a client applies the event and its table carries the values
do
  g_SoilFertilityManager = { soilSystem = { fieldData = { [7] = { zoneData = {} } } }, settings = {} }
  local ev = rt("run", SoilFieldUpdateEvent.new(7, field()), SoilFieldUpdateEvent)
  local applied = g_SoilFertilityManager.soilSystem.fieldData[7]
  T.near("run: client table holds the pass coverage", applied and applied.sessionCoverageFraction, 0.63)
  T.eq("run: client table holds the sown crop", applied and applied.sownCrop, "barley")
  g_SoilFertilityManager = nil
end

-- a NaN fraction must read 0 (never full coverage): math.min(1, NaN) is 1, so only the guard saves it
do
  local b = rt("nan", SoilFieldUpdateEvent.new(7, field({ sessionCoverageFraction = 0/0 })), SoilFieldUpdateEvent).field
  T.eq("nan: reads 0", b.sessionCoverageFraction, 0)
end
