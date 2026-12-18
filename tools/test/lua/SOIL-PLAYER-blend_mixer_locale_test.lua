--!text: objects/blendMixer/blendMixer.xml, translations/translation_br.xml, translations/translation_cs.xml, translations/translation_ct.xml, translations/translation_cz.xml, translations/translation_da.xml, translations/translation_de.xml, translations/translation_ea.xml, translations/translation_en.xml, translations/translation_es.xml, translations/translation_fc.xml, translations/translation_fi.xml, translations/translation_fr.xml, translations/translation_hu.xml, translations/translation_id.xml, translations/translation_it.xml, translations/translation_jp.xml, translations/translation_kr.xml, translations/translation_nl.xml, translations/translation_no.xml, translations/translation_pl.xml, translations/translation_pt.xml, translations/translation_ro.xml, translations/translation_ru.xml, translations/translation_sv.xml, translations/translation_tr.xml, translations/translation_uk.xml, translations/translation_vi.xml

local vehicle = SOURCE_TEXT["objects/blendMixer/blendMixer.xml"]
T.ok("shop name uses the mixer localization", vehicle:find("<name>$l10n_sf_blend_mixer_name</name>", 1, true))
T.ok("shop description uses the mixer localization", vehicle:find("<function>$l10n_sf_blend_mixer_function</function>", 1, true))
for _, lang in ipairs({ "br", "cs", "ct", "cz", "da", "de", "ea", "en", "es", "fc", "fi", "fr", "hu", "id", "it", "jp", "kr", "nl", "no", "pl", "pt", "ro", "ru", "sv", "tr", "uk", "vi" }) do
    local xml = SOURCE_TEXT["translations/translation_" .. lang .. ".xml"]
    for _, key in ipairs({ "sf_blend_mixer_name", "sf_blend_mixer_function" }) do
        local value = xml:match('<e%s+k="' .. key .. '"%s+v="([^"]+)"')
        T.ok(lang .. " supplies " .. key, value ~= nil and value:match("%S") ~= nil)
    end
end
