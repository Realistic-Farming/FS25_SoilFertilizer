-- The field report must not amplify a partial set of readable pH map pixels.
-- This models the Field 13 probe: density pixels reflect a local lime pass,
-- while the reported crop area exceeds the raster area implied by its scalar.
-- 2647 readable 2 m centres is an algebraic inference from summed changed-cell
-- deltas / reported pH delta, not a directly logged native executeGet count.
-- Missing area contributes the frozen seed, not a fabricated map write or dose.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua

local function system(areaHa, seed, rawAverage, readablePixels, grain)
    local s = setmetatable({}, { __index = SoilFertilitySystem })
    s.fieldData = {
        [13] = { fieldArea = areaHa, _farmlandAreaConfirmed = true, _phSeedScalar = seed },
    }
    s.valueMaps = {
        available = true,
        getGrainMetres = function() return grain end,
        readAverageRawInBand = function(_, layer, verts, low, high)
            T.eq("reader uses the pH layer", layer, PositionalPH.PH_LAYER)
            T.ok("reader gets a polygon", type(verts) == "table" and #verts >= 3)
            T.eq("reader includes the valid raw band", low, SoilValueMaps.RAW_MIN)
            T.eq("reader includes the valid raw ceiling", high, SoilValueMaps.RAW_MAX)
            return rawAverage, readablePixels
        end,
    }
    s._getFarmlandPolygons = function() return { { { x = 0, z = 0 }, { x = 10, z = 0 }, { x = 10, z = 10 }, { x = 0, z = 10 } } } end
    return s
end

local def = PositionalPH.phDef()
local seedRaw = PositionalPH.phRaw(5.0, def)

-- Tina's snapshot: 1.7636 ha, 2 m map grain, and the observed field report rose
-- by 0.014814. The 2647 centre count is inferred from that report plus changed
-- pixel deltas; the bounded probe did not log the full-field executeGet count.
local areaHa, grain, valid = 1.7636, 2.0, 2647
local expectedPixels = areaHa * 10000 / (grain * grain)
local observedReport = 5.014814
local observedRaw = seedRaw + (observedReport - 5.0) / (def.maxVal - def.minVal) * (SoilValueMaps.RAW_MAX - SoilValueMaps.RAW_MIN)
local partial = system(areaHa, 5.0, observedRaw, valid, grain)
local report = partial:_ensurePHReport(13)
local expectedFieldMean = 5.0 + (observedReport - 5.0) * valid / expectedPixels
T.eq("partial report is current when area and frozen seed are known", report.status, PositionalPH.REPORT_CURRENT)
T.eq("readable pixel count remains diagnostic", report.writtenPixels, valid)
T.near("field report denominator is the crop area at map grain", report.reportPixels, expectedPixels, 1e-9)
T.near("unreadable area is weighted at the frozen seed", report.seedWeightedPixels, expectedPixels - valid, 1e-9)
T.near("Field 13 report follows the full field-area mean", report.value, expectedFieldMean, 1e-7)
T.ok("field-area weighting does not publish the unweighted partial-read mean",
     report.value < observedReport and report.value > 5.008)

-- Normal lime callback re-confirms the exact crop area before its positional
-- write/readback. The report then weights unread raster cells at the frozen seed.
local callbackConfirmed = system(1.0, 5.0, observedRaw, valid, grain)
callbackConfirmed.fieldData[13].fieldArea = 1.7636
callbackConfirmed.fieldData[13]._farmlandAreaConfirmed = true
local callbackReport = callbackConfirmed:_ensurePHReport(13)
T.eq("confirmed callback crop area publishes a field report", callbackReport.status, PositionalPH.REPORT_CURRENT)
T.near("confirmed callback area gives the 1.7636 ha denominator", callbackReport.expectedPixels, 4409, 1e-9)
T.near("confirmed callback area seed-weights unread cells", callbackReport.seedWeightedPixels, 4409 - valid, 1e-9)

-- A complete density-map read preserves its ordinary mean exactly.
local completePixels = 100
local completeArea = completePixels * grain * grain / 10000
local complete = system(completeArea, 5.0, PositionalPH.phRaw(5.4, def), completePixels, grain)
local fullReport = complete:_ensurePHReport(13)
T.eq("complete report stays current", fullReport.status, PositionalPH.REPORT_CURRENT)
T.near("complete report is not diluted by seed weight", fullReport.value, PositionalPH.phValue(PositionalPH.phRaw(5.4, def), def), 1e-9)
T.eq("complete report has no seed-weighted cells", fullReport.seedWeightedPixels, 0)

-- No map pixels remains EMPTY. A partial map without a frozen seed is held.
local empty = system(areaHa, 5.0, nil, 0, grain):_ensurePHReport(13)
T.eq("genuinely empty map remains distinct", empty.status, PositionalPH.REPORT_EMPTY)
local noSeed = system(areaHa, nil, observedRaw, valid, grain):_ensurePHReport(13)
T.eq("partial map without seed does not invent a report", noSeed.status, PositionalPH.REPORT_UNAVAILABLE)
-- Real density-map queries can include boundary cells whose count exceeds the
-- continuous crop-area estimate. Use the exact queried raster domain as the
-- denominator so a valid field report remains available without dropping cells.
local boundaryArea, boundaryPixels = 2.499062, 6348
local boundary = system(boundaryArea, 5.0, PositionalPH.phRaw(5.4, def), boundaryPixels, grain):_ensurePHReport(13)
T.eq("rasterized boundary domain remains reportable", boundary.status, PositionalPH.REPORT_CURRENT)
T.eq("boundary report identifies rasterized denominator", boundary.reason, "CURRENT_RASTERIZED_DOMAIN")
T.eq("boundary report counts every queried pixel", boundary.reportPixels, boundaryPixels)
T.near("boundary raster area is explicit", boundary.rasterAreaHa, boundaryPixels * grain * grain / 10000, 1e-9)
T.eq("boundary pixels do not receive fabricated seed weight", boundary.seedWeightedPixels, 0)
T.near("boundary report preserves full queried pixel mean", boundary.value,
       PositionalPH.phValue(PositionalPH.phRaw(5.4, def), def), 1e-9)
local unconfirmed = system(areaHa, 5.0, observedRaw, valid, grain)
unconfirmed.fieldData[13]._farmlandAreaConfirmed = false
T.eq("unconfirmed placeholder area cannot dilute a partial map", unconfirmed:_ensurePHReport(13).status,
     PositionalPH.REPORT_UNAVAILABLE)
local mappedArea = system(1.0, 5.0, observedRaw, valid, grain)
mappedArea.fieldData[13]._farmlandAreaConfirmed = false
mappedArea._resolveCropAreaHa = function() return areaHa end
local mappedReport = mappedArea:_ensurePHReport(13)
T.eq("live crop-area resolver supports an unconfirmed saved field", mappedReport.status, PositionalPH.REPORT_CURRENT)
T.near("live crop-area resolution gives the same full-area mean", mappedReport.value, expectedFieldMean, 1e-7)

-- The engine Field constructor's 1 ha default is replaced from its polygon in
-- Field:load before FieldUtil registers it; FieldManager only maps it after
-- binding that loaded field to a farmland. A real mapped ~1 ha field must not
-- be mistaken for the constructor default on the pre-spray Field Info path.
local previousFieldManager = g_fieldManager
local polygonPoints = { 101, 102, 103, 104 }
local nearOne = system(1.0, 5.0, observedRaw, valid, grain)
nearOne.fieldData[13]._farmlandAreaConfirmed = false
g_fieldManager = { farmlandIdFieldMapping = { [13] = {
  areaHa = 1.04, rootNode = 100, polygonPoints = polygonPoints, farmland = { id = 13 },
} } }
local nearOneReport = nearOne:_ensurePHReport(13)
T.eq("loaded mapped crop polygon near 1 ha makes pre-spray report available",
     nearOneReport.status, PositionalPH.REPORT_CURRENT)
T.near("pre-spray report uses the mapped crop polygon area", nearOneReport.areaHa, 1.04, 1e-12)
g_fieldManager.farmlandIdFieldMapping[13].areaHa = 1.0
T.near("exact 1 ha is accepted when it belongs to a loaded mapped polygon",
       nearOne:_phReportAreaHa(13, nearOne.fieldData[13]), 1.0, 1e-12)

-- A constructor-default/unloaded object or malformed geometry remains unknown.
g_fieldManager.farmlandIdFieldMapping[13] = { areaHa = 1.0 }
T.eq("unbound 1 ha constructor default remains unavailable",
     nearOne:_phReportAreaHa(13, nearOne.fieldData[13]), nil)
g_fieldManager.farmlandIdFieldMapping[13] = {
  areaHa = 1.0, rootNode = 100, polygonPoints = { 101, 102 }, farmland = { id = 13 },
}
T.eq("mapped near-1 ha object with malformed polygon remains unavailable",
     nearOne:_phReportAreaHa(13, nearOne.fieldData[13]), nil)
g_fieldManager = previousFieldManager


-- The report is unavailable, with its own reason, when the crop area or the map
-- grain is unknown or unusable. It reports that; it never raises or guesses.
local okArea, areaRep = pcall(function() return unconfirmed:_ensurePHReport(13) end)
T.ok("unknown crop area is reported, not raised", okArea and areaRep ~= nil)
T.eq("unknown crop area has its own reason", areaRep and areaRep.reason, "AREA_UNAVAILABLE")
T.eq("unknown crop area publishes no value", areaRep and areaRep.value, nil)

local okGrain, grainRep = pcall(function()
  return system(areaHa, 5.0, observedRaw, valid, nil):_ensurePHReport(13)
end)
T.ok("unknown grain is reported, not raised", okGrain and grainRep ~= nil)
T.eq("unknown grain is unavailable", grainRep and grainRep.status, PositionalPH.REPORT_UNAVAILABLE)
T.eq("unknown grain has its own reason", grainRep and grainRep.reason, "GRAIN_UNAVAILABLE")
T.eq("unknown grain publishes no value", grainRep and grainRep.value, nil)

local okInf, infRep = pcall(function()
  return system(math.huge, 5.0, observedRaw, valid, grain):_ensurePHReport(13)
end)
T.ok("an infinite crop area is reported, not raised", okInf and infRep ~= nil)
T.eq("an infinite crop area is unavailable", infRep and infRep.status, PositionalPH.REPORT_UNAVAILABLE)
T.eq("an infinite crop area has the area reason", infRep and infRep.reason, "AREA_UNAVAILABLE")

-- A cached report is reused while its inputs hold and recomputed once any changes.
local cached = system(areaHa, 5.0, observedRaw, valid, grain)
local first = cached:_ensurePHReport(13)
T.ok("an unchanged report is served from the cache", cached:_ensurePHReport(13) == first)
cached.fieldData[13].fieldArea = areaHa * 0.9
local afterArea = cached:_ensurePHReport(13)
T.ok("a changed crop area recomputes the report", afterArea ~= first)
T.near("the recomputed report uses the new crop area", afterArea.areaHa, areaHa * 0.9, 1e-12)
T.near("the recomputed report counts the new area's pixels", afterArea.expectedPixels,
       areaHa * 0.9 * 10000 / (grain * grain), 1e-9)
cached.fieldData[13]._phSeedScalar = 6.0
local afterSeed = cached:_ensurePHReport(13)
T.ok("a changed frozen seed recomputes the report", afterSeed ~= afterArea)
T.near("the recomputed report carries the new seed", afterSeed.seedScalar, 6.0, 1e-12)
T.ok("the new seed moves the weighted value", afterSeed.value > afterArea.value)
cached:_phInvalidateReport(13)
T.ok("an invalidated report is recomputed", cached:_ensurePHReport(13) ~= afterSeed)
