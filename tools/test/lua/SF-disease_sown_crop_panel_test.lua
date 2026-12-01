-- SF-disease_sown_crop_panel_test.lua: the admin Set Disease page lists the diseases of
-- the crop IN the field, the same crop that the "auto" pick uses
-- (SF-disease_sown_crop_test.lua). Before, the list came from field.lastCrop, so a
-- wheat field after soybean offered only soybean diseases.
--
-- Driven through the real SoilSettingsPanel:handleClick with the
-- admin_field_set_disease action, as the admin page button sends it.
--
--   P0  [reached] the click opens the Set Disease page for the field under the player
--   P1  wheat sown after soybean: every listed disease is a wheat disease
--   P2  wheat sown after soybean: no soybean disease is listed
--   P3  nothing sown: the list falls back to the last crop (soybean)
--   P4  an unknown sown crop: the list is the default list, not last year's crop
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SettingsSchema.lua, src/utils/SoilUtils.lua, src/utils/SoilL10n.lua, src/DiseaseSystem.lua, src/ui/SoilSettingsPanel.lua

local REG = SoilConstants.DISEASE_REGISTRY

local function inList(id, list)
  for _, v in ipairs(list or {}) do if v == id then return true end end
  return false
end

-- The player stands on farmland 7.
g_localPlayer = { rootNode = 1 }
function getWorldTranslation() return 10, 0, 20 end
g_fieldManager = { getFieldAtWorldPosition = function() return { farmland = { id = 7 } } end }

local function openSetDisease(field)
  g_SoilFertilityManager = { settingsGUI = {}, soilSystem = { fieldData = { [7] = field } } }
  local panel = SoilSettingsPanel.new({ enabled = true, allowsBypassTools = function() return true end })
  panel.isAdmin = function() return true end
  local ok, err = pcall(panel.handleClick, panel, "admin_action_admin_field_set_disease",
                        { actionId = "admin_field_set_disease" })
  return panel, ok, err
end

-- The listed diseases, without index 1 (the "auto" entry, "").
local function listed(panel)
  local out = {}
  for i, id in ipairs(panel.setDiseaseList or {}) do
    if i > 1 then out[#out + 1] = id end
  end
  return out
end

do
  local panel, ok, err = openSetDisease({ sownCrop = "WHEAT", lastCrop = "SOYBEAN", diseasePressure = 40 })
  local ids = listed(panel)
  T.ok("P0 [reached: the click opens the Set Disease page for field 7] " .. tostring(err),
       ok and panel.setDiseaseFieldId == 7 and #ids > 0)
  local allWheat, anySoy = true, false
  for _, id in ipairs(ids) do
    if not inList(id, REG.wheat) then allWheat = false end
    if inList(id, REG.soybean) then anySoy = true end
  end
  T.ok("P1 wheat sown after soybean: every listed disease is a wheat disease", allWheat, table.concat(ids, ","))
  T.ok("P2 wheat sown after soybean: no soybean disease is listed", not anySoy, table.concat(ids, ","))
end

do
  local panel = openSetDisease({ sownCrop = nil, lastCrop = "SOYBEAN", diseasePressure = 40 })
  local ids = listed(panel)
  local allSoy = #ids > 0
  for _, id in ipairs(ids) do
    if not inList(id, REG.soybean) then allSoy = false end
  end
  T.ok("P3 nothing sown: the list falls back to the last crop (soybean)", allSoy, table.concat(ids, ","))
end

do
  local panel = openSetDisease({ sownCrop = "MYMODCROP", lastCrop = "SOYBEAN", diseasePressure = 40 })
  local ids = listed(panel)
  local same = #ids == #SoilConstants.DISEASE_REGISTRY_DEFAULT
  for i, id in ipairs(ids) do
    if id ~= SoilConstants.DISEASE_REGISTRY_DEFAULT[i] then same = false end
  end
  T.ok("P4 an unknown sown crop: the list is the default list, not soybean", same, table.concat(ids, ","))
end
