-- SF-1275-zone_ledger_path_test.lua - #1275: the whole ledger path, started from the entry points
-- production uses. Soil's real SoilStateLedgerBridge registers with a fake ledger, the real zone
-- cells are created by the real _prePopulateZoneData (real key shapes, negative grid values
-- included), the real captured serialize runs, the block goes through a model of
-- StateLedgerXML._writeTable and _readTable (one element per key, numbers as %.17g text,
-- non-finite as 0, number keys come back as numbers), the real deserialize runs, and the real
-- loadSoilData applies it. Only the XML text model, the file system and the field polygon
-- (g_fieldManager) are modelled.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/integrations/SoilStateLedgerBridge.lua, src/SoilFertilityManager.lua

-- ---- the StateLedgerXML model ---------------------------------------------------------------
local function writeModel(tbl)
  local map, entries = {}, 0
  local function w(base, t)
    local idx = 0
    for k, v in pairs(t) do
      local kt, vt = type(k), type(v)
      if (kt == "string" or kt == "number") and (vt == "string" or vt == "number" or vt == "boolean" or vt == "table") then
        local p = string.format("%s.e(%d)", base, idx)
        map[p .. "#k"] = tostring(k)
        map[p .. "#kt"] = (kt == "number") and "n" or "s"
        entries = entries + 1
        if vt == "table" then
          map[p .. "#t"] = "table"
          w(p, v)
        elseif vt == "number" then
          map[p .. "#t"] = "num"
          map[p .. "#v"] = (v ~= v or v == math.huge or v == -math.huge) and "0" or string.format("%.17g", v)
        elseif vt == "boolean" then
          map[p .. "#t"] = "bool"; map[p .. "#v"] = v
        else
          map[p .. "#t"] = "str"; map[p .. "#v"] = v
        end
        idx = idx + 1
      end
    end
    map[base .. "#n"] = idx
  end
  w("module", tbl)
  return map, entries
end

local function readModel(map, base)
  local result = {}
  local n = map[base .. "#n"] or 0
  for i = 0, n - 1 do
    local p = string.format("%s.e(%d)", base, i)
    local kStr, kt, t = map[p .. "#k"], map[p .. "#kt"], map[p .. "#t"]
    if kStr ~= nil and (t == "num" or t == "str" or t == "bool" or t == "table") then
      local key = (kt == "n") and tonumber(kStr) or kStr
      if key ~= nil then
        local value
        if t == "table" then value = readModel(map, p)
        elseif t == "num" then value = tonumber(map[p .. "#v"]) or 0
        elseif t == "bool" then value = map[p .. "#v"] or false
        else value = map[p .. "#v"] or "" end
        result[key] = value
      end
    end
  end
  return result
end

-- ---- a fake ledger: registration, one delivery, a durable snapshot --------------------------
local master = nil   -- the "file": the XML model of the block
local function newLedger()
  local L = { hooks = {} }
  function L:registerModule(name, hooks)
    self.hooks[name] = hooks
    if self.parsed ~= nil then hooks.deserialize(self.parsed) end
    return true
  end
  function L:parse()
    self.parsed = master ~= nil and readModel(master, "module") or nil
    for name, hooks in pairs(self.hooks) do
      hooks.deserialize(self.parsed ~= nil and self.parsed[name] or nil)
    end
  end
  function L:save()
    local all = {}
    for name, hooks in pairs(self.hooks) do all[name] = hooks.serialize() end
    local entries
    master, entries = writeModel(all)
    return entries
  end
  return L
end

-- ---- a real SoilFertilitySystem, cells made by the real _prePopulateZoneData -----------------
local function newSys()
  return setmetatable({
    fieldData = {}, lastUpdateDay = 0,
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {},
  }, { __index = SoilFertilitySystem })
end

local FIELDS = 10
local corners = {}          -- node id -> { x, z }
local polys = {}            -- field list handed to g_fieldManager
for fid = 1, FIELDS do
  -- A 200 m square: 20 x 20 cells of 10 m. Fields sit on both sides of zero so the cell keys
  -- include negative grid values, the shape the key formula produces in production.
  local ox, oz = (fid - 5) * 250, (fid % 3 - 1) * 250
  local ids = {}
  for i, c in ipairs({ { 0, 0 }, { 200, 0 }, { 200, 200 }, { 0, 200 } }) do
    local node = fid * 10 + i
    corners[node] = { x = ox + c[1] - 100, z = oz + c[2] - 100 }
    ids[#ids + 1] = node
  end
  polys[#polys + 1] = { farmland = { id = fid }, polygonPoints = ids }
end

local oldFM, oldWT = g_fieldManager, getWorldTranslation
g_fieldManager = { fields = polys }
getWorldTranslation = function(node) local c = corners[node]; return c.x, 0, c.z end

local sys1 = newSys()
for fid = 1, FIELDS do
  sys1.fieldData[fid] = { fieldArea = 4.0, nitrogen = 40 + fid / 3, phosphorus = 30 + fid / 7, potassium = 25 + fid / 11,
                          organicMatter = 3.0 + fid / 13, pH = 6.0 + fid / 17, compaction = fid / 3,
                          weedPressure = 0.1 * fid, pestPressure = 0.2, diseasePressure = 0.3, zoneData = {} }
  sys1:_prePopulateZoneData(fid)
end
g_fieldManager, getWorldTranslation = oldFM, oldWT

-- Make every cell differ with awkward doubles, so a lossy writer cannot hide behind equal cells.
local totalCells, i = 0, 0
for fid, f in pairs(sys1.fieldData) do
  for key, cell in pairs(f.zoneData) do
    i = i + 1
    cell.N = cell.N + (i % 97) / 7
    cell.P = cell.P + 1 / (3 + i % 11)
    cell.K = cell.K + (i % 13) * 0.1
    cell.pH = cell.pH + (i % 5) / 9
    cell.OM = cell.OM + (i % 7) * 1e-3
    cell.compaction = cell.compaction + (i % 19) / 3
    totalCells = totalCells + 1
  end
end
T.ok("1275 path: the real pre-population made cells (" .. tostring(totalCells) .. ")", totalCells >= FIELDS * 300)
local sawNegative = false
for key in pairs(sys1.fieldData[1].zoneData) do if string.sub(key, 1, 1) == "-" then sawNegative = true end end
T.ok("1275 path: some production cell keys are negative", sawNegative)

-- ---- session 1: register the real bridge, save ----------------------------------------------
local mgr1 = setmetatable({ soilSystem = sys1, lastSeenVersion = "test" }, { __index = SoilFertilityManager })
local ledger1 = newLedger()
g_currentMission = { stateLedger = ledger1, missionInfo = { savegameDirectory = "disposable" } }
SoilStateLedgerBridge.register(mgr1)
local entries = ledger1:save()

local block = readModel(master, "module")["SoilFertilizer_Soil"]
local allPacked, anyOldShape = true, false
for fid, e in pairs(block.soil.fields) do
  if type(e.zonePacked) ~= "string" then allPacked = false end
  if e.zoneData ~= nil then anyOldShape = true end
end
T.ok("1275 path: every field of the written block carries zonePacked", allPacked)
T.ok("1275 path: no field of the written block carries a per-cell zoneData table", not anyOldShape)
-- Before this change the block was about ten elements per cell. 10 fields of about 400 cells.
T.ok("1275 path: the whole block writes under 3,000 elements (" .. tostring(entries) .. ")", entries < 3000)

-- ---- session 2: a new load of that file through the real load path ---------------------------
local sys2 = newSys()
local mgr2 = setmetatable({ soilSystem = sys2, lastSeenVersion = "" }, { __index = SoilFertilityManager })
local ledger2 = newLedger()
g_currentMission = { stateLedger = ledger2, missionInfo = { savegameDirectory = "disposable" } }
local oldFileExists = fileExists
fileExists = function() return false end      -- no soilData.xml safety copy in this model
SoilStateLedgerBridge.register(mgr2)
ledger2:parse()
local okLoad, errLoad = pcall(function() mgr2:loadSoilData() end)
fileExists = oldFileExists
T.ok("1275 path: loadSoilData on the ledger path does not throw (" .. tostring(errLoad) .. ")", okLoad)
T.ok("1275 path: nothing was left for the soilData.xml fallback", sys2._zoneXmlFallback == nil)

local function nine(c) return { c.N, c.P, c.K, c.pH, c.OM, c.weedPressure, c.pestPressure, c.diseasePressure, c.compaction } end
local exact, count1, count2 = true, 0, 0
for fid, f in pairs(sys1.fieldData) do
  local g = sys2.fieldData[fid]
  for key, cell in pairs(f.zoneData) do
    count1 = count1 + 1
    local other = g and g.zoneData[key]
    if other == nil then exact = false else
      local a, b = nine(cell), nine(other)
      for j = 1, 9 do if a[j] ~= b[j] then exact = false end end
    end
  end
  if g then for _ in pairs(g.zoneData) do count2 = count2 + 1 end end
end
T.eq("1275 path: the same number of cells came back", count2, count1)
T.ok("1275 path: every cell came back exactly, through the XML text model", exact)

-- ---- session 2 saves again with no field work: the block keeps its shape and size ------------
local entries2 = ledger2:save()
local block2 = readModel(master, "module")["SoilFertilizer_Soil"]
local sameCounts = true
for fid, e in pairs(block.soil.fields) do
  if block2.soil.fields[fid].zonePackedCount ~= e.zonePackedCount then sameCounts = false end
end
T.ok("1275 path: a second save keeps every field's cell count", sameCounts)
-- A loaded field gains one carry clock key (carryDecayDay) that has nothing to do with zone cells.
T.ok("1275 path: a second save adds no per-cell elements (" .. tostring(entries) .. " then " .. tostring(entries2) .. ")", entries2 - entries <= FIELDS)
