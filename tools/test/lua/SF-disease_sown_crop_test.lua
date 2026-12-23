-- SF-disease_sown_crop_test.lua:
-- the named disease must come from the crop IN the field, not last year's harvest.
--   The three selectDisease callers passed field.lastCrop. sownCrop is set at sowing
--   and cleared at harvest, so a wheat field after soybean rolled a soybean disease.
--   The fix passes `field.sownCrop or field.lastCrop` (getFieldInfo's fallback when it
--   detects no live crop). Driven through the real _updateActiveDisease (daily onset),
--   applyNamedFungicide (preventative target) and debugSetDisease (test command).
--   The hybrid door (HybridStrains.strainForPair) and the scout report label follow the
--   same rule.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/DiseaseSystem.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

local REG = SoilConstants.DISEASE_REGISTRY
SoilLogger.debug = function() end

-- Spy on the crop each caller asks about; keep the real selection.
local realSelect = SoilDiseaseSystem.selectDisease
local asked = {}
SoilDiseaseSystem.selectDisease = function(cropName, ...)
  asked[#asked + 1] = cropName == nil and "<nil>" or cropName
  return realSelect(cropName, ...)
end
local function lastAsked() return asked[#asked] end

local function inList(id, list)
  for _, v in ipairs(list or {}) do if v == id then return true end end
  return false
end

-- Wheat and soybean share no disease, so a pick names the crop it came from.
do
  local shared = false
  for _, d in ipairs(REG.wheat) do if inList(d, REG.soybean) then shared = true end end
  T.ok("P0 wheat and soybean have no shared disease (the test can tell them apart)", not shared)
end

local function newField(extra)
  local f = { fieldArea = 1.0, resistance = {}, diseasePressure = 50, nutrientBuffer = {},
              nitrogen = 50, phosphorus = 40, potassium = 45, pH = 6.5, organicMatter = 3 }
  for k, v in pairs(extra or {}) do f[k] = v end
  return f
end

local function newSys(field)
  local s = setmetatable({
    fieldData = { [1] = field },
    settings  = { diseasePressure = true, showNotifications = false },
    fungicideAppliedDay = {},
    herbicideAppliedDay = {}, insecticideAppliedDay = {}, lastUpdateDay = 0,
  }, { __index = SoilFertilitySystem })
  s.getOrCreateField = function(self, id) return self.fieldData[id] end
  s._diseaseClimateNow = function() return false, false end
  s._currentSeason = function() return 2 end
  s._currentDay = function() return 100 end
  s._getFieldGrowthFraction = function() return 0.5 end
  return s
end

-- The three doors. Each returns the disease it picked.
local DOORS = {
  { name = "daily onset (_updateActiveDisease)", run = function(s, f, day)
      f.activeDisease = nil
      s:_updateActiveDisease(1, f, 2, false, day)
      return f.activeDisease
    end },
  { name = "preventative treatment (applyNamedFungicide)", run = function(s, f, day)
      f.activeDisease = nil
      s._currentDay = function() return day end
      local ok, _, info = s:applyNamedFungicide(1, "PROTHIOCONAZOLE", { charge = false })
      return ok and info and info.disease or nil
    end },
  { name = "test command (debugSetDisease)", run = function(s, f, day)
      s._currentDay = function() return day end
      s:debugSetDisease(1, 60, nil)
      return f.activeDisease
    end },
}

-- ── A. wheat in the ground after a soybean harvest: a wheat disease, every door ──
for _, door in ipairs(DOORS) do
  local f = newField({ sownCrop = "WHEAT", lastCrop = "SOYBEAN" })
  local s = newSys(f)
  local allWheat, n, crop = true, 0, nil
  for day = 1, 40 do
    local id = door.run(s, f, day)
    if id ~= nil then
      n = n + 1
      if not inList(id, REG.wheat) then allWheat = false end
    end
    crop = lastAsked()
  end
  T.ok("A0 " .. door.name .. ": it picked a disease (not vacuous)", n > 0)
  T.eq("A1 " .. door.name .. ": it asks about the sown crop", crop, "WHEAT")
  T.ok("A2 " .. door.name .. ": every pick is a wheat disease, never a soybean one", allWheat)
end

-- ── B. nothing sown (after harvest, before sowing): falls back to the last crop ──
for _, door in ipairs(DOORS) do
  local f = newField({ sownCrop = nil, lastCrop = "SOYBEAN" })
  local s = newSys(f)
  door.run(s, f, 7)
  T.eq("B1 " .. door.name .. ": no sown crop -> last crop", lastAsked(), "SOYBEAN")
end

-- ── C. no crop at all: still picks from the default list, no error ──
for _, door in ipairs(DOORS) do
  local f = newField({ sownCrop = nil, lastCrop = nil })
  local s = newSys(f)
  local ok, id = pcall(door.run, s, f, 7)
  T.ok("C1 " .. door.name .. ": no crop at all does not raise", ok)
  T.eq("C2 " .. door.name .. ": no crop at all asks with nil", lastAsked(), "<nil>")
  T.ok("C3 " .. door.name .. ": it picks a disease from the default list",
       id ~= nil and inList(id, SoilConstants.DISEASE_REGISTRY_DEFAULT), tostring(id))
end

-- ── D. an unknown sown crop uses the default list (not last year's crop), every door ──
for _, door in ipairs(DOORS) do
  local f = newField({ sownCrop = "MYMODCROP", lastCrop = "SOYBEAN" })
  local s = newSys(f)
  local id = door.run(s, f, 3)
  T.eq("D1 " .. door.name .. ": unknown sown crop: it asks about the sown crop", lastAsked(), "MYMODCROP")
  T.ok("D2 " .. door.name .. ": unknown sown crop: the pick is from the default list, not soybean",
       id ~= nil and inList(id, SoilConstants.DISEASE_REGISTRY_DEFAULT) and not inList(id, REG.soybean), tostring(id))
end

-- ── E. the real XML save and load (saveToXMLFile / loadFromXMLFile, the prelude's
--    in-memory XML): the sown crop survives a reload and drives the pick; an empty
--    saved sownCrop ("") loads as nil and falls back to the last crop ──
local XKEY = "soilData"
-- The prelude's in-memory XML has no bool pair; add it the way other save tests do.
getXMLBool = getXMLBool or function(handle, key) if handle then return handle[key] end end
setXMLBool = setXMLBool or function(handle, key, value) if handle then handle[key] = value end end
local function reloaded(field)
  local out = {}
  local s = newSys(field)
  local okSave, errSave = pcall(SoilFertilitySystem.saveToXMLFile, s, out, XKEY)
  local t = newSys(nil)
  t.fieldData = {}
  local okLoad, errLoad = pcall(SoilFertilitySystem.loadFromXMLFile, t, out, XKEY)
  return out, t, okSave, okLoad, tostring(errSave) .. " / " .. tostring(errLoad)
end
local function savedSownCrop(out)
  for k, v in pairs(out) do
    if type(k) == "string" and k:find("#sownCrop$") then return v end
  end
  return nil
end
do
  local out, t, okSave, okLoad, err = reloaded(newField({ sownCrop = "WHEAT", lastCrop = "SOYBEAN" }))
  T.ok("E0 the real XML save and load ran (" .. err .. ")", okSave and okLoad)
  T.eq("E1 the save writes the sown crop", savedSownCrop(out), "WHEAT")
  local g = t.fieldData[1]
  T.eq("E2 the load reads the sown crop back", g and g.sownCrop, "WHEAT")
  if g then DOORS[1].run(t, g, 9) end
  T.eq("E3 after the reload, the daily onset asks about the sown crop", lastAsked(), "WHEAT")

  local out2, t2 = reloaded(newField({ sownCrop = nil, lastCrop = "SOYBEAN" }))
  T.eq("E4 nothing sown: the save writes an empty sownCrop", savedSownCrop(out2), "")
  local h = t2.fieldData[1]
  T.ok("E5 an empty saved sownCrop loads as nil", h ~= nil and h.sownCrop == nil)
  if h then DOORS[1].run(t2, h, 9) end
  T.eq("E6 after the reload, the daily onset falls back to the last crop", lastAsked(), "SOYBEAN")
end

-- ── H. the hybrid door: a doubly-burned wheat field after soybean breeds the CEREAL complex ──
do
  local f = newField({ resistance = { ["3"] = 10, ["11"] = 10 }, sownCrop = "WHEAT", lastCrop = "SOYBEAN" })
  local s = newSys(f)
  s:_updateActiveDisease(1, f, 2, false, 100)
  T.ok("H0 the field bred a hybrid (not vacuous)", HybridStrains.isHybrid(f.activeDisease))
  T.eq("H1 hybrid on wheat after soybean is the cereal complex, not the pulse one",
       f.activeDisease, "resistant_complex_cereal")
  local g = newField({ resistance = { ["3"] = 10, ["11"] = 10 }, sownCrop = nil, lastCrop = "SOYBEAN" })
  newSys(g):_updateActiveDisease(1, g, 2, false, 100)
  T.eq("H2 hybrid with nothing sown falls back to the last crop (pulse)", g.activeDisease, "resistant_complex_pulse")
  T.eq("H3 a CD15 cell (lastCrop only) keeps its own crop",
       HybridStrains.strainForPair({ lastCrop = "wheat" }), "resistant_complex_cereal")
end

-- ── S. the scout report names the crop in the field, the crop the pick uses ──
do
  local f = newField({ sownCrop = "WHEAT", lastCrop = "SOYBEAN", activeDisease = "septoria_tritici",
                       diseaseDiscovered = true })
  local s = newSys(f)
  T.eq("S1 scouted report: crop is the sown crop", (s:getScoutReport(1) or {}).crop, "WHEAT")
  f.diseaseDiscovered = false
  T.eq("S2 unscouted report: crop is the sown crop", (s:getScoutReport(1) or {}).crop, "WHEAT")
  local _, info = s:debugSetDisease(1, 60, nil)
  T.eq("S3 debugSetDisease reports the sown crop", info and info.crop, "WHEAT")
  f.sownCrop = nil
  T.eq("S4 nothing sown: the report falls back to the last crop", (s:getScoutReport(1) or {}).crop, "SOYBEAN")
end

SoilDiseaseSystem.selectDisease = realSelect
