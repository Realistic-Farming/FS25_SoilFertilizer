-- stateledger_roundtrip_test.lua - StateLedger table serializer round-trip (#bedrock).
-- Proves getSoilStateTable() <-> applySoilStateTable() is lossless for every persisted
-- field, so the ledger save path equals the soilData.xml save path. g_farmlandManager and
-- SoilDiseaseSystem are absent here, so the finalizer skips the fieldArea refresh and the
-- disease-severity rebuild (both nil-guarded) - fieldArea therefore round-trips unchanged.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

local function newSys(fields)
  return setmetatable({
    fieldData = fields or {},
    lastUpdateDay = 0,
    herbicideAppliedDay = {},
    insecticideAppliedDay = {},
    fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
end

-- Full round-trip across every persisted kind (scalars, throttles, organic, zone cells).
do
  local src = newSys()
  src.lastUpdateDay = 42
  src.fieldData[7] = {
    fieldArea = 3.5, nitrogen = 55.0, phosphorus = 40.0, potassium = 30.0,
    organicMatter = 4.2, pH = 6.4,
    lastCrop = "wheat", lastCrop2 = "barley", lastCrop3 = "canola", sownCrop = "maize",
    rotationBonusDaysLeft = 3, lastHarvest = 12, fertilizerApplied = 220.0,
    weedPressure = 5.0, herbicideDaysLeft = 2, pestPressure = 3.0, insecticideDaysLeft = 1,
    diseasePressure = 17.0, fungicideDaysLeft = 4, activeDisease = "septoria",
    lastFungicide = "azoxystrobin", dryDayCount = 6, burnDaysLeft = 2,
    lastAlertSeason = 3, coverageFraction = 0.5, compaction = 0,
    amendBurnPenalty = 0.9,
    frozenYieldModifier = 0.87, frozenYieldFruitType = 5,
    organic = { state = "in_transition", startDay = 10, certifiedDay = 0, breaches = 1 },
    zoneData = {
      ["3_4"] = { N=50, P=35, K=25, pH=6.2, OM=4.0, weedPressure=1, pestPressure=2, diseasePressure=3, compaction=12 },
      ["3_5"] = { N=48, P=33, K=24, pH=6.1, OM=3.9, weedPressure=0, pestPressure=0, diseasePressure=0, compaction=8 },
    },
  }
  src.herbicideAppliedDay[7]   = 40
  src.insecticideAppliedDay[7] = 41
  src.fungicideAppliedDay[7]   = 39

  local snap = src:getSoilStateTable()

  local dst = newSys()
  local n = dst:applySoilStateTable(snap)
  local b = dst.fieldData[7]

  T.eq("roundtrip: field count", n, 1)
  T.eq("roundtrip: lastUpdateDay", dst.lastUpdateDay, 42)

  T.near("roundtrip: fieldArea", b.fieldArea, 3.5)
  T.near("roundtrip: nitrogen", b.nitrogen, 55.0)
  T.near("roundtrip: phosphorus", b.phosphorus, 40.0)
  T.near("roundtrip: potassium", b.potassium, 30.0)
  T.near("roundtrip: organicMatter", b.organicMatter, 4.2)
  T.near("roundtrip: pH", b.pH, 6.4)
  T.eq("roundtrip: lastCrop", b.lastCrop, "wheat")
  T.eq("roundtrip: lastCrop3", b.lastCrop3, "canola")
  T.eq("roundtrip: sownCrop", b.sownCrop, "maize")
  T.eq("roundtrip: rotationBonusDaysLeft", b.rotationBonusDaysLeft, 3)
  T.eq("roundtrip: lastHarvest", b.lastHarvest, 12)
  T.near("roundtrip: fertilizerApplied", b.fertilizerApplied, 220.0)
  T.near("roundtrip: diseasePressure", b.diseasePressure, 17.0)
  T.eq("roundtrip: activeDisease", b.activeDisease, "septoria")
  T.eq("roundtrip: lastFungicide", b.lastFungicide, "azoxystrobin")
  T.eq("roundtrip: dryDayCount", b.dryDayCount, 6)
  T.near("roundtrip: amendBurnPenalty", b.amendBurnPenalty, 0.9)
  T.near("roundtrip: frozenYieldModifier", b.frozenYieldModifier, 0.87)
  T.eq("roundtrip: frozenYieldFruitType", b.frozenYieldFruitType, 5)
  T.near("roundtrip: coverageFraction", b.coverageFraction, 0.5)
  T.eq("roundtrip: lastAlertSeason", b.lastAlertSeason, 3)

  T.eq("roundtrip: herbicideAppliedDay", dst.herbicideAppliedDay[7], 40)
  T.eq("roundtrip: insecticideAppliedDay", dst.insecticideAppliedDay[7], 41)
  T.eq("roundtrip: fungicideAppliedDay", dst.fungicideAppliedDay[7], 39)

  T.ok("roundtrip: organic present", b.organic ~= nil)
  T.eq("roundtrip: organic state", b.organic and b.organic.state, "in_transition")
  T.eq("roundtrip: organic breaches", b.organic and b.organic.breaches, 1)

  T.ok("roundtrip: zone cell 3_4 present", b.zoneData and b.zoneData["3_4"] ~= nil)
  T.near("roundtrip: zone 3_4 N", b.zoneData["3_4"].N, 50)
  T.near("roundtrip: zone 3_4 compaction", b.zoneData["3_4"].compaction, 12)

  -- CHANGED (SF-2m-compaction): compaction now lives on the 2 m value map; the saved
  -- field-average SCALAR (compactionSaved, round-tripped through e.compaction) wins over
  -- zoneData whenever it is present, even when it is exactly 0 - the same rule
  -- SF-2m-compaction_entry_test.lua's L3/L4c prove directly. The source field above sets
  -- compaction = 0 explicitly, so the old claim here ("compaction rebuilt from zoneData,
  -- so it ends up > 0 from the 12/8 cells") no longer holds: the round trip must carry
  -- the saved 0 through untouched, not rebuild a nonzero average from zoneData.
  T.eq("CHANGED (was 'compaction rebuilt from zoneData > 0'): the saved scalar (0) wins over zoneData", b.compaction, 0)
  T.near("roundtrip: compactionTotalCells is the 2 m pixel total (3.5 ha -> 8750 px)", b.compactionTotalCells, 8750, 1e-6)
  T.near("roundtrip: compactionSum = avg * pixel total (0)", b.compactionSum, 0, 1e-6)
  T.near("roundtrip: coveredAreaHa restored", b.coveredAreaHa, 0.5 * 3.5)
end

-- A field with a live freeze omitted (no frozen keys) must stay nil after round-trip.
do
  local src = newSys()
  src.fieldData[1] = { fieldArea = 1.0, nitrogen = 20, phosphorus = 20, potassium = 20,
                       organicMatter = 3.0, pH = 6.0, coverageFraction = 0 }
  local dst = newSys()
  dst:applySoilStateTable(src:getSoilStateTable())
  T.ok("roundtrip: no frozen yield stays nil", dst.fieldData[1].frozenYieldModifier == nil)
  T.ok("roundtrip: no organic stays nil", dst.fieldData[1].organic == nil)
end

-- Clamping: out-of-range values are pulled back into their valid domain on apply.
do
  local dst = newSys()
  dst:applySoilStateTable({ lastUpdateDay = 5, fields = {
    [2] = { nitrogen = 150, phosphorus = -10, potassium = 30, organicMatter = 99, pH = 3.0 },
  }})
  local b = dst.fieldData[2]
  T.near("clamp: nitrogen capped at 100", b.nitrogen, 100)
  T.near("clamp: phosphorus floored at 0", b.phosphorus, 0)
  T.near("clamp: organicMatter capped at 10", b.organicMatter, 10)
  T.near("clamp: pH floored at 5.0", b.pH, 5.0)
end

-- nil / non-table input degrades to zero fields (never crashes).
do
  local dst = newSys()
  T.eq("roundtrip: nil input = 0 fields", dst:applySoilStateTable(nil), 0)
end

-- ============================================================================
-- #1275 (R-149): a field's zone cells travel as ONE string (zonePacked), not as one
-- table entry per cell. Both shapes load for good; a string that cannot be trusted
-- marks the field so the manager reads its cells from soilData.xml.
-- ============================================================================

local function zoneSys(zoneByField)
  local s = newSys()
  for fieldId, zd in pairs(zoneByField) do
    s.fieldData[fieldId] = { fieldArea = 2.0, nitrogen = 50, phosphorus = 40, potassium = 30,
                             organicMatter = 3.0, pH = 6.5, compaction = 0, zoneData = zd }
  end
  return s
end

-- The ledger writes every key of a table as one XML element, recursively (StateLedgerXML
-- _writeTable, one element per key). This counts those elements for a block.
local function elementCount(v)
  if type(v) ~= "table" then return 0 end
  local n = 0
  for _, child in pairs(v) do n = n + 1 + elementCount(child) end
  return n
end

local function sameCell(a, b)
  return a ~= nil and b ~= nil
    and a.N == b.N and a.P == b.P and a.K == b.K and a.pH == b.pH and a.OM == b.OM
    and a.weedPressure == b.weedPressure and a.pestPressure == b.pestPressure
    and a.diseasePressure == b.diseasePressure and a.compaction == b.compaction
end

-- The new block shape: one string, a count, a format number, and no zoneData table.
do
  local src = zoneSys({ [7] = {
    ["3_4"] = { N = 50, P = 35, K = 25, pH = 6.2, OM = 4.0, weedPressure = 1, pestPressure = 2, diseasePressure = 3, compaction = 12 },
    ["3_5"] = { N = 48, P = 33, K = 24, pH = 6.1, OM = 3.9, weedPressure = 0, pestPressure = 0, diseasePressure = 0, compaction = 8 },
  } })
  local e = src:getSoilStateTable().fields[7]
  T.ok("1275: the block carries zonePacked as a string", type(e.zonePacked) == "string")
  T.eq("1275: the block carries the cell count", e.zonePackedCount, 2)
  T.eq("1275: the block carries the format number", e.zonePackedFormat, 1)
  T.ok("1275: the block no longer carries a zoneData table", e.zoneData == nil)
end

-- Exact round trip: not within a tolerance. Awkward doubles, a default pH, a nan and two infinities.
do
  local third = 1 / 3
  local src = zoneSys({ [4] = {
    ["a"] = { N = 0.1, P = third, K = 123456.789012345, pH = 6.123456789012345, OM = 1e-9,
              weedPressure = 2 ^ 52 + 1, pestPressure = 0.3, diseasePressure = -0.0, compaction = 99.99999999999999 },
    ["b"] = { N = 0 / 0, P = math.huge, K = -math.huge, pH = 6.0, OM = 0,
              weedPressure = 0, pestPressure = 0, diseasePressure = 0, compaction = 0 },
    ["c"] = {},
  } })
  local snap = src:getSoilStateTable()
  local dst = newSys()
  dst:applySoilStateTable(snap)
  local z = dst.fieldData[4].zoneData
  T.ok("1275: awkward doubles round trip exactly", sameCell(z["a"], src.fieldData[4].zoneData["a"]))
  T.eq("1275: a nan is stored as 0", z["b"].N, 0)
  T.eq("1275: +inf is stored as 0", z["b"].P, 0)
  T.eq("1275: -inf is stored as 0", z["b"].K, 0)
  T.eq("1275: a cell with no values reads the old defaults (pH 6.0)", z["c"].pH, 6.0)
  T.eq("1275: a cell with no values reads 0 for N", z["c"].N, 0)
  T.eq("1275: all three cells came back", (function() local n = 0; for _ in pairs(z) do n = n + 1 end; return n end)(), 3)
end

-- A block written before this change (a zoneData table, no zonePacked) loads to the same state.
do
  local dst = newSys()
  dst:applySoilStateTable({ lastUpdateDay = 5, fields = { [3] = {
    fieldArea = 1.0,
    zoneData = { ["x"] = { N = 11, P = 12, K = 13, pH = 6.6, OM = 2.5, weedPressure = 4, pestPressure = 5, diseasePressure = 6, compaction = 7 } },
  } } })
  local c = dst.fieldData[3].zoneData["x"]
  T.ok("1275: an old shape block loads its zone cells", c ~= nil and c.N == 11 and c.compaction == 7 and c.pH == 6.6)
  T.ok("1275: an old shape block marks no fallback", dst._zoneXmlFallback == nil)
end

-- A block with no zone cells at all (an older build, or an empty field) does not throw.
do
  local dst = newSys()
  local ok, err = pcall(function() dst:applySoilStateTable({ lastUpdateDay = 5, fields = { [9] = { fieldArea = 1.0 } } }) end)
  T.ok("1275: a block with no zoneData and no zonePacked loads (" .. tostring(err) .. ")", ok)
  T.ok("1275: that field has no zone cells", next(dst.fieldData[9].zoneData) == nil)
end

-- A string that cannot be trusted marks the field and loads no cells; the next field is untouched.
do
  local good = "k1,1,2,3,6,4,0,0,0,5;k2,1,2,3,6,4,0,0,0,5;"
  local cases = {
    { "truncated in a cell",   "k1,1,2,3,6,4,0,0,0,5;k2,1,2,3", 2, 1 },
    { "count too high",        good, 3, 1 },
    { "count too low",         good, 1, 1 },
    { "a value that is not a number", "k1,1,2,x,6,4,0,0,0,5;k2,1,2,3,6,4,0,0,0,5;", 2, 1 },
    { "a value that is infinite", "k1,1,2,1e999,6,4,0,0,0,5;k2,1,2,3,6,4,0,0,0,5;", 2, 1 },
    { "a cell key twice",      "k1,1,2,3,6,4,0,0,0,5;k1,1,2,3,6,4,0,0,0,5;", 2, 1 },
    { "an unknown format",     good, 2, 99 },
    { "a table where a string belongs", { "k1" }, 2, 1 },
    { "no count",              good, nil, 1 },
  }
  for _, c in ipairs(cases) do
    local dst = newSys()
    local ok, err = pcall(function()
      dst:applySoilStateTable({ lastUpdateDay = 5, fields = {
        [1] = { fieldArea = 1.0, zonePacked = c[2], zonePackedCount = c[3], zonePackedFormat = c[4] },
        [2] = { fieldArea = 1.0, zonePacked = good, zonePackedCount = 2, zonePackedFormat = 1 },
      } })
    end)
    T.ok("1275: " .. c[1] .. " does not throw (" .. tostring(err) .. ")", ok)
    T.ok("1275: " .. c[1] .. " marks the field for the soilData.xml fallback", ok and dst._zoneXmlFallback ~= nil and dst._zoneXmlFallback[1] ~= nil)
    T.ok("1275: " .. c[1] .. " loads none of that field's cells", ok and next(dst.fieldData[1].zoneData) == nil)
    T.ok("1275: " .. c[1] .. " leaves the other field's cells loaded", ok and dst.fieldData[2].zoneData["k2"] ~= nil)
    T.ok("1275: " .. c[1] .. " does not mark the good field", ok and dst._zoneXmlFallback ~= nil and dst._zoneXmlFallback[2] == nil)
  end
end

-- A cell key the string cannot carry keeps the old zoneData shape for that field only.
do
  local src = zoneSys({
    [1] = { ["1,2"] = { N = 1, P = 2, K = 3, pH = 6.1, OM = 1, weedPressure = 0, pestPressure = 0, diseasePressure = 0, compaction = 0 } },
    [2] = { ["a;b"] = { N = 4, P = 5, K = 6, pH = 6.2, OM = 2, weedPressure = 0, pestPressure = 0, diseasePressure = 0, compaction = 0 } },
    [3] = { ["fine"] = { N = 7, P = 8, K = 9, pH = 6.3, OM = 3, weedPressure = 0, pestPressure = 0, diseasePressure = 0, compaction = 0 } },
  })
  local snap = src:getSoilStateTable()
  T.ok("1275: a key with a comma keeps the old shape", snap.fields[1].zoneData ~= nil and snap.fields[1].zonePacked == nil)
  T.ok("1275: a key with a semicolon keeps the old shape", snap.fields[2].zoneData ~= nil and snap.fields[2].zonePacked == nil)
  T.ok("1275: a plain key is packed", snap.fields[3].zonePacked ~= nil and snap.fields[3].zoneData == nil)
  local dst = newSys()
  dst:applySoilStateTable(snap)
  T.ok("1275: the comma key round trips exactly", sameCell(dst.fieldData[1].zoneData["1,2"], src.fieldData[1].zoneData["1,2"]))
  T.ok("1275: the semicolon key round trips exactly", sameCell(dst.fieldData[2].zoneData["a;b"], src.fieldData[2].zoneData["a;b"]))
  T.ok("1275: the packed field round trips exactly", sameCell(dst.fieldData[3].zoneData["fine"], src.fieldData[3].zoneData["fine"]))
end

-- The size bound: a block with many zone cells has a few elements per field, not ten per cell.
do
  local byField = {}
  for fieldId = 1, 20 do
    local zd = {}
    for i = 1, 400 do
      zd[tostring(fieldId * 10000 + i)] = { N = 50 + i / 7, P = 35, K = 25, pH = 6.2, OM = 4.0,
        weedPressure = 1, pestPressure = 2, diseasePressure = 3, compaction = 12 }
    end
    byField[fieldId] = zd
  end
  local snap = zoneSys(byField):getSoilStateTable()
  local n = elementCount(snap)
  -- 20 fields of 400 cells: ten elements a cell was 80,000 elements before this change.
  T.ok("1275: 8,000 zone cells write under 1,500 elements (" .. tostring(n) .. ")", n < 1500)
  local dst = newSys()
  dst:applySoilStateTable(snap)
  local exact = true
  for fieldId, zd in pairs(byField) do
    for key, cell in pairs(zd) do
      if not sameCell(dst.fieldData[fieldId].zoneData[key], cell) then exact = false end
    end
  end
  T.ok("1275: all 8,000 cells round trip exactly", exact)
end

-- The XML reader the fallback uses reads one field's zone(j) cells into the table it is given.
do
  local h = {
    ["soilData.field(0)#id"] = 12,
    ["soilData.field(0).zone(0)#key"] = "5_6", ["soilData.field(0).zone(0)#N"] = 41, ["soilData.field(0).zone(0)#P"] = 22,
    ["soilData.field(0).zone(0)#K"] = 33, ["soilData.field(0).zone(0)#pH"] = 6.4, ["soilData.field(0).zone(0)#OM"] = 2.2,
    ["soilData.field(0).zone(0)#WP"] = 1, ["soilData.field(0).zone(0)#PP"] = 2, ["soilData.field(0).zone(0)#DP"] = 3,
    ["soilData.field(0).zone(0)#CP"] = 9,
    ["soilData.field(0).zone(1)#key"] = "5_7",
  }
  local sys = newSys()
  local into = {}
  local n = sys:_readZoneCellsXML(h, "soilData.field(0)", into)
  T.eq("1275: the XML zone reader returns the number of cells", n, 2)
  T.ok("1275: the XML zone reader reads every value", into["5_6"] ~= nil and into["5_6"].N == 41 and into["5_6"].compaction == 9 and into["5_6"].pH == 6.4)
  T.eq("1275: the XML zone reader gives a missing value its default", into["5_7"].pH, 6.0)
end

-- Review follow-up (#1275): a cut anywhere in the string is caught, inside the last number too,
-- and a cell must have exactly ten values.
do
  local src = zoneSys({ [5] = { ["7"] = { N = 12.345678901234567, P = 1, K = 2, pH = 6.5, OM = 3,
    weedPressure = 0, pestPressure = 0, diseasePressure = 0, compaction = 12.345678901234567 } } })
  local e = src:getSoilStateTable().fields[5]
  local full = e.zonePacked
  T.ok("1275: the packed string ends with the cell terminator", string.sub(full, -1) == ";")
  local missed = 0
  for keep = 1, #full - 1 do
    local dst = newSys()
    dst:applySoilStateTable({ lastUpdateDay = 1, fields = { [5] = { fieldArea = 1,
      zonePacked = string.sub(full, 1, keep), zonePackedCount = e.zonePackedCount, zonePackedFormat = 1 } } })
    if dst._zoneXmlFallback == nil or dst._zoneXmlFallback[5] == nil then missed = missed + 1 end
  end
  T.eq("1275: no proper prefix of the string is accepted, inside the last number or anywhere", missed, 0)
end

do
  local function marked(str)
    local dst = newSys()
    dst:applySoilStateTable({ lastUpdateDay = 1, fields = { [1] = { fieldArea = 1,
      zonePacked = str, zonePackedCount = 1, zonePackedFormat = 1 } } })
    return dst._zoneXmlFallback ~= nil and dst._zoneXmlFallback[1] ~= nil
  end
  T.ok("1275: a cell of exactly ten values is accepted", not marked("k1,1,2,3,6,4,0,0,0,5;"))
  T.ok("1275: a cell with eleven values is rejected", marked("k1,1,2,3,6,4,0,0,0,5,9;"))
  T.ok("1275: a cell with nine values is rejected", marked("k1,1,2,3,6,4,0,0,5;"))
end
