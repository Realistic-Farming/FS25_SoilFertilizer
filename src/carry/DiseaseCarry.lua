-- =========================================================
-- FS25 Soil & Fertilizer - disease carry-over (#1210)
-- =========================================================
-- Disease pressure grows only under a living host crop (src/carry/HostStep.lua). When the
-- host ends, the pressure leaves an inoculum record on the field:
--   { id, crop, amount, avail, seen }
-- id      the pathogen (a DISEASE_DEFS id, of class R or S; a hybrid is class R)
-- crop    the crop that ended (lowercase), for "same crop" hosts
-- amount  the peak pressure under that crop; decays with the pathogen's half-life
-- avail   the share still active after burial (R only; 1 for S)
-- seen    the pathogen was scouted on that crop (the dialog names it only then)
-- A later crop that is a host of the pathogen gets a daily infection term from the
-- largest effective record (amount x avail). Fungicide does not remove or stop it. At most
-- three records a field, one per pathogen group. Values: SoilConstants.DISEASE_CARRY.
-- No file-level locals (see HostStep.lua).
-- =========================================================

--- The carry definition of a disease id: { cls, h, hosts, group, buriedDead } or nil.
---@param id string|nil
---@return table|nil
function SoilFertilitySystem._carryDef(id)
    if id == nil then return nil end
    local dc = SoilConstants.DISEASE_CARRY
    local def = dc.PATHOGENS[id]
    if def ~= nil then return def end
    if HybridStrains ~= nil and HybridStrains.isHybrid(id) then return dc.HYBRID end
    return nil
end

--- One name for the spellings of one crop ("peas" and "pea" are one crop).
---@param crop string|nil
---@return string|nil
function SoilFertilitySystem._carryCanon(crop)
    if type(crop) ~= "string" then return nil end
    local c = string.lower(crop)
    return SoilConstants.DISEASE_CARRY.CROP_ALIAS[c] or c
end

--- The merge key of a record: one record per pathogen group.
function SoilFertilitySystem._carryGroupKey(id, crop)
    local def = SoilFertilitySystem._carryDef(id)
    if def == nil then return id end
    if def.hosts == "group" then return "g:" .. tostring(def.group) end
    if def.hosts == "same" then return id .. ":" .. tostring(SoilFertilitySystem._carryCanon(crop)) end
    return id
end

--- The registry list of a crop (the default list for a crop with no row).
function SoilFertilitySystem._carryCropList(crop)
    return SoilDiseaseSystem.cropDiseases(crop)
end

--- The id a host crop lists for a record's pathogen, or nil when the host is not a host
--- of it. Same id first; else a member of the same group; a hybrid only through
--- HybridStrains.strainForPair (the crop family complex).
---@param rec table
---@param host string|nil  lowercase crop name
---@return string|nil
function SoilFertilitySystem._carryHostId(rec, host)
    if host == nil or rec == nil then return nil end
    local def = SoilFertilitySystem._carryDef(rec.id)
    if def == nil or def.cls == "L" then return nil end
    if def.hosts == "hybrid" then
        local strain = HybridStrains.strainForPair({ lastCrop = host })
        return strain == rec.id and rec.id or nil
    end
    if def.hosts == "same" and SoilFertilitySystem._carryCanon(host) ~= SoilFertilitySystem._carryCanon(rec.crop) then
        return nil
    end
    local list = SoilFertilitySystem._carryCropList(host)
    for _, id in ipairs(list) do
        if id == rec.id then return id end
    end
    if def.hosts == "group" then
        for _, id in ipairs(list) do
            local d = SoilConstants.DISEASE_CARRY.PATHOGENS[id]
            if d ~= nil and d.group == def.group then return id end
        end
    end
    return nil
end

--- The identity of the record a host end makes: the named disease when it is of class R
--- or S; else the ended crop's registry disease of class R or S with the largest H (the
--- first in list order on a tie); nil when the crop lists none. Living-host-only diseases
--- (rusts, mildews, late blight) never make the identity.
---@param activeDisease string|nil
---@param crop string|nil
---@return string|nil
function SoilFertilitySystem._carryIdentity(activeDisease, crop)
    local def = SoilFertilitySystem._carryDef(activeDisease)
    if def ~= nil and (def.cls == "R" or def.cls == "S") then return activeDisease end
    local best, bestH = nil, -1
    for _, id in ipairs(SoilFertilitySystem._carryCropList(crop)) do
        local d = SoilConstants.DISEASE_CARRY.PATHOGENS[id]
        if d ~= nil and (d.cls == "R" or d.cls == "S") and d.h > bestH then
            best, bestH = id, d.h
        end
    end
    return best
end

--- The active share of a record of this definition after burial with surface share s:
--- R: s + BURIED_ACTIVE x (1 - s) (ergot: s, a buried sclerotium does not germinate);
--- S and others: 1 (tillage has no consistent effect).
function SoilFertilitySystem._carryAvail(def, s)
    if def == nil or def.cls ~= "R" then return 1 end
    if def.buriedDead then return s end
    return s + SoilConstants.DISEASE_CARRY.BURIED_ACTIVE * (1 - s)
end

function SoilFertilitySystem._carryEffective(rec)
    return (rec.amount or 0) * (rec.avail or 1)
end

--- Sort the records by effective amount (largest first) and refresh the synced summary:
--- diseaseCarry (largest effective amount), diseaseCarryId ("" when not scouted) and
--- diseaseCarryClass ("R", "S" or "").
function SoilFertilitySystem:_diseaseCarryRefresh(field)
    local recs = field.carryRecords
    local top = nil
    if type(recs) == "table" then
        table.sort(recs, function(a, b) return SoilFertilitySystem._carryEffective(a) > SoilFertilitySystem._carryEffective(b) end)
        top = recs[1]
    end
    if top ~= nil then
        local def = SoilFertilitySystem._carryDef(top.id)
        field.diseaseCarry      = SoilFertilitySystem._carryEffective(top)
        field.diseaseCarryId    = top.seen and top.id or ""
        field.diseaseCarryClass = def and def.cls or ""
    else
        field.diseaseCarry, field.diseaseCarryId, field.diseaseCarryClass = 0, "", ""
    end
end

--- Add a record: burial of the current worked shares applies to it; it merges with a
--- record of the same pathogen group by the larger effective amount; at most
--- MAX_RECORDS are kept (the smallest goes).
---@return table|nil rec  the record kept for this group
function SoilFertilitySystem:_diseaseAddRecord(field, id, crop, amount, seen, surface)
    local def = SoilFertilitySystem._carryDef(id)
    if def == nil or def.cls == "L" or (amount or 0) < SoilConstants.DISEASE_CARRY.DROP_BELOW then return nil end
    local rec = { id = id, crop = crop, amount = amount, seen = seen == true,
                  avail = SoilFertilitySystem._carryAvail(def, surface or self:_tillSurface(field)) }
    field.carryRecords = field.carryRecords or {}
    local key = SoilFertilitySystem._carryGroupKey(id, crop)
    for i, old in ipairs(field.carryRecords) do
        if SoilFertilitySystem._carryGroupKey(old.id, old.crop) == key then
            if SoilFertilitySystem._carryEffective(rec) > SoilFertilitySystem._carryEffective(old) then
                field.carryRecords[i] = rec
            else
                rec = old
            end
            self:_diseaseCarryRefresh(field)
            return rec
        end
    end
    table.insert(field.carryRecords, rec)
    self:_diseaseCarryRefresh(field)
    while #field.carryRecords > SoilConstants.DISEASE_CARRY.MAX_RECORDS do
        table.remove(field.carryRecords)   -- sorted: the last is the smallest
    end
    self:_diseaseCarryRefresh(field)
    return rec
end

--- Decay every record over the months of the shared clock (field._carryMonths, set by
--- _carryElapsedMonths this pass); drop a record below DROP_BELOW. Runs outside the
--- disease setting gate, so a setting that is off loses no months.
function SoilFertilitySystem:_diseaseCarryDecay(field)
    local recs = field.carryRecords
    local months = field._carryMonths or 0
    if type(recs) ~= "table" or #recs == 0 or months <= 0 then return end
    local keep = {}
    for _, rec in ipairs(recs) do
        local def = SoilFertilitySystem._carryDef(rec.id)
        local h = def and def.h or 1
        rec.amount = (rec.amount or 0) * 0.5 ^ (months / h)
        if rec.amount >= SoilConstants.DISEASE_CARRY.DROP_BELOW then keep[#keep + 1] = rec end
    end
    field.carryRecords = keep
    self:_diseaseCarryRefresh(field)
end

--- Burial after a tillage tick: every R record takes avail = min(avail, A(s)) for the
--- surface share of the worked shares since the last host start.
function SoilFertilitySystem:_diseaseBurial(field)
    local recs = field.carryRecords
    if type(recs) ~= "table" or #recs == 0 then return end
    local s = self:_tillSurface(field)
    for _, rec in ipairs(recs) do
        local def = SoilFertilitySystem._carryDef(rec.id)
        if def ~= nil and def.cls == "R" then
            rec.avail = math.min(rec.avail or 1, SoilFertilitySystem._carryAvail(def, s))
        end
    end
    self:_diseaseCarryRefresh(field)
end

--- Zero the disease on a field with no host: pressure, name, severity, discovery,
--- protection and every cell. Protection stays when a crop was sown after the last crop's
--- harvest (sownAfterEnd): onHarvest zeroes protection on every cut, so any protection now
--- was bought for that new crop.
function SoilFertilitySystem:_diseaseClearField(field)
    field.diseasePressure = 0
    field.activeDisease = nil
    field.activeDiseaseSeverity = 1.0
    field.diseaseDiscovered = false
    if field.sownAfterEnd ~= true then field.fungicideDaysLeft = 0 end
    if type(field.zoneData) == "table" then
        for _, cell in pairs(field.zoneData) do cell.diseasePressure = 0 end
    end
end

--- Make the records of an ended crop: the identity record of `amount`, and an fhb record
--- of the same amount after maize or sorghum.
function SoilFertilitySystem:_diseaseRecordsFor(field, crop, amount, activeDisease, seen, surface)
    -- A record is "seen" only when it is the disease the player scouted on that crop: a
    -- record named from the crop's list, or the fhb record of maize, was never scouted.
    local id = SoilFertilitySystem._carryIdentity(activeDisease, crop)
    if id ~= nil then self:_diseaseAddRecord(field, id, crop, amount, seen == true and id == activeDisease, surface) end
    if crop ~= nil and SoilConstants.DISEASE_CARRY.FHB_SOURCES[SoilFertilitySystem._carryCanon(crop)] then
        self:_diseaseAddRecord(field, "fhb", crop, amount, seen == true and activeDisease == "fhb", surface)
    end
end

--- Rule 2, host end: the harvest snapshot, the records (amount = the peak pressure under
--- the crop, which no treatment lowers), the hybrid cooldown, then the field is cleared.
--- surface, peak: the residue surface share of the ended crop's worked shares and its peak
--- pressure, taken before a host start in the same pass resets them; nil reads the field.
function SoilFertilitySystem:_diseaseHostEnd(fieldId, field, crop, currentDay, surface, peak)
    field.hsFruit     = crop
    field.hsPressure  = field.diseasePressure or 0
    field.hsDisease   = field.activeDisease
    field.hsSeverity  = field.activeDiseaseSeverity or 1.0
    local amount = math.max(peak or field.hostPeak or 0, field.diseasePressure or 0)
    self:_diseaseRecordsFor(field, crop, amount, field.activeDisease, field.diseaseDiscovered, surface)
    if HybridStrains ~= nil and HybridStrains.isHybrid(field.activeDisease) then
        local env = g_currentMission and g_currentMission.environment
        HybridStrains.beginCooldown(field, currentDay, (env and env.daysPerPeriod) or 1)
    end
    self:_diseaseClearField(field)
    SoilLogger.debug("[A3] disease host end field=%d crop=%s peak=%.2f records=%d carry=%.2f",
        fieldId, tostring(crop), amount, #(field.carryRecords or {}), field.diseaseCarry or 0)
end

--- Rule 3, host start: the harvest snapshot of the last crop is cleared. Pressure and
--- protection keep their values: the host end already cleared the last crop's protection,
--- and the fungicide gate refuses a spray on a field with no crop unless a crop was sown
--- since that end, so any protection here was bought for this crop (or a save from before
--- the host step carries it into its first read).
function SoilFertilitySystem:_diseaseHostStart(field)
    field.hsFruit, field.hsPressure, field.hsDisease, field.hsSeverity = nil, nil, nil, nil
end

--- Rule 4, the level rule: pressure on a field with no stored host (hostLive false)
--- becomes a record (the console, the admin page, a setting turned on again).
function SoilFertilitySystem:_diseaseLevelRule(fieldId, field)
    if field.hostLive ~= false or (field.diseasePressure or 0) <= 0 then return end
    local crop = field.lastCrop and string.lower(field.lastCrop) or nil
    self:_diseaseRecordsFor(field, crop, field.diseasePressure, field.activeDisease, field.diseaseDiscovered)
    self:_diseaseClearField(field)
    SoilLogger.debug("[A3] disease level rule field=%d: pressure on a field with no host became a record", fieldId)
end

--- The effective inoculum for a host: the largest amount x avail among the records that
--- infect it, and that record.
---@return number E, table|nil rec
function SoilFertilitySystem:_diseaseInoculum(field, host)
    local best, bestRec = 0, nil
    for _, rec in ipairs(field.carryRecords or {}) do
        if SoilFertilitySystem._carryHostId(rec, host) ~= nil then
            local e = SoilFertilitySystem._carryEffective(rec)
            if e > best then best, bestRec = e, rec end
        end
    end
    return best, bestRec
end

--- Rule 6: the disease a record names at onset on this host, or nil.
function SoilFertilitySystem:_diseaseCarryName(field, host)
    local e, rec = self:_diseaseInoculum(field, host)
    if rec == nil or e < SoilConstants.DISEASE_CARRY.NAME_MIN then return nil end
    return SoilFertilitySystem._carryHostId(rec, host)
end

--- The fungicide gate: false on a field with no host (hostLive false) unless a crop was
--- sown since the last host end, and false on a host crop that a combine has cut
--- (cutThisHost, saved; set by a cut of the host fruit, cleared at the host end, at a host
--- start, or by a pass with no cut that reads the crop standing again) unless a crop was
--- sown after that cut. hostLive nil (no read yet) passes, as before.
---@return boolean
function SoilFertilitySystem:_diseaseHostAllowsTreatment(field)
    if field == nil then return true end
    return SoilFertilitySystem._diseaseGate(field)
end

--- Public: true when a fungicide would act on this field now (a crop to protect). Another
--- mod that prices a treatment before it applies one (a disease flush) can skip a field
--- that answers false. Unknown field: true (the treatment path decides).
---@param fieldId number
---@return boolean
function SoilFertilitySystem:isDiseaseTreatable(fieldId)
    local field = self.fieldData and self.fieldData[fieldId]
    if field == nil then return true end
    return SoilFertilitySystem._diseaseGate(field)
end

function SoilFertilitySystem._diseaseGate(field)
    if field == nil then return true end
    if field.hostLive == false and field.sownAfterEnd ~= true then return false end
    if field.hostLive == true and field.cutThisHost == true and field.sownAfterCut ~= true then
        return false
    end
    return true
end

--- The band of an effective amount: "low", "mod" or "high".
function SoilFertilitySystem.diseaseCarryBand(amount)
    local dc = SoilConstants.DISEASE_CARRY
    if (amount or 0) < dc.BAND_LOW then return "low" end
    if amount > dc.BAND_HIGH then return "high" end
    return "mod"
end

-- =========================================================
-- Save and load (soilData.xml and StateLedger)
-- =========================================================

function SoilFertilitySystem:_diseaseCarrySaveXML(xmlFile, fieldKey, field)
    if (field.hostPeak or 0) > 0 then setXMLFloat(xmlFile, fieldKey .. "#hostPeak", field.hostPeak) end
    if field.hsFruit ~= nil then
        setXMLString(xmlFile, fieldKey .. "#hsFruit", field.hsFruit)
        setXMLFloat(xmlFile, fieldKey .. "#hsPressure", field.hsPressure or 0)
        setXMLString(xmlFile, fieldKey .. "#hsDisease", field.hsDisease or "")
        setXMLFloat(xmlFile, fieldKey .. "#hsSeverity", field.hsSeverity or 1.0)
    end
    for i, rec in ipairs(field.carryRecords or {}) do
        local p = fieldKey .. "#carry" .. i
        setXMLString(xmlFile, p .. "Id", rec.id)
        setXMLString(xmlFile, p .. "Crop", rec.crop or "")
        setXMLFloat(xmlFile, p .. "Amount", rec.amount or 0)
        setXMLFloat(xmlFile, p .. "Avail", rec.avail or 1)
        setXMLInt(xmlFile, p .. "Seen", rec.seen and 1 or 0)
    end
end

function SoilFertilitySystem:_diseaseCarryLoadXML(xmlFile, fieldKey, f)
    f.hostPeak = getXMLFloat(xmlFile, fieldKey .. "#hostPeak") or 0
    local hs = getXMLString(xmlFile, fieldKey .. "#hsFruit")
    if hs ~= nil and hs ~= "" then
        f.hsFruit = hs
        f.hsPressure = getXMLFloat(xmlFile, fieldKey .. "#hsPressure") or 0
        local d = getXMLString(xmlFile, fieldKey .. "#hsDisease")
        f.hsDisease = (d ~= nil and d ~= "") and d or nil
        f.hsSeverity = getXMLFloat(xmlFile, fieldKey .. "#hsSeverity") or 1.0
    end
    local recs = {}
    for i = 1, SoilConstants.DISEASE_CARRY.MAX_RECORDS do
        local p = fieldKey .. "#carry" .. i
        local id = getXMLString(xmlFile, p .. "Id")
        if id == nil or id == "" then break end
        if SoilFertilitySystem._carryDef(id) ~= nil then
            local crop = getXMLString(xmlFile, p .. "Crop")
            recs[#recs + 1] = { id = id, crop = (crop ~= nil and crop ~= "") and crop or nil,
                                amount = math.max(0, math.min(100, getXMLFloat(xmlFile, p .. "Amount") or 0)),
                                avail = math.max(0, math.min(1, getXMLFloat(xmlFile, p .. "Avail") or 1)),
                                seen = getXMLInt(xmlFile, p .. "Seen") == 1 }
        end
    end
    f.carryRecords = recs
    self:_diseaseCarryRefresh(f)
end

function SoilFertilitySystem:_diseaseCarryToTable(field, e)
    if (field.hostPeak or 0) > 0 then e.hostPeak = field.hostPeak end
    if field.hsFruit ~= nil then
        e.hsFruit, e.hsPressure, e.hsDisease, e.hsSeverity =
            field.hsFruit, field.hsPressure or 0, field.hsDisease or "", field.hsSeverity or 1.0
    end
    local recs = field.carryRecords
    if type(recs) == "table" and #recs > 0 then
        local out = {}
        for i, rec in ipairs(recs) do
            out[i] = { id = rec.id, crop = rec.crop or "", amount = rec.amount or 0,
                       avail = rec.avail or 1, seen = rec.seen == true }
        end
        e.carryRecords = out
    end
end

function SoilFertilitySystem:_diseaseCarryFromTable(e, f)
    f.hostPeak = type(e.hostPeak) == "number" and e.hostPeak or 0
    if type(e.hsFruit) == "string" and e.hsFruit ~= "" then
        f.hsFruit = e.hsFruit
        f.hsPressure = type(e.hsPressure) == "number" and e.hsPressure or 0
        f.hsDisease = (type(e.hsDisease) == "string" and e.hsDisease ~= "") and e.hsDisease or nil
        f.hsSeverity = type(e.hsSeverity) == "number" and e.hsSeverity or 1.0
    end
    local recs = {}
    if type(e.carryRecords) == "table" then
        for _, r in ipairs(e.carryRecords) do
            if type(r) == "table" and SoilFertilitySystem._carryDef(r.id) ~= nil
               and #recs < SoilConstants.DISEASE_CARRY.MAX_RECORDS then
                recs[#recs + 1] = { id = r.id, crop = (type(r.crop) == "string" and r.crop ~= "") and r.crop or nil,
                                    amount = math.max(0, math.min(100, tonumber(r.amount) or 0)),
                                    avail = math.max(0, math.min(1, tonumber(r.avail) or 1)),
                                    seen = r.seen == true }
            end
        end
    end
    f.carryRecords = recs
    self:_diseaseCarryRefresh(f)
end

-- =========================================================
-- Planner, dialog line and sync
-- =========================================================

--- Rule 9: "up" when a record that infects the candidate crop waits on the field with an
--- effective amount of NAME_MIN or more, counting a record projected from the crop in
--- the ground (amount = its peak pressure, avail 1); else "neutral". A client has no
--- records, only the synced summary: it uses the largest record when it was scouted (a
--- "same crop" record needs its crop, which is not synced, so it does not count there)
--- and the crop in the ground.
---@return string "up" or "neutral"
function SoilFertilitySystem:_diseaseProjectRotation(fieldId, candidate, currentCrop)
    local field = self.fieldData and self.fieldData[fieldId]
    if field == nil or type(candidate) ~= "string" then return "neutral" end
    local cand = string.lower(candidate)
    local recs = {}
    for _, r in ipairs(field.carryRecords or {}) do recs[#recs + 1] = r end
    -- A client has only the synced summary: the largest record, when it was scouted.
    if field.carryRecords == nil and (field.diseaseCarryId or "") ~= "" then
        recs[#recs + 1] = { id = field.diseaseCarryId, crop = nil, amount = field.diseaseCarry or 0, avail = 1 }
    end
    local ground = nil
    if field.hostLive == true then
        ground = field.hostCrop
    elseif field.hostLive == nil and type(currentCrop) == "string" then
        ground = string.lower(currentCrop)
    end
    if ground ~= nil then
        local amount = math.max(field.hostPeak or 0, field.diseasePressure or 0)
        local id = SoilFertilitySystem._carryIdentity(field.activeDisease, ground)
        if id ~= nil then recs[#recs + 1] = { id = id, crop = ground, amount = amount, avail = 1 } end
        if SoilConstants.DISEASE_CARRY.FHB_SOURCES[SoilFertilitySystem._carryCanon(ground)] then
            recs[#recs + 1] = { id = "fhb", crop = ground, amount = amount, avail = 1 }
        end
    end
    for _, rec in ipairs(recs) do
        if SoilFertilitySystem._carryEffective(rec) >= SoilConstants.DISEASE_CARRY.NAME_MIN
           and SoilFertilitySystem._carryHostId(rec, cand) ~= nil then
            return "up"
        end
    end
    return "neutral"
end

--- The inoculum line for the field dialog and the scout report, built on each peer
--- from the synced summary; nil when no record waits.
---@param field table
---@return string|nil
function SoilFertilitySystem:diseaseCarryLine(field)
    if self.settings ~= nil and self.settings.diseasePressure == false then return nil end
    local amount = field and field.diseaseCarry or 0
    if amount < SoilConstants.DISEASE_CARRY.DROP_BELOW then return nil end
    local tr = SoilL10n.tr
    local id = field.diseaseCarryId or ""
    local name
    if id ~= "" then
        name = tr("sf_dis_" .. id, id)
    else
        name = tr("sf_inoc_unscouted", "unscouted pathogen")
    end
    local band = SoilFertilitySystem.diseaseCarryBand(amount)
    local bandText = tr("sf_inoc_band_" .. band, band == "low" and "low" or (band == "high" and "high" or "moderate"))
    local how = ""
    if field.diseaseCarryClass == "R" then
        how = tr("sf_inoc_class_R", "Survives on residue; ploughing buries most of it.")
    elseif field.diseaseCarryClass == "S" then
        how = tr("sf_inoc_class_S", "Survives in the soil for years; ploughing does not help.")
    end
    return string.format(tr("sf_inoc_line", "Inoculum: %s, %s. %s"), name, bandText, how)
end
