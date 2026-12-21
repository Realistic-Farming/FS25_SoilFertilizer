-- SF-1197-planned_crop_hud_l10n_test.lua
--
-- #1197: the HUD's last-pass row for a pre-plant build names the planned crop, and every new
-- key ships in all 27 language files with its format specifiers and the English hash.
-- Entry: the real SoilHUD.formatTargetRows over a build result (a result with no crop named).
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/DurationScaling.lua, src/utils/SoilUtils.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/ui/SoilHUD.lua, src/ui/RotationPlannerData.lua
--!text: translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

SoilLogger.debug = function() end
SoilLogger.info = function() end
SoilLogger.warning = function() end

local LANGS = { "br", "cs", "ct", "cz", "da", "de", "ea", "en", "es", "fc", "fi", "fr", "hu", "id", "it", "jp", "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }
local function unescape(v) return (v:gsub("&quot;", '"'):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&")) end
local LANG = {}
for _, l in ipairs(LANGS) do
  local m = {}
  for k, v, h in (SOURCE_TEXT["translations/translation_" .. l .. ".xml"] or ""):gmatch('<e k="([^"]+)" v="([^"]*)" eh="([^"]*)"') do m[k] = { v = unescape(v), eh = h } end
  LANG[l] = m
end
local EN = {}
for k, e in pairs(LANG.en) do EN[k] = e.v end
g_i18n = { hasText = function(_, k) return EN[k] ~= nil end, getText = function(_, k) return EN[k] or ("Missing '" .. tostring(k) .. "'") end }

local function rows(r)
  local out = {}
  for _, row in ipairs(SoilHUD.formatTargetRows({ details = true, result = r, line = "sf_tgt_title_last", tone = "ok" })) do out[#out + 1] = row.text end
  return table.concat(out, " | ")
end
local function build(extra)
  local r = { schema = TargetNutrientCore.SCHEMA, epoch = "1", sequence = "1", active = true, productName = "LIQUID_POTASH",
              fieldId = 7, doseState = "REACHED", reasons = {}, nutrients = {}, plannedLitres = 1, physicalLitres = 1 }
  for k, v in pairs(extra or {}) do r[k] = v end
  return r
end

local plain = rows(build())
T.ok("A1 a build with no plan keeps its words (" .. plain .. ")", plain:find("pre-plant build, field 7", 1, true) ~= nil)
local planned = rows(build({ plannedCropKey = "maize" }))
T.ok("A2 NAMED: a build for a plan says so (" .. planned .. ")", planned:find("pre-plant for Maize, field 7", 1, true) ~= nil)
T.ok("A3 and no longer says 'pre-plant build'", planned:find("pre-plant build", 1, true) == nil)
local crop = rows(build({ cropKey = "wheat", cropFruitIndex = nil, plannedCropKey = "maize" }))
T.ok("A4 a pass that names a crop is not a build: the plan name is not used", crop:find("pre-plant for", 1, true) == nil)

local KEYS = { "sf_planned_crop_btn", "sf_planned_crop_line", "sf_planned_crop_sets", "sf_planned_crop_none", "sf_planned_crop_mixed", "sf_tgt_d_pass_build_plan" }
local function specs(s) local out = {} for f in s:gmatch("%%[-+ #0-9.]*[sdif]") do out[#out + 1] = f end return table.concat(out, ",") end
for _, l in ipairs(LANGS) do
  local missing, fmt, hash, dash = {}, {}, {}, {}
  for _, k in ipairs(KEYS) do
    local x, e = LANG[l][k], LANG.en[k]
    if x == nil then missing[#missing + 1] = k
    else
      if specs(x.v) ~= specs(e.v) then fmt[#fmt + 1] = k end
      if x.eh ~= e.eh then hash[#hash + 1] = k end
      if x.v:find("\226\128\148", 1, true) or x.v:find("\226\128\147", 1, true) then dash[#dash + 1] = k end
    end
  end
  T.eq("B " .. l .. ": every key present, specifiers kept, English hash, no dashes",
       table.concat(missing, ",") .. "|" .. table.concat(fmt, ",") .. "|" .. table.concat(hash, ",") .. "|" .. table.concat(dash, ","), "|||")
end

-- C: the planner rows with a plan (a nil entry in the middle must not cut the list short)
do
  local none = RotationPlannerData.pickCandidates(nil, nil, "wheat")
  T.eq("C1 NAMED: no last crop and a plan still fills three rows", #none .. "/" .. tostring(none[1]), "3/wheat")
  local same = RotationPlannerData.pickCandidates("maize", nil, "wheat")
  T.eq("C2 the plan leads, the last crop follows", #same .. "/" .. same[1] .. "/" .. same[2], "3/wheat/maize")
  local dup = RotationPlannerData.pickCandidates("wheat", nil, "wheat")
  T.eq("C3 the plan is not repeated", #dup .. "/" .. dup[1] .. "/" .. tostring(dup[2] ~= "wheat" and dup[3] ~= "wheat"), "3/wheat/true")
  local plain = RotationPlannerData.pickCandidates("maize", nil, nil)
  T.eq("C4 no plan: the old list", plain[1], "maize")
end
