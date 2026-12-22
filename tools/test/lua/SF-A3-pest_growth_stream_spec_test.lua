-- SF-A3-pest_growth_stream_spec_test.lua: the season's pest damage percent and the
-- regional outlook band reach every client (spec SF-A3 pest growth, section 6;
-- acceptance G17).
--
-- The server computes the injury J; clients get the damage percent (min(L, k x J)) as
-- pestDamagePct and the outlook band as pestOutlook, after the pest fields of the three
-- field streams (full sync, batch sync, field update) and in the NetworkSync bridge.
-- J itself is not sent, so no peer can read a percent as J or J as a percent.
--
-- ENTRY-POINT BAR: the real writeStream / readStream of each event over the prelude's
-- typed mock stream (width, range, underflow and drain checked), the real bridge
-- serialize / deserialize, and the real getFieldInfo on a pure client.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/maps/SoilValueMaps.lua, src/OrganicCertification.lua, src/ResistanceBands.lua, src/config/SettingsSchema.lua, src/network/NetworkEvents.lua, src/integrations/SoilNetworkSyncBridge.lua, src/config/SoilBlends.lua, src/HybridStrains.lua, src/utils/DurationScaling.lua, src/settings/Settings.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/PlannedCrop.lua

local CONN = { getIsServer = function() return true end }

local function rt(name, src, class)
  local s = _sfMockStream()
  src:writeStream(s, CONN)
  local wrote = #s.q
  local dst = class.emptyNew()
  dst:readStream(s, CONN)
  T.eq(name .. ": no type mismatches", s.typeErrors, 0)
  T.eq(name .. ": no stream underflow", s.underflows, 0)
  T.eq(name .. ": no UIntN width mismatches", s.widthErrors, 0)
  T.eq(name .. ": no value exceeds its declared width", s.rangeErrors, 0)
  T.eq(name .. ": stream fully drained", s.r, wrote + 1)
  return dst
end

local function sampleField()
  return {
    fieldArea = 3.5, nitrogen = 55, phosphorus = 40, potassium = 30, organicMatter = 4.2, pH = 6.4,
    lastCrop = "wheat", lastCrop2 = "barley", lastCrop3 = "canola",
    rotationBonusDaysLeft = 3, lastHarvest = 12, fertilizerApplied = 220,
    weedPressure = 5, herbicideDaysLeft = 2, pestPressure = 33, insecticideDaysLeft = 1,
    diseasePressure = 17, fungicideDaysLeft = 4, dryDayCount = 6, burnDaysLeft = 2,
    coverageFraction = 0.5, compaction = 11, nutrientBuffer = {},
    -- the server's state: J 3 on wheat (k 1.4) is 4.2%
    pestInjury = 3, pestInjuryFruit = "wheat", pestDamagePct = 4.2, pestOutlook = 2,
  }
end

local function check(name, b)
  T.ok(name .. ": field present", b ~= nil)
  if b == nil then return end
  T.near(name .. ": NAMED pestDamagePct arrives", b.pestDamagePct, 4.2, 1e-5)
  T.eq(name .. ": NAMED pestOutlook arrives", b.pestOutlook, 2)
  T.eq(name .. ": the injury J is not on the wire", b.pestInjury, nil)
  T.near(name .. ": the pest pressure before it is intact", b.pestPressure, 33, 1e-5)
end

do
  local settings = {}
  for _, def in ipairs(SettingsSchema.definitions) do
    if def.type == "boolean" then settings[def.id] = true
    elseif def.type == "number" then settings[def.id] = def.default or 1 end
  end
  local d = rt("G17.1 fullSync", SoilFullSyncEvent.new(settings, { [7] = sampleField() }), SoilFullSyncEvent)
  check("G17.1 fullSync", d.fieldData[7])
end

do
  local d = rt("G17.2 batchSync", SoilFieldBatchSyncEvent.new({ [7] = sampleField() }, true), SoilFieldBatchSyncEvent)
  check("G17.2 batchSync", d.batchFields[7])
end

do
  local d = rt("G17.3 fieldUpdate", SoilFieldUpdateEvent.new(7, sampleField()), SoilFieldUpdateEvent)
  check("G17.3 fieldUpdate", d.field)
  -- the client's own readout: getFieldInfo on a pure client reads the server's percent
  g_server = nil
  local sys = setmetatable({ fieldData = { [7] = d.field }, settings = Settings.new({}) }, { __index = SoilFertilitySystem })
  local info = sys:getFieldInfo(7)
  T.near("G17.4 NAMED: the client's getFieldInfo shows the server's percent", info and info.pestDamage, 4.2, 1e-5)
  T.eq("G17.5 and the server's outlook band", info and info.pestOutlook, 2)
end

-- out-of-range values are clamped on read
do
  local f = sampleField(); f.pestOutlook = 7; f.pestDamagePct = 0 / 0
  local d = rt("G17.6 fieldUpdate clamp", SoilFieldUpdateEvent.new(7, f), SoilFieldUpdateEvent)
  T.eq("G17.6 a band above 2 is written clamped to 2", d.field.pestOutlook, 2)
  T.eq("G17.7 a NaN percent reads 0", d.field.pestDamagePct, 0)
end

-- the NetworkSync bridge
do
  local B = SoilNetworkSyncBridge
  local dst = B.deserializeFields(B.serializeFields({ [7] = sampleField() }))
  check("G17.8 bridge", dst[7])
end

T.summary()
