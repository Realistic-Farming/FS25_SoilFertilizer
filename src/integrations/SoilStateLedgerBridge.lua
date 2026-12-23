-- =========================================================
-- FS25 Realistic Soil & Fertilizer - StateLedger bridge
-- =========================================================
-- Author: TisonK
-- =========================================================
-- Optional bridge to FS25_StateLedger. SoilFertilizer ships standalone, so this
-- is strictly delegate-when-present:
--   * StateLedger installed  -> the master save file is the LOAD source of truth
--     (soilData.xml is still written every save as a safety copy, so removing the
--     ledger later never loses data).
--   * StateLedger absent     -> nothing changes; soilData.xml is primary as always.
--
-- On the first load after installing the ledger onto an existing save, the ledger
-- has no soil block yet (deserialize delivers nil), so loadSoilData falls back to
-- importing the existing soilData.xml. From then on the ledger carries the state.
--
-- The cross-mod handle is g_currentMission.stateLedger (the bare g_stateLedger
-- global is only visible inside StateLedger's own mod environment). Registration
-- is order-independent: StateLedger delivers our deserialize exactly once, whether
-- we register before or after it parses the master file.
-- =========================================================

SoilStateLedgerBridge = SoilStateLedgerBridge or {}

-- Provisional module id. This is the persistence KEY inside the master file, so it
-- must be locked with Design before any release (a later rename orphans saved
-- soil data). Matches StateLedger's <Mod>_<Thing> example convention.
SoilStateLedgerBridge.MODULE_ID = "SoilFertilizer_Soil"
SoilStateLedgerBridge.SCHEMA    = 1

SoilStateLedgerBridge.active       = false   -- ledger present and we registered
SoilStateLedgerBridge.delivered    = false   -- deserialize has fired (once)
SoilStateLedgerBridge.pendingState = nil     -- cached table from deserialize (nil = new/no block)

-- Compose the full soil state: soil system fields + FieldSentry + lastSeenVersion.
-- Mirrors exactly what saveSoilData writes into soilData.xml.
function SoilStateLedgerBridge.buildState(mgr)
    local out = { schema = SoilStateLedgerBridge.SCHEMA }
    if mgr~=nil and mgr.treatmentCoverageDisposition=='HELD' then
        local conflict=mgr.treatmentCoverageConflict
        if type(conflict)~='table' or SoilTreatmentCoverageSave==nil then error('COVERAGE_HELD',0) end
        if conflict.holdCareer~=nil and (conflict.holdCareer~=mgr.treatmentCareerId
            or conflict.holdGeneration~=mgr.treatmentGeneration) then error('COVERAGE_FOREIGN_HOLD_SCOPE',0) end
        if type(conflict.records)=='table' then
            local records={}
            local count=0
            for k in pairs(conflict.records) do
                if type(k)~='number' or k<1 or k%1~=0 then error('COVERAGE_HELD',0) end
                count=count+1
            end
            for i,record in ipairs(conflict.records) do
                if type(record)~='table' or SoilTreatmentCoverageSave.decode(record,record.career,record.generation)~='OK' then
                    error('COVERAGE_HELD',0)
                end
                records[i]=record
            end
            if #records<2 or #records~=count or #records~=#conflict.records then error('COVERAGE_HELD',0) end
            out.treatmentCoverageConflicts=records
        else
        local copy=SoilTreatmentCoverageSave.encode(conflict.copy,mgr.treatmentCareerId,mgr.treatmentGeneration)
        if copy==nil then error('COVERAGE_HELD',0) end
        if conflict.electedAbsent==true and conflict.elected==nil then
            out.treatmentCoverageElectedAbsent=true
            out.treatmentCoverageConflicts={copy}
        else
            local disp=SoilTreatmentCoverageSave.decode(conflict.elected,conflict.elected.career,conflict.elected.generation)
            if disp~='OK' then error('COVERAGE_HELD',0) end
            out.treatmentCoverageConflicts={conflict.elected,copy}
        end
        end
    end
    if mgr~=nil and mgr.treatmentCoverageLedgers~=nil then
        if SoilTreatmentCoverageSave==nil then error('COVERAGE_CODEC_MISSING',0) end
        local record,why=SoilTreatmentCoverageSave.encode(mgr.treatmentCoverageLedgers,
            mgr.treatmentCareerId,mgr.treatmentGeneration)
        if record==nil then error('COVERAGE_WRITE_'..tostring(why),0) end
        out.treatmentCoverage=record
    end
    if mgr ~= nil and mgr.soilSystem ~= nil and mgr.soilSystem.getSoilStateTable ~= nil then
        out.soil = mgr.soilSystem:getSoilStateTable()
    end
    -- Treatment operations travel in the elected block as well as the XML safety copy, through
    -- the SAME encoder, so the two backends cannot disagree about a transaction.
    if SoilTreatmentOperation ~= nil and mgr ~= nil then
        -- A payload we could not read is carried forward VERBATIM rather than dropped: HELD and
        -- ABSENT are different answers and a save must not turn one into the other.
        -- The scope is the career being saved. A held record is only written back into the
        -- career and generation it was read from, so restoring an earlier career cannot import
        -- a later one's operations.
        local payload, carried = SoilTreatmentOperation.payloadToWrite(
            mgr.treatmentOps, mgr.treatmentOpsHeld, mgr.treatmentCareerId, mgr.treatmentGeneration)
        if payload == nil and carried == "LIVE_AND_HELD_HISTORY_UNREPRESENTABLE" then
            error(carried, 0)
        end
        if payload ~= nil then out.treatmentOps = payload end
        -- BOTH SIDES OF A DIVERGENCE travel in the block, each verbatim and in its own slot.
        -- Writing only the primary is what lost the original XML pass after buildState
        -- (WORK-20261210-CHARLIE-DIVERGENT-PAIR-RETENTION).
        if payload ~= nil and carried == true then
            local slot = mgr.treatmentOpsHeld
            local extras = type(slot) == "table" and slot.extras or nil
            if type(extras) == "table" and #extras > 0 then
                local kept = {}
                for i = 1, #extras do kept[i] = SoilTreatmentOperation.carryHeld(extras[i]) end
                out.treatmentOpsConflicts = kept
            end
        end
        if payload == nil and carried ~= nil and carried ~= false and SoilLogger ~= nil then
            -- carried is the refusal reason here, not a flag. A held record that is not carried
            -- must be said out loud rather than dropped in silence.
            SoilLogger.warning("buildState: held treatment record not carried (%s)",
                tostring(carried))
        end
    end
    if FieldSentry_API ~= nil and FieldSentry_API.getStateTable ~= nil then
        out.fieldSentry = FieldSentry_API.getStateTable()
    end
    -- [SF-53 One Ground] Growth-credit small metadata mirrors through the ledger
    -- like the rest of the soil block (brief 3.8: "the same normalized table
    -- nested in SoilStateLedgerBridge.buildState when the optional ledger
    -- exists"). No per-cell list; the dense truth is the two GRLE files.
    if mgr ~= nil and mgr.growthCredit ~= nil and type(mgr.growthCredit.getStateTable) == 'function' then
        out.growthCredit = mgr.growthCredit:getStateTable()
    end
    -- [SF-78 One Ground] Growth-block hold metadata mirrors the same way; no
    -- per-cell list, the dense capture truth is the two GRLE files.
    if mgr ~= nil and mgr.growthBlock ~= nil and type(mgr.growthBlock.getStateTable) == 'function' then
        out.growthBlock = mgr.growthBlock:getStateTable()
    end
    -- [SF-14 One Ground] Zone-yield receipt/fallback metadata mirrors the same
    -- way; no per-cell list, the dense capture truth is the yieldEfficiency GRLE.
    if mgr ~= nil and mgr.zoneYield ~= nil and type(mgr.zoneYield.getStateTable) == 'function' then
        out.zoneYield = mgr.zoneYield:getStateTable()
    end
    out.lastSeenVersion = (mgr ~= nil and mgr.lastSeenVersion) or ""
    -- [CD-15 1b] The local disease header, the same one saveSoilData writes into soilData.xml
    -- (brief :85: one extensions.cd15Disease header in the selected backend, never the cells).
    if CD15Save ~= nil and CD15Save.current ~= nil then
        local okCd, header = pcall(CD15Save.current.headerForSave, CD15Save.current)
        if okCd and header ~= nil then out.extensions = { cd15Disease = CD15Save.copyHeader(header) } end
    end
    return out
end

-- Apply the cached ledger state into the manager. Returns true if a real block was
-- applied, false when there is nothing to apply (new save / no block yet).
-- [SF-79] xmlRootMarked is the root #sf79PHSchema of the soilData.xml safety copy,
-- read by loadSoilData. Every ledger snapshot written before #982 lacks the key,
-- so on this path "absent" cannot mean "unmarked"; the safety copy those same
-- builds did write carries the answer, and it travels alongside the block here.
function SoilStateLedgerBridge.applyState(mgr, xmlRootMarked)
    local data = SoilStateLedgerBridge.pendingState
    if type(data) ~= "table" or mgr == nil then return false end

    local save = SoilFineGridSave
    local appliedSoil, sourceFields, loadedFields, sourceRoster, appliedRoster, expected
    local system = mgr.soilSystem
    -- Treatment operations come from the ELECTED block, which is the load authority here. They
    -- are validated DETACHED before anything is adopted, and the XML safety copy is never merged
    -- on top of them. ABSENT is a genuine old block; HELD is not adopted as a working store;
    -- UNKNOWN is adopted so its outstanding operations can be seen and resolved, never consumed.
    if SoilTreatmentOperation ~= nil then
        -- THE SCOPE MUST EXIST BEFORE THIS DECODES. loadSoilData resolves it from the safety copy
        -- just before calling here, which is where the committed generation lives. This is the
        -- belt and braces for any other route into applyState: without a career, decode used to
        -- skip its own check and slot 7 adopted slot 99's history, and quarantine could not stamp
        -- a refused record so it vanished at the next snapshot (George,
        -- RESULT-20261210-GEORGE-TREATMENT-LEDGER-COLD-RECOVERY).
        if mgr.treatmentCareerId == nil and type(mgr.resolveTreatmentScope) == "function" then
            local okScope, career, generation = pcall(mgr.resolveTreatmentScope, mgr, nil)
            if okScope then mgr.treatmentCareerId, mgr.treatmentGeneration = career, generation end
        end
        local disp, store, why = SoilTreatmentOperation.decode(
            rawget(data, "treatmentOps"), mgr.treatmentCareerId, mgr.treatmentGeneration)
        local raw = rawget(data, "treatmentOps")
        -- Histories retained ALONGSIDE the primary: either carried in the block from a previous
        -- unresolved save, or added below when this load finds the two backends disagreeing.
        local treatmentExtras = nil
        do
            local carriedConflicts = rawget(data, "treatmentOpsConflicts")
            if type(carriedConflicts) == "table" and #carriedConflicts > 0 then
                treatmentExtras = carriedConflicts
            end
        end

        -- INSPECT BOTH HISTORIES BEFORE DECLARING LEGACY ABSENCE.
        -- BUILD-20261210-CHARLIE-SAFETY-COPY-CONFLICT (George): a completed spray was saved to
        -- XML, then an elected block with no treatmentOps was cold loaded. The block is the load
        -- authority, so its silence read as ABSENT, the manager kept nothing, and the next
        -- ordinary save erased the only receipt of that spray.
        --
        -- ABSENT is a positive claim that this career never treated anything. One source being
        -- silent is not evidence for it while the other holds a record. So:
        --   elected absent + safety copy absent  -> genuine legacy absence
        --   elected absent + safety copy present -> the two DISAGREE, which is held, and the
        --                                           safety copy's record is quarantined so the
        --                                           next save preserves rather than erases it
        --   elected present + safety copy absent -> NOT a conflict. A copy's silence is not
        --                                           evidence and the elected block is authority.
        -- Contents are deliberately NOT compared: both are written from the same store in the
        -- same save, so a count difference means an interrupted write, and comparing them would
        -- manufacture conflicts out of ordinary interruptions. Career and generation disagreement
        -- IS compared, because that is identity rather than contents.
        if type(mgr._readTreatmentSafetyCopy) == "function" then
            local okRead, copyDisp, copyRaw, copyWhy, copyKnown = pcall(mgr._readTreatmentSafetyCopy, mgr)
            local copyPresent = okRead and copyDisp ~= nil
                and copyDisp ~= SoilTreatmentOperation.DISPOSITION.absent
                and type(copyRaw) == "table"
            if disp == SoilTreatmentOperation.DISPOSITION.absent and copyPresent then
                disp = SoilTreatmentOperation.DISPOSITION.held
                why = "LEDGER_ABSENT_XML_PRESENT"
                store = nil
                raw = copyRaw
                if SoilLogger ~= nil then
                    SoilLogger.warning(
                        "applyState: the elected block has no treatment history but the safety copy does (%s); holding both rather than erasing the record",
                        tostring(copyWhy))
                end
            elseif copyPresent and type(raw) == "table" then
                -- BOTH SIDES HOLD A HISTORY, so compare the actual receipts.
                -- WORK-20261210-CHARLIE-SAME-SLOT-AND-DIVERGENT-RECEIPTS: "Compare the actual
                -- receipt histories even when their labels or counts match. An interrupted save
                -- is precisely when one side may have recorded a completed pass the other side
                -- lacks." I had argued for not comparing, on the grounds that a difference means
                -- an interrupted write. That was the wrong conclusion from the right observation:
                -- an interruption is when they genuinely differ, so it is the case that most
                -- needs catching. Equal counts with different ids would pass a count check too.
                --
                -- Divergence is HELD. Nothing picks a winner by count and nothing merges: merging
                -- would invent a history neither source recorded, and preferring the longer one
                -- would prefer whichever save got further.
                local same, diffWhy = SoilTreatmentOperation.sameHistory(raw, copyRaw)
                if not same then
                    disp = SoilTreatmentOperation.DISPOSITION.held
                    why = "HISTORIES_DIVERGE_" .. tostring(diffWhy)
                    store = nil
                    -- RETAIN BOTH SIDES. Keeping only the elected one is what lost the original
                    -- XML pass after the next save and buildState
                    -- (WORK-20261210-CHARLIE-DIVERGENT-PAIR-RETENTION). The elected block is the
                    -- primary only because something has to be written first; neither is applied
                    -- and neither is preferred.
                    --
                    -- APPENDED, never assigned over the top. WORK-20261210-CHARLIE-SECOND-ELECTED-
                    -- LOAD: on a second elected load the block already carries the retained
                    -- history, and replacing the list with { copyRaw } threw that away and put
                    -- the safety copy's PRIMARY in its place, which is the same pass as the
                    -- elected primary. Brian saw exactly that: "the first extra is now the
                    -- primary", and the original id was then gone from the next save. A copy of
                    -- the carried list is appended to, so the ledger block's own table is not
                    -- mutated, and quarantine rejects a history whose operation ids it already
                    -- holds, so adding a duplicate here is harmless.
                    local merged = {}
                    for n = 1, #(treatmentExtras or {}) do merged[n] = treatmentExtras[n] end
                    merged[#merged + 1] = copyRaw
                    treatmentExtras = merged
                    if SoilLogger ~= nil then
                        SoilLogger.warning(
                            "applyState: the elected block and the safety copy record different treatment histories (%s); holding both, picking neither",
                            tostring(diffWhy))
                    end
                end
            end
            if okRead and copyKnown==false then
                disp,store,why=SoilTreatmentOperation.DISPOSITION.held,nil,'XML_SHAPE_UNVERIFIED'
            end
        end
        -- A previously retained conflict stays unresolved even when this save's primary
        -- and safety copy now agree. Agreement cannot decide which retained history is true.
        if type(treatmentExtras)=='table' and next(treatmentExtras)~=nil then
            disp,store,why=SoilTreatmentOperation.DISPOSITION.held,nil,'HISTORIES_DIVERGE_RETAINED'
        end
        mgr.treatmentOpsDisposition, mgr.treatmentOpsReason = disp, why
        if SoilTreatmentCoverageSave~=nil then
            local coverage=rawget(data,'treatmentCoverage')
            local cd,ledgers,cwhy
            if coverage==nil then cd='ABSENT'
            else cd,ledgers,cwhy=SoilTreatmentCoverageSave.decode(coverage,mgr.treatmentCareerId,mgr.treatmentGeneration) end
            local previous=rawget(data,'treatmentCoverageConflicts')
            if type(previous)=='table' and #previous>2 then
                local valid=true
                local count=0
                for k in pairs(previous) do
                    if type(k)~='number' or k<1 or k%1~=0 then valid=false end
                    count=count+1
                end
                if count~=#previous then valid=false end
                for _,record in ipairs(previous) do
                    if type(record)~='table' or SoilTreatmentCoverageSave.decode(record,record.career,record.generation)~='OK' then valid=false;break end
                end
                if valid then
                    mgr.treatmentCoverageConflict={records=previous,holdCareer=mgr.treatmentCareerId,holdGeneration=mgr.treatmentGeneration}
                    cd,ledgers,cwhy='HELD',nil,'CONFLICT'
                else cd,ledgers,cwhy='HELD',nil,'CONFLICT_INVALID' end
            end
            if type(previous)=='table' and #previous==1 and rawget(data,'treatmentCoverageElectedAbsent')==true then
                local state,copy=SoilTreatmentCoverageSave.decode(previous[1],mgr.treatmentCareerId,mgr.treatmentGeneration)
                if state=='OK' then
                    mgr.treatmentCoverageConflict={electedAbsent=true,copy=copy}
                    cd,ledgers,cwhy='HELD',nil,'CONFLICT'
                else cd,ledgers,cwhy='HELD',nil,'CONFLICT_INVALID' end
            end
            if type(previous)=='table' and #previous==2 then
                local first=previous[1]
                local ea=type(first)=='table' and SoilTreatmentCoverageSave.decode(first,first.career,first.generation)
                local eb,copy=SoilTreatmentCoverageSave.decode(previous[2],mgr.treatmentCareerId,mgr.treatmentGeneration)
                if ea=='OK' and eb=='OK' then
                    mgr.treatmentCoverageConflict={elected=previous[1],copy=copy,holdCareer=mgr.treatmentCareerId,holdGeneration=mgr.treatmentGeneration}
                    cd,ledgers,cwhy='HELD',nil,'CONFLICT'
                else cd,ledgers,cwhy='HELD',nil,'CONFLICT_INVALID' end
            end
            local copyStatus,copyLedgers='UNAVAILABLE',nil
            if type(mgr._readCoverageSafetyCopy)=='function' then
                local ok,s,l=pcall(mgr._readCoverageSafetyCopy,mgr)
                if ok then copyStatus,copyLedgers=s,l end
            end
            -- A safety copy can contain a fourth independent history. Keep it
            -- rather than overwriting it with the three elected conflict rows.
            local held=mgr.treatmentCoverageConflict
            if cwhy=='CONFLICT' and type(held)=='table' and type(held.elected)=='table'
                and type(held.copy)=='table' and copyStatus=='OK' then
                local prior=SoilTreatmentCoverageSave.encode(held.copy,mgr.treatmentCareerId,mgr.treatmentGeneration)
                local latest=SoilTreatmentCoverageSave.encode(copyLedgers,mgr.treatmentCareerId,mgr.treatmentGeneration)
                if prior==nil or latest==nil then cd,ledgers,cwhy='HELD',nil,'COPY_UNVERIFIED'
                elseif not SoilTreatmentCoverageSave.sameRecords(held.elected,latest)
                    and not SoilTreatmentCoverageSave.sameRecords(prior,latest) then
                    held.records={held.elected,prior,latest}
                    held.elected,held.copy=nil,nil
                end
            end
            if cwhy=='CONFLICT' and type(held)=='table' and type(held.records)=='table' and copyStatus=='OK' then
                local copy=SoilTreatmentCoverageSave.encode(copyLedgers,mgr.treatmentCareerId,mgr.treatmentGeneration)
                if copy==nil then cd,ledgers,cwhy='HELD',nil,'COPY_UNVERIFIED'
                else
                    local found=false
                    for _,record in ipairs(held.records) do
                        if SoilTreatmentCoverageSave.sameRecords(record,copy) then found=true;break end
                    end
                    if not found then
                        local rows={}
                        for i,record in ipairs(held.records) do rows[i]=record end
                        rows[#rows+1]=copy
                        held.records=rows
                    end
                end
            end
            if cd=='HELD' and type(coverage)=='table' and copyStatus=='OK' then
                local foreign=SoilTreatmentCoverageSave.decode(coverage,coverage.career,coverage.generation)
                if foreign=='OK' then
                    mgr.treatmentCoverageConflict={elected=coverage,copy=copyLedgers,
                        holdCareer=mgr.treatmentCareerId,holdGeneration=mgr.treatmentGeneration}
                end
            end
            if copyStatus=='HELD' or copyStatus=='UNAVAILABLE'
                or (cd=='ABSENT' and copyStatus=='OK')
                or (cd=='OK' and copyStatus=='OK' and not SoilTreatmentCoverageSave.sameLedgers(
                    ledgers,copyLedgers,mgr.treatmentCareerId,mgr.treatmentGeneration)) then
                if cwhy~='CONFLICT' then
                    mgr.treatmentCoverageConflict={elected=coverage,electedAbsent=coverage==nil,copy=copyLedgers}
                end
                cd,ledgers,cwhy='HELD',nil,'SAFETY_COPY_UNVERIFIED_OR_DIFFERENT'
            end
            mgr.treatmentCoverageDisposition,mgr.treatmentCoverageLedgers,mgr.treatmentCoverageReason=cd,ledgers,cwhy
        end
        if disp == SoilTreatmentOperation.DISPOSITION.ok
            or disp == SoilTreatmentOperation.DISPOSITION.unknown then
            mgr.treatmentOps = store
            mgr.treatmentOpsHeld = nil
        else
            -- HELD: no store, so no authority, but the payload is quarantined so the next save
            -- re-emits it unchanged. ABSENT carries nothing, which keeps the two distinct.
            mgr.treatmentOps = nil
            mgr.treatmentOpsHeld = nil
            if disp == SoilTreatmentOperation.DISPOSITION.held and type(raw) == "table" then
                -- Stamped with the scope it was read under, so the next save can only put it
                -- back where it came from.
                mgr.treatmentOpsHeld = SoilTreatmentOperation.quarantine(
                    raw, mgr.treatmentCareerId, mgr.treatmentGeneration, treatmentExtras)
            end
        end
    end
    if system ~= nil and system.applySoilStateTable ~= nil then
        local soil = data.soil
        sourceFields = type(soil) == "table" and rawget(soil, "fields")
        if save and save.captureLegacyRoster then sourceRoster, expected = save.captureLegacyRoster(sourceFields) end
        local previousFields = system.fieldData
        local count
        count, loadedFields, appliedRoster = system:applySoilStateTable(soil, xmlRootMarked)
        if expected ~= nil and count == expected and loadedFields ~= previousFields and loadedFields == system.fieldData then
            appliedSoil = soil
        end
    end
    if FieldSentry_API ~= nil and FieldSentry_API.applyStateTable ~= nil then
        FieldSentry_API.applyStateTable(data.fieldSentry)
    end
    -- [SF-53 One Ground] Restore the growth-credit metadata block (nil-safe).
    if mgr.growthCredit ~= nil and type(mgr.growthCredit.applyStateTable) == 'function' then
        mgr.growthCredit:applyStateTable(data.growthCredit)
    end
    -- [SF-78 One Ground] Restore the growth-block hold metadata block (nil-safe).
    if mgr.growthBlock ~= nil and type(mgr.growthBlock.applyStateTable) == 'function' then
        mgr.growthBlock:applyStateTable(data.growthBlock)
    end
    -- [SF-14 One Ground] Restore the zone-yield receipt/fallback block (nil-safe).
    if mgr.zoneYield ~= nil and type(mgr.zoneYield.applyStateTable) == 'function' then
        mgr.zoneYield:applyStateTable(data.zoneYield)
    end
    mgr.lastSeenVersion = data.lastSeenVersion or ""
    -- [CD-15 1b] The local disease header of this backend (nil when the block has none).
    if CD15Save ~= nil then
        local ext = type(data.extensions) == "table" and data.extensions or nil
        CD15Save.noteLoadedHeader(CD15Save.headerFromTable(ext ~= nil and ext.cd15Disease or nil), "LEDGER")
    end
    if appliedSoil ~= nil then
        local function receiptCurrent()
            return SoilStateLedgerBridge.pendingState == data and rawget(data, "soil") == appliedSoil
                and rawget(appliedSoil, "fields") == sourceFields and mgr.soilSystem == system
                and system.fieldData == loadedFields and save == SoilFineGridSave
                and save.isLegacyRosterCurrent(sourceRoster, sourceFields, expected)
                and save.isLegacyRosterCurrent(appliedRoster, loadedFields, expected)
        end
        if receiptCurrent() then return true, appliedSoil, appliedRoster, receiptCurrent end
    end
    return true
end

-- True when the ledger is the source of truth for this load (present, registered,
-- and it delivered an actual block). When present but empty, loadSoilData imports
-- the existing soilData.xml instead.
function SoilStateLedgerBridge.hasLedgerState()
    return SoilStateLedgerBridge.active
        and SoilStateLedgerBridge.delivered
        and SoilStateLedgerBridge.pendingState ~= nil
end

local registration

function SoilStateLedgerBridge.pinLoadOwner(mission)
    local registered, bridge = registration, SoilStateLedgerBridge
    if registered == nil or registered.mission ~= mission then return nil end
    local owner = registered.owner
    local function current()
        return registration == registered and g_currentMission == mission and SoilStateLedgerBridge == bridge
            and bridge.active == true and (mission.stateLedger or g_stateLedger) == owner
    end
    if current() then return current end
end

local function hasNoSoilModule(xml, expectedVersion)
    if xml:getInt("RealisticFarming#saveVersion") ~= expectedVersion then return false end
    local count = xml:getInt("RealisticFarming#moduleCount")
    if type(count) ~= "number" or count < 0 or count % 1 ~= 0
        or xml:getNumOfElements("RealisticFarming.module") ~= count then return false end
    local seen = {}
    for i = 0, count - 1 do
        local name = xml:getString(string.format("RealisticFarming.module(%d)#name", i))
        if type(name) ~= "string" or name == "" or seen[name] or name == SoilStateLedgerBridge.MODULE_ID then
            return false
        end
        seen[name] = true
    end
    return true
end

-- StateLedger delivers nil both for genuine absence and for an unreadable
-- master. Verify the registered owner's read scope before authorizing XML.
function SoilStateLedgerBridge.emptyReadVerified(mission, expectedFreshDirectory)
    local registered = registration
    if registered == nil or registered.mission ~= mission then return false, "LEDGER_REGISTRATION_MISSING" end
    local owner, bridge = registered.owner, SoilStateLedgerBridge
    local info = mission.missionInfo
    local directory = info and info.savegameDirectory
    local freshDirectory = directory == nil and type(expectedFreshDirectory) == "string"
        and expectedFreshDirectory ~= ""
    if freshDirectory then
        local native = SoilNativeSave
        local boundary = native and native.current
        local identity = boundary and boundary.careerIdentity
        local resolver = type(FSCareerMissionInfo) == "table" and FSCareerMissionInfo.getSavegameDirectory
        local slot = info and info.savegameIndex
        if g_server == nil or g_currentMission ~= mission or info == nil or info.isValid ~= false
            or type(expectedFreshDirectory) ~= "string" or expectedFreshDirectory == ""
            or type(slot) ~= "number" or slot < 1 or slot % 1 ~= 0
            or type(resolver) ~= "function" or info.getSavegameDirectory ~= resolver
            or type(boundary) ~= "table" or boundary.mission ~= mission or boundary.closed
            or boundary.attempt ~= nil or (boundary.mode ~= "OWN" and boundary.mode ~= "JOINED")
            or type(identity) ~= "table" or identity.info ~= info or identity.index ~= slot
            or type(identity.directory) ~= "string" then return false, "FRESH_NATIVE_IDENTITY_UNVERIFIED" end
        local resolvedOK, resolved = pcall(resolver, info, slot)
        local function normalized(path)
            if type(path) ~= "string" then return nil end
            return path:gsub("\\", "/"):gsub("/+$", "")
        end
        directory = normalized(expectedFreshDirectory)
        if not resolvedOK or directory == nil or directory == ""
            or normalized(resolved) ~= directory or normalized(identity.directory) ~= directory then
            return false, "FRESH_NATIVE_DIRECTORY_MISMATCH"
        end
    end
    local freshSaveFile
    if freshDirectory then
        -- The shipped StateLedger getter returns nil while the engine has not
        -- bound missionInfo.savegameDirectory. Its owning type exposes this
        -- stable filename contract; only use it for the exact native-pinned
        -- fresh directory, and only if the master is positively absent below.
        freshSaveFile = owner.SAVE_FILE
        if rawget(owner, "SAVE_FILE") ~= nil or freshSaveFile ~= "RealisticFarming_MasterState.xml" then
            return false, "FRESH_LEDGER_SAVE_FILE_CONTRACT_UNVERIFIED"
        end
    end
    local pathMethod, version, parsed = owner.getSaveFilePath, owner.loadedVersion, owner.parsedData
    local exists, xmlAPI = fileExists, XMLFile
    if type(directory) ~= "string" or directory == "" or type(pathMethod) ~= "function"
        or type(exists) ~= "function" or type(parsed) ~= "table" then
        return false, "LEDGER_EMPTY_READ_OWNER_UNAVAILABLE"
    end
    local function current()
        return registration == registered and g_currentMission == mission and mission.missionInfo == info
            and (freshDirectory and info.savegameDirectory == nil or not freshDirectory and info.savegameDirectory == directory)
            and (mission.stateLedger or g_stateLedger) == owner
            and owner.getSaveFilePath == pathMethod and owner.hasParsed == true
            and owner.parsedData == parsed and rawget(parsed, bridge.MODULE_ID) == nil
            and (not freshDirectory or rawget(owner, "SAVE_FILE") == nil and owner.SAVE_FILE == freshSaveFile)
            and owner.loadedVersion == version and SoilStateLedgerBridge == bridge
            and bridge.active == true and bridge.delivered == true and bridge.pendingState == nil
            and fileExists == exists and XMLFile == xmlAPI
    end
    if not current() then return false, "LEDGER_EMPTY_READ_SCOPE_CHANGED" end
    local gotPath, path = pcall(pathMethod, owner)
    if not gotPath then return false, "LEDGER_PATH_GETTER_FAILED" end
    if freshDirectory and path == nil then
        if freshSaveFile ~= "RealisticFarming_MasterState.xml" or info.savegameDirectory ~= nil
            or not current() then return false, "FRESH_LEDGER_SAVE_FILE_CONTRACT_CHANGED" end
        path = directory .. "/" .. freshSaveFile
    elseif path ~= directory .. "/RealisticFarming_MasterState.xml" then
        return false, freshDirectory and "FRESH_LEDGER_PATH_CONFLICT" or "LEDGER_PATH_CONFLICT"
    end
    if not current() then return false, "LEDGER_EMPTY_READ_SCOPE_CHANGED" end
    local checked, present = pcall(exists, path)
    if not checked or not current() then return false, "LEDGER_MASTER_PROBE_UNVERIFIED" end
    if freshDirectory then
        if present ~= false then return false, "FRESH_LEDGER_MASTER_PRESENT_OR_UNKNOWN" end
        return version == nil and next(parsed) == nil, "FRESH_LEDGER_EMPTY_MASTER_NOT_VERIFIED"
    end
    if present == false then return version == nil end
    if present ~= true or version ~= 1 or type(xmlAPI) ~= "table" then return false, "LEDGER_MASTER_UNREADABLE" end

    local open = xmlAPI.loadIfExists
    if type(open) ~= "function" then return false end
    local opened, xml = pcall(open, "soilLedgerOriginal", path)
    if not opened or xml == nil or xml == 0 then return false end
    local inspected, empty = pcall(hasNoSoilModule, xml, version)
    local closed, result = pcall(function() return xml:delete() end)
    local verified = inspected and empty and closed and result ~= false
        and xmlAPI.loadIfExists == open and current()
    return verified, verified and nil or "LEDGER_MASTER_CONTENT_UNVERIFIED"
end

-- Register with StateLedger if present. Called at loadMission00Finished, after the
-- ledger has published its g_currentMission handle (Mission00.load).
function SoilStateLedgerBridge.register(mgr)
    -- Reset per-load so a map swap / reload starts clean.
    registration = nil
    SoilStateLedgerBridge.active       = false
    SoilStateLedgerBridge.delivered    = false
    SoilStateLedgerBridge.pendingState = nil

    local mission = g_currentMission
    local ledger = (mission ~= nil and mission.stateLedger) or g_stateLedger
    if ledger == nil then
        SoilLogger.info("StateLedger not detected; soil data uses its own soilData.xml")
        return
    end
    if mgr == nil then return end

    local ok, err = pcall(function()
        return ledger:registerModule(SoilStateLedgerBridge.MODULE_ID, {
            serialize = function()
                -- A soil system that never started this session (the mod is off in the settings), or whose
                -- saved scalar data was never resolved (a state the scalar writer also refuses to write over),
                -- holds no loaded soil state: building from it would replace the saved block with an empty one.
                -- Preserve any delivered block and leave the field absent when none was delivered.
                local soil = mgr.soilSystem
                local idle = type(soil) == "table" and soil.isInitialized == false
                local states = type(SoilFertilityManager) == "table" and SoilFertilityManager.LOAD_STATE or nil
                local unresolved = states ~= nil and mgr.soilLoadState ~= nil
                    and mgr.soilLoadState ~= states.NONE and mgr.soilLoadState ~= states.VALID
                if idle or unresolved then
                    local kept = SoilStateLedgerBridge.pendingState
                    if type(kept) == "table" then return kept end
                    return nil
                end
                return SoilStateLedgerBridge.buildState(mgr)
            end,
            deserialize = function(data)
                SoilStateLedgerBridge.delivered    = true
                SoilStateLedgerBridge.pendingState = data   -- nil on a brand-new save
            end,
        })
    end)

    if ok and err ~= false then
        registration = { mission = mission, owner = ledger }
        SoilStateLedgerBridge.active = true
        SoilLogger.info("Registered with StateLedger as '%s' (soilData.xml kept as safety copy)",
            SoilStateLedgerBridge.MODULE_ID)
    else
        SoilLogger.warning("StateLedger registration failed: %s (falling back to soilData.xml)", tostring(err))
    end
end
