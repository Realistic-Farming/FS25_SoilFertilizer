-- sf1275_zone_packed_test.lua - Zone cells packed as one string per field in the
-- ledger block (#1275). Proves the packed write round-trips through the real
-- getSoilStateTable / applySoilStateTable pair, the old zoneData shape still
-- reads, and a broken packed string marks the field so its cells are filled
-- from soilData.xml instead of field averages.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua

local function newSys(fields)
  return setmetatable({
    fieldData = fields or {},
    lastUpdateDay = 0,
    herbicideAppliedDay = {},
    insecticideAppliedDay = {},
    fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
end

local function srcField()
  return {
    fieldArea = 2.0, nitrogen = 50, phosphorus = 40, potassium = 30,
    organicMatter = 4.0, pH = 6.4, coverageFraction = 0, compaction = 0,
    zoneData = {
      ["3_4"] = { N = 50.12345678901234, P = 35, K = 25, pH = 6.2, OM = 4.0,
                  weedPressure = 1, pestPressure = 2, diseasePressure = 3, compaction = 12 },
      ["3_5"] = { N = 48, P = 33, K = 24, pH = 6.1, OM = 3.9,
                  weedPressure = 0, pestPressure = 0, diseasePressure = 0, compaction = 8 },
    },
  }
end

-- Packed write: one string, no zoneData table, exact number round-trip.
do
  local src = newSys({ [7] = srcField() })
  local snap = src:getSoilStateTable()
  local e = snap.fields[7]
  T.ok("packed: zonePacked string written", type(e.zonePacked) == "string")
  T.ok("packed: no zoneData table written", e.zoneData == nil)
  T.ok("packed: header carries the cell count", e.zonePacked:sub(1, 6) == "ZP1|2;")

  local dst = newSys()
  dst:applySoilStateTable(snap)
  local b = dst.fieldData[7]
  T.ok("packed: cell 3_4 restored", b.zoneData["3_4"] ~= nil)
  T.near("packed: 3_4 N exact at %.17g", b.zoneData["3_4"].N, 50.12345678901234, 1e-12)
  T.near("packed: 3_4 pH", b.zoneData["3_4"].pH, 6.2)
  T.near("packed: 3_4 diseasePressure", b.zoneData["3_4"].diseasePressure, 3)
  T.near("packed: 3_4 compaction", b.zoneData["3_4"].compaction, 12)
  T.near("packed: 3_5 OM", b.zoneData["3_5"].OM, 3.9)
  T.ok("packed: no fallback mark on a good string", next(dst._zoneFallbackFields) == nil)
end

-- The old zoneData shape still reads (every snapshot written before #1275).
do
  local dst = newSys()
  dst:applySoilStateTable({ lastUpdateDay = 5, fields = { [9] = {
    fieldArea = 1.0, nitrogen = 40, phosphorus = 30, potassium = 20,
    organicMatter = 3.0, pH = 6.0, coverageFraction = 0,
    zoneData = { ["1_1"] = { N = 44, P = 22, K = 11, pH = 6.6, OM = 2.5,
                             weedPressure = 4, pestPressure = 5, diseasePressure = 6, compaction = 7 } },
  } } })
  local b = dst.fieldData[9]
  T.ok("old shape: cell restored", b.zoneData["1_1"] ~= nil)
  T.near("old shape: N", b.zoneData["1_1"].N, 44)
  T.near("old shape: compaction", b.zoneData["1_1"].compaction, 7)
  T.ok("old shape: no fallback mark", next(dst._zoneFallbackFields) == nil)
end

-- A broken packed string marks the field, and the soilData.xml fill replaces
-- its cells (never field averages).
do
  local dst = newSys()
  dst:applySoilStateTable({ lastUpdateDay = 5, fields = { [11] = {
    fieldArea = 1.0, nitrogen = 40, phosphorus = 30, potassium = 20,
    organicMatter = 3.0, pH = 6.0, coverageFraction = 0,
    zonePacked = "ZP1|2;3_4,50,35;",
  } } })
  local b = dst.fieldData[11]
  T.ok("broken pack: field marked for the fill", dst._zoneFallbackFields[11] == true)
  T.ok("broken pack: no cells invented", next(b.zoneData) == nil)

  local fk = "soilData.field(0)"
  local fakeXml = {
    [fk .. "#id"] = 11,
    [fk .. ".zone(0)#key"] = "3_4",
    [fk .. ".zone(0)#N"] = 51, [fk .. ".zone(0)#P"] = 36, [fk .. ".zone(0)#K"] = 26,
    [fk .. ".zone(0)#pH"] = 6.3, [fk .. ".zone(0)#OM"] = 4.1,
    [fk .. ".zone(0)#WP"] = 1, [fk .. ".zone(0)#PP"] = 2,
    [fk .. ".zone(0)#DP"] = 3, [fk .. ".zone(0)#CP"] = 13,
  }
  local filled = dst:fillMarkedZoneDataFromXML(fakeXml, "soilData")
  T.eq("broken pack: one field filled from soilData.xml", filled, 1)
  T.near("broken pack: filled cell N from the safety copy", b.zoneData["3_4"].N, 51)
  T.near("broken pack: filled cell compaction from the safety copy", b.zoneData["3_4"].compaction, 13)
  T.ok("broken pack: mark cleared after the fill", dst._zoneFallbackFields[11] == nil)
end

-- A wrong header count is also a broken string, not a partial read.
do
  local dst = newSys()
  dst:applySoilStateTable({ lastUpdateDay = 5, fields = { [12] = {
    fieldArea = 1.0, nitrogen = 40, phosphorus = 30, potassium = 20,
    organicMatter = 3.0, pH = 6.0, coverageFraction = 0,
    zonePacked = "ZP1|5;3_4,50,35,25,6.2,4,1,2,3,12;",
  } } })
  T.ok("count mismatch: field marked", dst._zoneFallbackFields[12] == true)
  T.ok("count mismatch: no partial cells kept", next(dst.fieldData[12].zoneData) == nil)
end

-- Non-finite numbers are stored as 0 on pack, the ledger rule.
do
  local f = srcField()
  f.zoneData["3_4"].N = math.huge
  f.zoneData["3_4"].P = 0 / 0
  local src = newSys({ [7] = f })
  local dst = newSys()
  dst:applySoilStateTable(src:getSoilStateTable())
  T.near("non-finite: N stored as 0", dst.fieldData[7].zoneData["3_4"].N, 0)
  T.near("non-finite: P stored as 0", dst.fieldData[7].zoneData["3_4"].P, 0)
  T.ok("non-finite: no fallback mark", next(dst._zoneFallbackFields) == nil)
end
