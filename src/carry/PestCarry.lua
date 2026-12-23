-- =========================================================
-- FS25 Soil & Fertilizer - pest carry-over between host crops (SF-A3, pest half)
-- =========================================================
-- Pest pressure grows only under a living host crop (the host step, HostStep.lua). When
-- the host ends, a crop-group share of the pressure stays in the field as a carry-over
-- (pestCarryAmount, pestCarryGroup) and the pressure goes to 0. The carry-over decays by
-- elapsed months, tillage between the harvest and the next host start lowers its tillage
-- factor (pestCarryTill), and the next host takes it: in full if it is of the same group,
-- PEST_CARRY.OTHER_GROUP_FRACTION of it otherwise (the carry-over then stays for a later
-- host). Crops in NON_CROP_NAMES (grass, catch crops) make no pest events.
--
-- Called from SoilFertilitySystem:_processOneDailyField (decay and the tillage factor
-- before the host step; the host rules in the pest block) and from the host step's
-- _tillShare (the after-tillage rule). Hangs methods on SoilFertilitySystem, so it loads
-- after src/carry/HostStep.lua. No file-level locals: some bars load many sources as one
-- chunk, and Lua 5.1 allows 200 locals in a chunk's main function.
-- =========================================================

-- The mulcher is a tillage class for the pest carry-over only: it shreds stalks on the
-- surface and buries no residue (surface 1.0, so the disease burial does not change).
-- _pestMulchShare adds to it only on maize, sorghum, sunflower or cotton stalks. As a
-- TILL_CLASSES share it is saved with the other shares and reset at each host start.
SoilFertilitySystem.TILL_CLASSES.mulch = { key = "tillMulch", surface = 1.0 }

--- True when the crop makes no pest events (grass, forage, catch crops).
function SoilFertilitySystem._pestIsNonCrop(crop)
    if crop == nil or crop == "" then return false end
    local ys = SoilConstants.YIELD_SENSITIVITY
    return ys ~= nil and ys.NON_CROP_NAMES ~= nil and ys.NON_CROP_NAMES[string.lower(crop)] == true
end

--- Host group of a crop: the PEST_CARRY group, or the crop's own lowercase name.
---@param crop string|nil
---@return string group ("other" when the crop is not known)
function SoilFertilitySystem:_pestGroupOf(crop)
    if crop == nil or crop == "" then return "other" end
    local key = string.lower(crop)
    local pc = SoilConstants.PEST_CARRY
    return (pc and pc.GROUP_OF and pc.GROUP_OF[key]) or key
end

--- Share of the pest pressure that stays in the field at the end of a host of this group.
function SoilFertilitySystem:_pestShareOf(group)
    local pc = SoilConstants.PEST_CARRY
    return (pc.SHARE and pc.SHARE[group]) or pc.DEFAULT_SHARE or 0.2
end

--- Tillage factor of the worked shares: the product over the tool classes of
--- 1 - w x (1 - F). A full plough gives 0.6, a 10% plough strip 0.96, plough then
--- disc 0.48. Shares are capped at 1, so a second pass of a class adds nothing.
---@return number factor 0 to 1
function SoilFertilitySystem:_pestTillFactor(field)
    local tf = SoilConstants.PEST_CARRY.TILL_FACTOR
    local f = 1.0
    for class, F in pairs(tf) do
        local cls = SoilFertilitySystem.TILL_CLASSES[class]
        local w = cls and math.max(0, math.min(1, (field and field[cls.key]) or 0)) or 0
        if w > 0 then f = f * (1 - w * (1 - F)) end
    end
    return f
end

--- The carry-over in points as it acts on the next host: amount x tillage factor.
---@return number points (0 when there is none)
function SoilFertilitySystem:_pestCarryEffective(field)
    if not field then return 0 end
    if field.pestCarryAmount ~= nil then
        return field.pestCarryAmount * (field.pestCarryTill or 1)
    end
    -- A client holds only the synced effective value.
    return field.pestCarry or 0
end

function SoilFertilitySystem._pestClearCarry(field)
    field.pestCarryAmount, field.pestCarryGroup, field.pestCarryTill = nil, nil, nil
end

--- After-tillage rule (called by _tillShare): the carry-over keeps the lowest tillage
--- factor reached since it was made (the shares reset at each host start).
---@return boolean lowered
function SoilFertilitySystem:_pestAfterTill(field)
    if field and field.pestCarryAmount ~= nil then
        local before = field.pestCarryTill or 1
        field.pestCarryTill = math.min(before, self:_pestTillFactor(field))
        return field.pestCarryTill < before
    end
    return false
end

--- Mulcher share (tool class "mulch"): only on stalks of the MULCH_GROUPS crops that
--- are in the ground now: the stored host crop, or with no host the last harvested crop.
---@param share number worked share of the field in this tick (0 to 1)
---@return boolean lowered  true when the carry-over's tillage factor went down
function SoilFertilitySystem:_pestMulchShare(field, share)
    if not field or not share or share <= 0 then return false end
    local groups = SoilConstants.PEST_CARRY.MULCH_GROUPS
    local stalks = (field.hostLive == true) and field.hostCrop or field.lastCrop
    if stalks == nil or not groups[self:_pestGroupOf(stalks)] then return false end
    local before = field.pestCarryTill
    self:_tillShare(field, "mulch", share)
    return before ~= nil and (field.pestCarryTill or 1) < before
end

--- Decay of the carry-over by elapsed months (half-life PEST_CARRY.HALF_LIFE_MONTHS).
--- Runs before the host step of the pass, so a carry-over made later in the pass does
--- not take the gap. A carry-over below DROP_BELOW points is removed.
---@param months number elapsed game months since the last decay (field._carryMonths)
function SoilFertilitySystem:_pestCarryDecay(field, months)
    if not field or field.pestCarryAmount == nil then return end
    local pc = SoilConstants.PEST_CARRY
    if months and months > 0 then
        field.pestCarryAmount = field.pestCarryAmount * (0.5 ^ (months / pc.HALF_LIFE_MONTHS))
    end
    if self:_pestCarryEffective(field) < (pc.DROP_BELOW or 0.05) then
        SoilFertilitySystem._pestClearCarry(field)
    end
end

--- Pest pressure 0 on the field and on every cell of its zone store. The insecticide
--- protection ends too, unless it was given to a crop sown since the harvest: a crop is
--- sown (sownAfterEnd, which the host step keeps at the end for a crop drilled after the
--- cut) and the protection was granted on or after that sowing day.
function SoilFertilitySystem._pestZero(field)
    field.pestPressure = 0
    field.pestGeneralist = 0          -- SF-A3 pest growth: the generalist part goes with it
    field._pestZeroed = true   -- the daily pass repaints the pest map (_pestRepaintMap)
    local forNewCrop = field.sownAfterEnd == true and field.insecticideGrantDay ~= nil
        and field.pestSowDay ~= nil and field.insecticideGrantDay >= field.pestSowDay
    if not forNewCrop then
        field.insecticideMonthsLeft = 0   -- SF-A3 pest growth: the residual (days are derived)
        field.insecticideDaysLeft = 0
    end
    if field.zoneData then
        for _, cell in pairs(field.zoneData) do cell.pestPressure = 0 end
    end
end

--- Turn the field's pest pressure into a carry-over of the crop's group, then set the
--- pressure to 0. The new carry-over takes the tillage factor of the shares since the
--- last host start, so a pass made between the harvest and the host end counts. One
--- carry-over per field: of an old one and the new one, the larger effective amount stays.
---@param till number|nil the tillage factor to use (the pass takes it before the host
---        step, because a host start in the same pass resets the shares); nil = now
function SoilFertilitySystem:_pestMakeCarry(field, crop, till)
    local group = self:_pestGroupOf(crop)
    local amount = (field.pestPressure or 0) * self:_pestShareOf(group)
    till = till or self:_pestTillFactor(field)
    if amount * till > self:_pestCarryEffective(field) then
        field.pestCarryAmount = amount
        field.pestCarryGroup  = group
        field.pestCarryTill   = till
    end
    SoilFertilitySystem._pestZero(field)
    if field.pestCarryAmount ~= nil
       and self:_pestCarryEffective(field) < (SoilConstants.PEST_CARRY.DROP_BELOW or 0.05) then
        SoilFertilitySystem._pestClearCarry(field)
    end
end

--- Rule 1, host end: the ended crop makes the carry-over (crops in NON_CROP_NAMES make
--- no pest events).
---@param till number|nil the tillage factor taken before the host step
function SoilFertilitySystem:_pestHostEnd(field, crop, till)
    if not field or crop == nil then return end
    if SoilFertilitySystem._pestIsNonCrop(crop) then
        -- Grass or a catch crop ends: its pressure goes, with no carry-over (the level
        -- rule would otherwise give it the group of an older lastCrop).
        if (field.pestPressure or 0) > 0 then SoilFertilitySystem._pestZero(field) end
        return
    end
    self:_pestMakeCarry(field, crop, till)
end

--- Rule 2, host start: a host of the carry-over's group takes it in full and uses it
--- up (into the field's own population); a host of another group takes
--- OTHER_GROUP_FRACTION of it into pestGeneralist as well as pestPressure (SF-A3 pest
--- growth: soil generalists that do not multiply and that a foliar spray does not
--- reach) and leaves it.
--- The insecticide protection is not cleared here: the host end clears the old crop's
--- protection, and with no host only a crop sown since the harvest can be sprayed, so a
--- protection that is left at a host start was given to the new crop.
function SoilFertilitySystem:_pestHostStart(field, crop)
    if not field or crop == nil or SoilFertilitySystem._pestIsNonCrop(crop) then return end
    if field.pestCarryAmount == nil then return end
    local eff = self:_pestCarryEffective(field)
    if self:_pestGroupOf(crop) == field.pestCarryGroup then
        field.pestPressure = math.max(field.pestPressure or 0, eff)
        SoilFertilitySystem._pestClearCarry(field)
    else
        local frac = SoilConstants.PEST_CARRY.OTHER_GROUP_FRACTION or 0.2
        local own = math.max(0, (field.pestPressure or 0) - (field.pestGeneralist or 0))
        field.pestGeneralist = math.max(field.pestGeneralist or 0, eff * frac)
        field.pestPressure = math.min(100, own + field.pestGeneralist)
    end
end

--- Rule 3, level rule: no stored host and a pest pressure above 0 (an old save, a
--- console value, or the setting turned on again on a field with no crop) makes a
--- carry-over of lastCrop's group. A pressure on a field with a crop stays with it.
--- Only after a host read said "no host" (hostLive false): a field whose host was never
--- read (hostLive nil) keeps its pressure until its first read.
function SoilFertilitySystem:_pestLevelRule(field)
    if not field or field.hostLive ~= false then return end
    if (field.pestPressure or 0) <= 0 then return end
    if SoilFertilitySystem._pestIsNonCrop(field.lastCrop) then
        -- Grass or a catch crop makes no pest event: the pressure goes, with no carry-over.
        SoilFertilitySystem._pestZero(field)
        return
    end
    self:_pestMakeCarry(field, field.lastCrop)
end

--- Now, for the order of an insecticide grant and a sowing: the monotonic day plus the
--- share of the day that has passed.
function SoilFertilitySystem:_pestNow()
    local env = g_currentMission and g_currentMission.environment
    local dayTime = (env and env.dayTime) or 0
    return self:_currentMonotonicDay() + math.max(0, math.min(1, dayTime / 86400000))
end

--- The pest value map after a host end or the level rule: the field polygon at the
--- field's display value (0). The daily mirror moves the map only by the change of the
--- field value, and the value-map filter skips pixels below that change, so spots that
--- a spray or the SF-19 spread left would stay on a field with no crop.
function SoilFertilitySystem:_pestRepaintMap(fieldId, field)
    if type(self.vmAvailable) ~= "function" or not self:vmAvailable() then return end
    local verts = self:_getFieldPolyVerts(fieldId, field)
    if not verts then return end
    local disp = self:_vmDisplayValues(field)
    self.valueMaps:paintPolygon("pestPressure", verts, disp.pestPressure)
    if field._vmDisp then field._vmDisp.pestPressure = disp.pestPressure end
end

--- Insecticide acts only on a host: a stored living host, or a crop (not grass or a catch
--- crop) sown since the last host end. A field whose host was never read (no daily pass yet, an old save) can
--- be sprayed as before; it grows no pest pressure until its first read.
---@return boolean
function SoilFertilitySystem:_pestTreatable(field)
    if not field then return false end
    if field.hostLive ~= false then return true end
    -- Sown grass or a catch crop is no pest host: it never starts one.
    return field.sownAfterEnd == true and not SoilFertilitySystem._pestIsNonCrop(field.sownCrop)
end

--- One field update to the clients after a tillage change (server, multiplayer only),
--- at most once every 5 s per field: the throttle the tillage passes use.
function SoilFertilitySystem:_broadcastTillThrottled(fieldId, field)
    if g_server and g_currentMission and g_currentMission.missionDynamicInfo
       and g_currentMission.missionDynamicInfo.isMultiplayer and SoilFieldUpdateEvent then
        local now = g_currentMission.time or 0
        if not self._tillBroadcastTime then self._tillBroadcastTime = {} end
        local last = self._tillBroadcastTime[fieldId] or 0
        if (now - last) >= 5000 then
            self._tillBroadcastTime[fieldId] = now
            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, field)
        end
    end
end

-- =========================================================
-- Save and load (soilData.xml and the StateLedger table)
-- =========================================================
-- The mulcher share is a TILL_CLASSES share: the host step saves it. An old save has
-- none of these: no carry-over, and the level rule turns a saved pressure on a field with
-- no host into one.

function SoilFertilitySystem:_pestSaveXML(xmlFile, fieldKey, field)
    if field.insecticideGrantDay ~= nil then
        setXMLFloat(xmlFile, fieldKey .. "#insecticideGrantDay", field.insecticideGrantDay)
    end
    if field.pestSowDay ~= nil then setXMLFloat(xmlFile, fieldKey .. "#pestSowDay", field.pestSowDay) end
    if field.pestCarryAmount ~= nil then
        setXMLFloat(xmlFile, fieldKey .. "#pestCarryAmount", field.pestCarryAmount)
        setXMLString(xmlFile, fieldKey .. "#pestCarryGroup", field.pestCarryGroup or "other")
        setXMLFloat(xmlFile, fieldKey .. "#pestCarryTill", field.pestCarryTill or 1)
    end
end

function SoilFertilitySystem:_pestLoadXML(xmlFile, fieldKey, f)
    f.insecticideGrantDay = getXMLFloat(xmlFile, fieldKey .. "#insecticideGrantDay")
    f.pestSowDay = getXMLFloat(xmlFile, fieldKey .. "#pestSowDay")
    local amount = getXMLFloat(xmlFile, fieldKey .. "#pestCarryAmount")
    if amount ~= nil then
        f.pestCarryAmount = math.max(0, amount)
        f.pestCarryGroup = getXMLString(xmlFile, fieldKey .. "#pestCarryGroup") or "other"
        f.pestCarryTill = math.max(0, math.min(1, getXMLFloat(xmlFile, fieldKey .. "#pestCarryTill") or 1))
    end
end

function SoilFertilitySystem:_pestToTable(field, e)
    e.insecticideGrantDay = field.insecticideGrantDay
    e.pestSowDay = field.pestSowDay
    if field.pestCarryAmount ~= nil then
        e.pestCarryAmount = field.pestCarryAmount
        e.pestCarryGroup = field.pestCarryGroup or "other"
        e.pestCarryTill = field.pestCarryTill or 1
    end
end

function SoilFertilitySystem:_pestFromTable(e, f)
    f.insecticideGrantDay = tonumber(e.insecticideGrantDay)
    f.pestSowDay = tonumber(e.pestSowDay)
    local amount = tonumber(e.pestCarryAmount)
    if amount ~= nil then
        f.pestCarryAmount = math.max(0, amount)
        f.pestCarryGroup = type(e.pestCarryGroup) == "string" and e.pestCarryGroup or "other"
        f.pestCarryTill = math.max(0, math.min(1, tonumber(e.pestCarryTill) or 1))
    end
end
