-- =========================================================
-- FS25 Soil & Fertilizer - shared host step (disease and pest carry-over, #1210)
-- =========================================================
-- Disease and pest pressure need a living host crop. This module finds the host from
-- the ground, once per field per daily pass, and gives the disease and pest rules one
-- event record:
--   { ended = crop or nil, started = crop or nil, pendingEnd = true or nil }
-- Crop names are lowercase fruit names.
--
-- The host read counts pixels over every engine field polygon of the farmland, per
-- fruit and growth state. Per fruit: a DensityMapModifier on the fruit's own data plane
-- (getDataPlaneInfo), the fruit type filter (getFilter) and one EQUAL state filter per
-- state. Each state class:
--   * a state in the fruit's cutStates is CUT, also when it is the wheel state
--     (a tractor track in growing wheat becomes state 10, the wheat cut state);
--   * the fruit's witheredState is WITHERED;
--   * any other state above 0 is LIVING.
-- A perennial forage (PERENNIAL_FORAGE_NAMES) is living in every state but withered.
-- MEADOW is bare in every state (fallow MEADOW grows on 13 to 21 % of bare fields).
-- Other NON_CROP_NAMES (oilseed radish, poplar) are bare. A tilled pixel has no fruit.
-- The read runs as a queued job, one step a frame (the presence of a few fruits on one
-- field polygon, or one 30 m slice of one fruit's state counts), queued at the day
-- boundary and for every active field after load. The daily batch waits on a field while
-- its read runs, and a pass uses only the read taken for its own day; with none (the read
-- could not start or failed), a point grid of FieldState reads (field points only).
--
-- Hysteresis: a host starts when at least half of the polygon's pixels are living and
-- the chosen crop itself is above a quarter; a stored host ends when at most a quarter
-- are living of that crop, and only if no combine cut the field since the previous pass
-- (cutSincePass, set in onHarvest, which runs once per frame of cutting). Rule 2b: a
-- crop sown after a cut of the host crop (sownAfterCut) is a new crop, also the same
-- fruit: the first pass with no cut ends the host and starts the read's crop at once.
--
-- Also here: the shared month clock for the carry records (_carryElapsedMonths) and the
-- worked share per tillage class (_tillShare), kept from one host start to the next.
-- =========================================================

-- The values live in SoilConstants.HOST_STEP (Constants.lua); these names keep the
-- shared host step's API. No file-level locals in this file: some bars load many sources
-- as one chunk, and Lua 5.1 allows 200 locals in a chunk's main function.
SoilFertilitySystem.HOST_START_SHARE       = SoilConstants.HOST_STEP.START_SHARE
SoilFertilitySystem.HOST_END_SHARE         = SoilConstants.HOST_STEP.END_SHARE
SoilFertilitySystem.HOST_READ_SLICE_M      = SoilConstants.HOST_STEP.READ_SLICE_M
SoilFertilitySystem.HOST_GRID_MAX_POINTS   = SoilConstants.HOST_STEP.GRID_MAX_POINTS
SoilFertilitySystem.HOST_PRESENCE_PER_STEP = SoilConstants.HOST_STEP.PRESENCE_PER_STEP
SoilFertilitySystem.HOST_GRID_MIN_STEP_M   = SoilConstants.HOST_STEP.GRID_MIN_STEP_M

--- Tillage classes. `key` is the field attribute that holds the class's worked share
--- (0 to 1, the share of the field area this class worked since the last host start).
--- `surface` is the share of the residue a full pass of the class leaves on the surface
--- (SoilConstants.HOST_STEP.TILL_SURFACE; Missouri G1650, Purdue AY-269). A class not in this table (the weeder, an unknown
--- class) adds nothing. The table is open: another carry rule can add a class (its share
--- is saved and loaded with the others, by its key).
SoilFertilitySystem.TILL_CLASSES = {
    plough    = { key = "tillPlough",  surface = SoilConstants.HOST_STEP.TILL_SURFACE.plough },
    chisel    = { key = "tillChisel",  surface = SoilConstants.HOST_STEP.TILL_SURFACE.chisel },
    disc      = { key = "tillDisc",    surface = SoilConstants.HOST_STEP.TILL_SURFACE.disc },
    subsoiler = { key = "tillSubsoil", surface = SoilConstants.HOST_STEP.TILL_SURFACE.subsoiler },
    strip     = { key = "tillStrip",   surface = SoilConstants.HOST_STEP.TILL_SURFACE.strip },
}

-- =========================================================
-- The shared month clock
-- =========================================================

--- Months since the field's carry clock last ran, and the clock moves to today. Uses the
--- monotonic day, so a field frozen for a year (FieldSentry, no owner) catches up on its
--- next pass, and a catch-up pass that repeats the field logic gets the elapsed time once.
--- Also kept as field._carryMonths for the rest of the pass. A field with no clock gets
--- today and 0 months.
---@param field table
---@return number months
function SoilFertilitySystem:_carryElapsedMonths(field)
    local today = self:_currentMonotonicDay()
    local env = g_currentMission and g_currentMission.environment
    local dpp = (env and env.daysPerPeriod) or 1
    if dpp <= 0 then dpp = 1 end
    local months = 0
    local last = field.carryDecayDay
    if type(last) == "number" and today > last then
        months = (today - last) / dpp
    end
    field.carryDecayDay = today
    field._carryMonths = months
    return months
end

-- =========================================================
-- Worked share per tillage class
-- =========================================================

--- Add one tillage tick's worked share to its class. The share is the tick's area over
--- the field area, before any per-day area cap, so two tools on one day both count and a
--- reload changes nothing. Capped at 1 per class. A class not in TILL_CLASSES adds
--- nothing (the weeder works inside a living crop and buries no residue).
---@param field table
---@param toolClass string|nil
---@param share number
---@return boolean added
function SoilFertilitySystem:_tillShare(field, toolClass, share)
    if type(field) ~= "table" then return false end
    local cls = toolClass and SoilFertilitySystem.TILL_CLASSES[toolClass]
    if cls == nil then return false end
    if type(share) ~= "number" or share ~= share or share <= 0 then return false end
    field[cls.key] = math.min(1, (field[cls.key] or 0) + share)
    -- After-tillage rules of the carry records.
    self:_diseaseBurial(field)   -- #1210: residue-borne disease records
    -- After-tillage rules of the carry records. The pest rule lives in PestCarry.lua,
    -- which a bar of this file alone does not load.
    if self._pestAfterTill ~= nil then self:_pestAfterTill(field) end
    return true
end

--- The share of the residue still on the surface after the worked shares of every class
--- (classes combine by product: a disc pass then a plough leaves 0.45 x 0.05).
---@param field table
---@return number s  0 to 1
function SoilFertilitySystem:_tillSurface(field)
    local s = 1.0
    for _, cls in pairs(SoilFertilitySystem.TILL_CLASSES) do
        local share = field[cls.key] or 0
        if share > 0 then
            s = s * (1 - math.min(1, share) * (1 - cls.surface))
        end
    end
    return s
end

--- Set every worked share to 0 (at a host start).
---@param field table
function SoilFertilitySystem:_tillSharesReset(field)
    for _, cls in pairs(SoilFertilitySystem.TILL_CLASSES) do
        field[cls.key] = 0
    end
end

-- =========================================================
-- The fruits a host read counts
-- =========================================================

--- True when a fruit can be a host (the host read counts it: a crop or a perennial
--- forage, not MEADOW or another non-crop fruit).
---@param fruitTypeIndex number
---@return boolean
function SoilFertilitySystem:_hostCanBe(fruitTypeIndex)
    for _, e in ipairs(self:_hostReadFruits()) do
        if e.desc.index == fruitTypeIndex then return true end
    end
    return false
end

--- One entry per fruit type with a data plane that can be a host: kind "crop" or
--- "forage". MEADOW and the other non-crop fruits are not read (their pixels are bare).
--- Built once per mission.
---@return table entries  { { desc, name, kind, plane, first, num, typeFilter }, ... }
function SoilFertilitySystem:_hostReadFruits()
    if self._hostFruitList ~= nil then return self._hostFruitList end
    local list = {}
    local ftm = g_fruitTypeManager
    if ftm == nil or type(ftm.getFruitTypes) ~= "function" then return list end
    local forage   = SoilConstants.PERENNIAL_FORAGE_NAMES or {}
    local nonCrops = (SoilConstants.YIELD_SENSITIVITY and SoilConstants.YIELD_SENSITIVITY.NON_CROP_NAMES) or {}
    for _, desc in pairs(ftm:getFruitTypes() or {}) do
        local name = type(desc) == "table" and type(desc.name) == "string" and string.lower(desc.name) or nil
        local kind = nil
        if name ~= nil and name ~= "meadow" then
            if forage[name] then kind = "forage"
            elseif not nonCrops[name] then kind = "crop" end
        end
        if kind ~= nil then
            local plane, first, num
            if type(desc.getDataPlaneInfo) == "function" then
                local ok, a, b, c = pcall(desc.getDataPlaneInfo, desc)
                if ok then plane, first, num = a, b, c end
            end
            plane = plane or desc.terrainDataPlaneId
            first = first or desc.startStateChannel or 0
            num   = num or desc.numStateChannels or 4
            if plane ~= nil then
                local typeFilter = nil
                if type(desc.getFilter) == "function" then
                    local okF, f = pcall(desc.getFilter, desc)
                    if okF then typeFilter = f end
                end
                list[#list + 1] = { desc = desc, name = name, kind = kind, plane = plane,
                                    first = first, num = num, typeFilter = typeFilter }
            end
        end
    end
    table.sort(list, function(a, b) return (a.desc.index or 0) < (b.desc.index or 0) end)
    self._hostFruitList = list
    return list
end

--- The state class of one growth state of a fruit entry: "living", "cut" or "withered".
---@param entry table  a _hostReadFruits entry
---@param state number  > 0
---@return string
function SoilFertilitySystem._hostStateClass(entry, state)
    local desc = entry.desc
    if desc.witheredState ~= nil and desc.witheredState == state then return "withered" end
    if entry.kind == "forage" then return "living" end
    if type(desc.cutStates) == "table" and desc.cutStates[state] then return "cut" end
    return "living"
end

--- The engine fields of a farmland that a polygon read can use.
---@param fieldId number  farmland id
---@return table list of g_fieldManager fields
function SoilFertilitySystem:_hostFieldsOf(fieldId)
    local out = {}
    if not (g_fieldManager and g_fieldManager.fields) then return out end
    -- pairs, not ipairs: the table can have gaps on large or custom maps (scanFields).
    for _, f in pairs(g_fieldManager.fields) do
        if type(f) == "table" and f.farmland and f.farmland.id == fieldId and type(f.getDensityMapPolygon) == "function" then
            out[#out + 1] = f
        end
    end
    table.sort(out, function(a, b) return (a.fieldId or a.id or 0) < (b.fieldId or b.id or 0) end)
    return out
end

-- =========================================================
-- Read results
-- =========================================================

function SoilFertilitySystem._hostNewAcc()
    return { total = 0, byFruit = {} }
end

function SoilFertilitySystem._hostAddCount(acc, entry, state, n)
    if n == nil or n <= 0 or state <= 0 then return end
    local fr = acc.byFruit[entry.name]
    if fr == nil then
        fr = { living = 0, cut = 0, withered = 0, states = {}, entry = entry }
        acc.byFruit[entry.name] = fr
    end
    local cls = SoilFertilitySystem._hostStateClass(entry, state)
    fr[cls] = fr[cls] + n
    fr.states[state] = (fr.states[state] or 0) + n
end

--- Turn the counts into the read result.
---@return table result  { day, source, total, living, cut, withered, bare, crop, byFruit }
---  byFruit[name] = { living, cut, withered, states = { [state] = n }, modalState, minHarvestState }
function SoilFertilitySystem._hostFinishAcc(acc, day, source)
    local r = { day = day, source = source, total = acc.total, living = 0, cut = 0, withered = 0,
                byFruit = {} }
    local bestName, bestLiving = nil, 0
    for name, fr in pairs(acc.byFruit) do
        local modal, modalN = nil, 0
        for state, n in pairs(fr.states) do
            if SoilFertilitySystem._hostStateClass(fr.entry, state) == "living"
               and (n > modalN or (n == modalN and modal ~= nil and state < modal)) then
                modal, modalN = state, n
            end
        end
        r.byFruit[name] = { living = fr.living, cut = fr.cut, withered = fr.withered,
                            states = fr.states, modalState = modal,
                            minHarvestState = fr.entry.desc.minHarvestingGrowthState }
        r.living   = r.living + fr.living
        r.cut      = r.cut + fr.cut
        r.withered = r.withered + fr.withered
        if fr.living > bestLiving or (fr.living == bestLiving and fr.living > 0 and bestName ~= nil and name < bestName) then
            bestName, bestLiving = name, fr.living
        end
    end
    r.crop = bestName
    r.bare = math.max(0, r.total - r.living - r.cut - r.withered)
    return r
end

-- =========================================================
-- The polygon read job
-- =========================================================

--- Queue a host read for a farmland (server only). A field already queued is not queued
--- twice: a queued read that has not started yet now serves this day (as the #1037 weed
--- read). A read that is already running keeps its day; the batch then waits for it and
--- the pass falls back to the point grid (a running read could predate a cultivation).
---@param fieldId number
---@param day number|nil  the daily batch day the read is for
---@param isLoad boolean|nil  the read queued after load
---@return boolean queued
function SoilFertilitySystem:_requestHostRead(fieldId, day, isLoad)
    if g_server == nil then return false end
    self._hostReadQueue  = self._hostReadQueue or {}
    self._hostReadQueued = self._hostReadQueued or {}
    if self._hostReadQueued[fieldId] then
        for _, job in ipairs(self._hostReadQueue) do
            if job.fieldId == fieldId then job.day = day; job.isLoad = job.isLoad and isLoad end
        end
        return true
    end
    local fields = self:_hostFieldsOf(fieldId)
    if #fields == 0 then return false end
    self._hostReadQueued[fieldId] = true
    table.insert(self._hostReadQueue, { fieldId = fieldId, day = day, fields = fields, isLoad = isLoad })
    return true
end

--- True while the farmland's host read is queued or running.
function SoilFertilitySystem:_hostReadPending(fieldId)
    return self._hostReadQueued ~= nil and self._hostReadQueued[fieldId] == true
end

--- Queue today's host reads: every active field the daily pass will step (not put to
--- sleep by FieldSentry, not a meadow). Called from updateDailySoil.
function SoilFertilitySystem:_queueDailyHostReads()
    if g_server == nil then return end
    for _, fieldId in ipairs(self._activeFieldList or {}) do
        local skip = false
        if FieldSentry_API ~= nil and type(FieldSentry_API.isFieldSimDisabled) == "function" then
            local disabled, _, isMeadow = FieldSentry_API.isFieldSimDisabled(fieldId)
            skip = disabled == true or isMeadow == true
        end
        if not skip and self.fieldData[fieldId] ~= nil then
            self:_requestHostRead(fieldId, self._dailyBatchDay)
        end
    end
end

--- After load, queue a read for every active field: hostGrowthState and
--- hostMinHarvestState are not saved, and a field with no stored host (a new career or a
--- save from before the host step) gets its host from the ground. Runs once, from
--- update(), so the map's initial field writes of a new career are on the ground.
--- A finished load read refreshes the growth state of a stored host; it makes no host
--- event (the daily pass reads its own day's read).
function SoilFertilitySystem:_queueLoadHostReads()
    if self._hostLoadReadsQueued or g_server == nil then return end
    if type(self.fieldData) ~= "table" or next(self.fieldData) == nil then return end
    if not (g_fieldManager and g_fieldManager.fields and next(g_fieldManager.fields) ~= nil) then return end
    self._hostLoadReadsQueued = true
    local day = self:_currentDay()
    local active = self.activeFieldIds
    local n = 0
    for fieldId, field in pairs(self.fieldData) do
        if type(field) == "table" and (active == nil or active[fieldId]) then
            if self:_requestHostRead(fieldId, day, true) then n = n + 1 end
        end
    end
    SoilLogger.debug("[A3] load: queued %d host read(s)", n)
end

--- Start a job: the ground map gives the pixel total, then a presence check per fruit.
---@return boolean started
function SoilFertilitySystem:_hostReadStart(job)
    if DensityMapModifier == nil or DensityMapFilter == nil or g_terrainNode == nil then return false end
    local fgs = g_currentMission and g_currentMission.fieldGroundSystem
    if fgs == nil or FieldDensityMap == nil then return false end
    local gId, gFirst, gNum = fgs:getDensityMapData(FieldDensityMap.GROUND_TYPE)
    if gId == nil then return false end
    job.ground = { gId, gFirst, gNum }
    job.fruits = self:_hostReadFruits()
    if #job.fruits == 0 then return false end
    job.acc = SoilFertilitySystem._hostNewAcc()
    job.fi, job.k = 1, 0          -- field index; fruit index (0 = the pixel total)
    job.present = {}
    job.phase = "presence"
    return true
end

--- One step of a job. Returns true when the job is finished.
---@return boolean finished
function SoilFertilitySystem:_hostReadStep(job)
    if job.phase == "presence" then
        local fsField = job.fields[job.fi]
        local poly = fsField:getDensityMapPolygon()
        if poly == nil then error("field has no density map polygon") end
        if job.k == 0 then
            -- The polygon's pixel total, from the ground map (every pixel has a ground value).
            local gmod = DensityMapModifier.new(job.ground[1], job.ground[2], job.ground[3], g_terrainNode)
            poly:applyToModifier(gmod)
            local _, _, total = gmod:executeGet()
            job.acc.total = job.acc.total + (total or 0)
            job.k = 1
        else
            local last = math.min(#job.fruits, job.k + SoilFertilitySystem.HOST_PRESENCE_PER_STEP - 1)
            for k = job.k, last do
                local e = job.fruits[k]
                local mod = DensityMapModifier.new(e.plane, e.first, e.num, g_terrainNode)
                poly:applyToModifier(mod)
                local stf = DensityMapFilter.new(mod)
                stf:setValueCompareParams(DensityValueCompareType.GREATER, 0)
                local _, n
                if e.typeFilter ~= nil then _, n = mod:executeGet(e.typeFilter, stf) else _, n = mod:executeGet(stf) end
                if (n or 0) > 0 then
                    job.present[#job.present + 1] = { fi = job.fi, entry = e }
                end
            end
            job.k = last + 1
        end
        if job.k > #job.fruits then
            job.k = 0
            job.fi = job.fi + 1
            if job.fi > #job.fields then
                job.phase = "states"
                job.pi = 1
                job.cur = nil
            end
        end
        return false
    end

    -- "states": one slice of one present fruit on one field polygon a step.
    local p = job.present[job.pi]
    if p == nil then
        job.result = SoilFertilitySystem._hostFinishAcc(job.acc, job.day, "poly")
        return true
    end
    local cur = job.cur
    if cur == nil then
        local e = p.entry
        local mod = DensityMapModifier.new(e.plane, e.first, e.num, g_terrainNode)
        local multi = DensityMapMultiModifier.new()
        local maxState = 1
        for _ = 1, e.num do maxState = maxState * 2 end
        maxState = maxState - 1
        for s = 1, maxState do
            local f = DensityMapFilter.new(mod)
            f:setValueCompareParams(DensityValueCompareType.EQUAL, s)
            if e.typeFilter ~= nil then
                multi:addExecuteGet("s" .. s, mod, e.typeFilter, f)
            else
                multi:addExecuteGet("s" .. s, mod, f)
            end
        end
        job.fields[p.fi]:getDensityMapPolygon():applyToModifier(multi)
        cur = { multi = multi, maxState = maxState, entry = e }
        cur.minZ, cur.maxZ = multi:getPolygonMinMaxZ()
        cur.z = cur.minZ
        job.cur = cur
    end
    local multi = cur.multi
    if cur.minZ ~= nil then
        local toZ = math.min(cur.z + SoilFertilitySystem.HOST_READ_SLICE_M, cur.maxZ)
        multi:setPolygonClipRegion(cur.z, toZ)
        cur.z = toZ
    end
    multi:resetStats()
    local counts = {}
    multi:execute(nil, counts)
    for s = 1, cur.maxState do
        SoilFertilitySystem._hostAddCount(job.acc, cur.entry, s, counts["s" .. s])
    end
    if cur.minZ == nil or cur.z >= cur.maxZ then
        job.cur = nil
        job.pi = job.pi + 1
    end
    return false
end

--- Advance the host read by one step. Called every frame from update(); server only.
function SoilFertilitySystem:_hostReadTick()
    if g_server == nil then return end
    local job = self._hostReadActive
    if job == nil then
        local queue = self._hostReadQueue
        if queue == nil or #queue == 0 then return end
        job = table.remove(queue, 1)
        local okS, started = pcall(self._hostReadStart, self, job)
        if not (okS and started) then
            SoilLogger.debug("[A3] host read could not start for field %d: %s", job.fieldId, tostring(started))
            self._hostReads = self._hostReads or {}
            self._hostReads[job.fieldId] = { day = job.day, failed = true }
            self._hostReadQueued[job.fieldId] = nil
            return
        end
        self._hostReadActive = job
    end
    local okR, finished = pcall(self._hostReadStep, self, job)
    if not okR then
        SoilLogger.debug("[A3] host read failed for field %d: %s", job.fieldId, tostring(finished))
        self._hostReads = self._hostReads or {}
        self._hostReads[job.fieldId] = { day = job.day, failed = true }
    elseif finished then
        self._hostReads = self._hostReads or {}
        self._hostReads[job.fieldId] = job.result
        local r = job.result
        -- A load read refreshes the growth state of a stored host (not saved).
        local field = job.isLoad and self.fieldData and self.fieldData[job.fieldId]
        if field and field.hostLive == true and field.hostCrop then
            local fr = r.byFruit[field.hostCrop]
            if fr then
                field.hostGrowthState, field.hostMinHarvestState = fr.modalState, fr.minHarvestState
            end
        end
        SoilLogger.debug("[A3] host read field=%d day=%s px=%d living=%d cut=%d withered=%d crop=%s",
            job.fieldId, tostring(job.day), r.total, r.living, r.cut, r.withered, tostring(r.crop))
    end
    if not okR or finished then
        self._hostReadActive = nil
        self._hostReadQueued[job.fieldId] = nil
    end
end

-- =========================================================
-- The point-grid fallback
-- =========================================================

--- FieldState at grid points over each field polygon of the farmland. A point counts
--- only on this farmland and on field ground (groundType ~= NONE): the probe found 196 of
--- 368 farmland points outside the field. Used when no polygon read has finished.
---@param fieldId number
---@return table|nil result  same shape as the polygon read, source "grid"
function SoilFertilitySystem:_hostGridRead(fieldId)
    if FieldState == nil or type(FieldState.new) ~= "function" or FieldGroundType == nil then return nil end
    local polys = self:_getFarmlandPolygons(fieldId)
    if polys == nil then return nil end
    local byIndex = {}
    for _, e in ipairs(self:_hostReadFruits()) do
        if e.desc.index ~= nil then byIndex[e.desc.index] = e end
    end
    local okN, fs = pcall(FieldState.new)
    if not (okN and fs) then return nil end
    local acc = SoilFertilitySystem._hostNewAcc()
    for _, verts in ipairs(polys) do
        local x0, x1, z0, z1 = math.huge, -math.huge, math.huge, -math.huge
        for _, v in ipairs(verts) do
            if v.x < x0 then x0 = v.x end
            if v.x > x1 then x1 = v.x end
            if v.z < z0 then z0 = v.z end
            if v.z > z1 then z1 = v.z end
        end
        local area = math.max(1, (x1 - x0) * (z1 - z0))
        local step = math.max(SoilFertilitySystem.HOST_GRID_MIN_STEP_M, math.sqrt(area / SoilFertilitySystem.HOST_GRID_MAX_POINTS))
        local x = x0 + step / 2
        while x < x1 do
            local z = z0 + step / 2
            while z < z1 do
                local ok = pcall(fs.update, fs, x, z)
                if ok and fs.isValid and fs.farmlandId == fieldId and fs.groundType ~= nil
                   and fs.groundType ~= FieldGroundType.NONE then
                    acc.total = acc.total + 1
                    local e = fs.fruitTypeIndex and byIndex[fs.fruitTypeIndex]
                    if e ~= nil and (fs.growthState or 0) > 0 then
                        SoilFertilitySystem._hostAddCount(acc, e, fs.growthState, 1)
                    end
                end
                z = z + step
            end
            x = x + step
        end
    end
    if acc.total <= 0 then return nil end
    return SoilFertilitySystem._hostFinishAcc(acc, self:_currentDay(), "grid")
end

--- The host read for a farmland on this daily pass: the polygon read taken for this
--- batch day; with none (it failed or could not start), the point-grid fallback; nil
--- when neither can read the ground. An older read is never used: it could predate a
--- cultivation or a sowing (the #1037 rule). The daily batch waits on a field while its
--- read runs.
---@param fieldId number
---@return table|nil result  { day, source, total, living, cut, withered, bare, crop, byFruit }
function SoilFertilitySystem:_livingHostAt(fieldId)
    local r = self._hostReads and self._hostReads[fieldId]
    if r ~= nil and not r.failed and (r.total or 0) > 0 and r.day == self._dailyBatchDay then
        return r
    end
    -- The synchronous drain of a late batch (_drainDailyBatchSync) reads no grid: a grid
    -- for every remaining field in one frame would stall the game. Those fields keep
    -- their state for that day.
    if self._hostNoGrid then return nil end
    self._hostGridCache = self._hostGridCache or {}
    local c = self._hostGridCache[fieldId]
    if c ~= nil and c.day == self._dailyBatchDay and self._dailyBatchDay ~= nil then return c.read end
    local g = self:_hostGridRead(fieldId)
    self._hostGridCache[fieldId] = { day = self._dailyBatchDay, read = g }
    return g
end

-- =========================================================
-- The host step
-- =========================================================

function SoilFertilitySystem:_hostStart(field, crop, ev)
    field.hostLive = true
    field.hostCrop = crop
    field.cutThisHost, field.sownAfterCut = false, false
    field.hostPeak = 0
    self:_tillSharesReset(field)
    ev.started = crop
end

--- The host step, once per field per daily pass, after the FieldSentry gate and the
--- meadow return and before the pest and disease blocks, outside both setting gates.
--- Updates hostCrop, hostLive, hostGrowthState and hostMinHarvestState; clears
--- cutSincePass. A host start resets the worked shares and hostPeak. A host end keeps
--- sownAfterEnd only for a crop sown after this crop's cut (sownAfterCut), else clears it.
--- A crop sown after a cut also ends the host at the next pass with no cut, even when it
--- is the same crop (wheat drilled into wheat stubble is a new crop: a new host).
---@param fieldId number
---@param field table
---@return table ev  { ended = crop|nil, started = crop|nil, pendingEnd = true|nil }
function SoilFertilitySystem:_hostStep(fieldId, field)
    -- A catch-up batch runs the field logic once per skipped day on the same read. The
    -- host step runs once per batch day: a repeat only carries the deferral on, so a cut
    -- still defers the end and the repeats grow no disease on the harvested field.
    local day = self._dailyBatchDay
    if day ~= nil and field._hostStepDay == day and field._hostEvent ~= nil then
        return { pendingEnd = field._hostEvent.pendingEnd }
    end
    field._hostStepDay = day
    local ev = {}
    field._hostEvent = ev
    local cutSince = field.cutSincePass == true
    field.cutSincePass = false

    local read = self:_livingHostAt(fieldId)
    if read == nil or (read.total or 0) <= 0 then
        -- No read: a cut since the last pass still defers (and keeps its flag for the next
        -- pass that can read the ground), so the harvested field grows nothing today.
        if cutSince and field.hostLive == true and field.cutThisHost == true then
            ev.pendingEnd = true
            field.cutSincePass = true
        end
        -- No read of the ground at all: a crop sown since the last host end is the host
        -- (a crop or a perennial forage, as the read classes them); otherwise yesterday's
        -- state stays. sownCrop alone never makes a host (it is nil on every field of a
        -- new career), and a field that never had a read (hostLive == nil) makes no host
        -- event.
        if field.hostLive == false and field.sownAfterEnd == true and field.sownCrop then
            local crop = string.lower(field.sownCrop)
            for _, e in ipairs(self:_hostReadFruits()) do
                if e.name == crop then self:_hostStart(field, crop, ev); break end
            end
        end
        return ev
    end

    local total = read.total
    -- Rule 2b (spec): a crop sown after a cut of the host crop is a new crop, also when it is
    -- the same fruit; the first pass with no cut gives an end and a start.
    local resown = false
    if field.hostLive == true and field.hostCrop ~= nil then
        local fr = read.byFruit[field.hostCrop]
        local hostLiving = fr and fr.living or 0
        resown = field.sownAfterCut == true
        if hostLiving <= total * SoilFertilitySystem.HOST_END_SHARE or resown then
            if cutSince then
                ev.pendingEnd = true
            else
                ev.ended = field.hostCrop
                field.hostLive = false
                field.hostCrop = nil
                -- A crop drilled after this crop's harvest (before the deferred end) keeps
                -- its flag; any other sowing (the crop that ended, or a crop ploughed in)
                -- clears it.
                field.sownAfterEnd = field.sownAfterCut == true
                field.cutThisHost, field.sownAfterCut = false, false
                field.hostGrowthState, field.hostMinHarvestState = nil, nil
            end
        elseif not cutSince then
            -- The host crop stands again (a regrowing crop, or a part of the field still
            -- standing after a partial cut): the cut no longer marks this crop.
            field.cutThisHost = false
        end
    end

    -- A crop sown since the last host end but gone from the ground (ploughed in before it
    -- became a host) no longer opens the fungicide gate.
    if field.hostLive ~= true and field.sownAfterEnd == true and field.sownCrop ~= nil
       and ev.ended == nil then
        local sf = read.byFruit[string.lower(field.sownCrop)]
        if sf == nil or (sf.living or 0) <= 0 then field.sownAfterEnd = false end
    end

    if field.hostLive ~= true then
        -- A start needs half the pixels living and the chosen crop itself above the end
        -- share, so a mixed farmland whose largest crop is at the end share cannot end and
        -- start every pass. A resown crop starts at once (rule 2b).
        local cropLiving = read.crop ~= nil and read.byFruit[read.crop] and read.byFruit[read.crop].living or 0
        if read.crop ~= nil and ((ev.ended ~= nil and resown)
           or (read.living >= total * SoilFertilitySystem.HOST_START_SHARE
               and cropLiving > total * SoilFertilitySystem.HOST_END_SHARE)) then
            self:_hostStart(field, read.crop, ev)
        else
            field.hostLive = false
        end
    end

    if field.hostLive == true then
        local fr = read.byFruit[field.hostCrop]
        if fr ~= nil then
            field.hostGrowthState     = fr.modalState
            field.hostMinHarvestState = fr.minHarvestState
        end
    end

    if ev.ended or ev.started then
        SoilLogger.debug("[A3] host step field=%d ended=%s started=%s (read %s day=%s living=%d/%d)",
            fieldId, tostring(ev.ended), tostring(ev.started), tostring(read.source),
            tostring(read.day), read.living, total)
    end
    return ev
end

-- =========================================================
-- Save and load of the shared fields
-- =========================================================

-- Attributes of the shared host state. hostGrowthState and hostMinHarvestState are not
-- saved: the next read refreshes them.
--- The saved share attributes: every TILL_CLASSES key (a class added later is saved too).
function SoilFertilitySystem._hostShareKeys()
    local keys = {}
    for _, cls in pairs(SoilFertilitySystem.TILL_CLASSES) do keys[#keys + 1] = cls.key end
    table.sort(keys)
    return keys
end

--- Write the shared host state of one field under fieldKey (soilData.xml).
function SoilFertilitySystem:_hostSaveXML(xmlFile, fieldKey, field)
    if field.hostLive ~= nil then
        setXMLInt(xmlFile, fieldKey .. "#hostLive", field.hostLive == true and 1 or 0)
    end
    if field.hostCrop ~= nil then setXMLString(xmlFile, fieldKey .. "#hostCrop", field.hostCrop) end
    if field.cutSincePass == true then setXMLInt(xmlFile, fieldKey .. "#cutSincePass", 1) end
    if field.sownAfterEnd == true then setXMLInt(xmlFile, fieldKey .. "#sownAfterEnd", 1) end
    if field.cutThisHost == true then setXMLInt(xmlFile, fieldKey .. "#cutThisHost", 1) end
    if field.sownAfterCut == true then setXMLInt(xmlFile, fieldKey .. "#sownAfterCut", 1) end
    if type(field.carryDecayDay) == "number" then
        setXMLInt(xmlFile, fieldKey .. "#carryDecayDay", math.floor(field.carryDecayDay))
    end
    for _, k in ipairs(SoilFertilitySystem._hostShareKeys()) do
        if (field[k] or 0) > 0 then setXMLFloat(xmlFile, fieldKey .. "#" .. k, field[k]) end
    end
end

--- Read the shared host state of one field (soilData.xml). A save from before the host
--- step has no hostLive: it stays nil, so the load read and the first pass decide.
function SoilFertilitySystem:_hostLoadXML(xmlFile, fieldKey, f)
    local live = getXMLInt(xmlFile, fieldKey .. "#hostLive")
    if live ~= nil then f.hostLive = (live == 1) else f.hostLive = nil end
    local crop = getXMLString(xmlFile, fieldKey .. "#hostCrop")
    f.hostCrop = (crop ~= nil and crop ~= "") and crop or nil
    f.cutSincePass = getXMLInt(xmlFile, fieldKey .. "#cutSincePass") == 1
    f.sownAfterEnd = getXMLInt(xmlFile, fieldKey .. "#sownAfterEnd") == 1
    f.cutThisHost = getXMLInt(xmlFile, fieldKey .. "#cutThisHost") == 1
    f.sownAfterCut = getXMLInt(xmlFile, fieldKey .. "#sownAfterCut") == 1
    f.carryDecayDay = getXMLInt(xmlFile, fieldKey .. "#carryDecayDay")
    for _, k in ipairs(SoilFertilitySystem._hostShareKeys()) do
        local v = getXMLFloat(xmlFile, fieldKey .. "#" .. k)
        f[k] = (v ~= nil) and math.max(0, math.min(1, v)) or 0
    end
end

--- The shared host state into a StateLedger entry (same keys as the XML).
function SoilFertilitySystem:_hostToTable(field, e)
    if field.hostLive ~= nil then e.hostLive = field.hostLive == true end
    if field.hostCrop ~= nil then e.hostCrop = field.hostCrop end
    if field.cutSincePass == true then e.cutSincePass = true end
    if field.sownAfterEnd == true then e.sownAfterEnd = true end
    if field.cutThisHost == true then e.cutThisHost = true end
    if field.sownAfterCut == true then e.sownAfterCut = true end
    if type(field.carryDecayDay) == "number" then e.carryDecayDay = field.carryDecayDay end
    for _, k in ipairs(SoilFertilitySystem._hostShareKeys()) do
        if (field[k] or 0) > 0 then e[k] = field[k] end
    end
end

--- The shared host state from a StateLedger entry.
function SoilFertilitySystem:_hostFromTable(e, f)
    if type(e.hostLive) == "boolean" then f.hostLive = e.hostLive else f.hostLive = nil end
    f.hostCrop = (type(e.hostCrop) == "string" and e.hostCrop ~= "") and e.hostCrop or nil
    f.cutSincePass = e.cutSincePass == true
    f.sownAfterEnd = e.sownAfterEnd == true
    f.cutThisHost = e.cutThisHost == true
    f.sownAfterCut = e.sownAfterCut == true
    f.carryDecayDay = type(e.carryDecayDay) == "number" and e.carryDecayDay or nil
    for _, k in ipairs(SoilFertilitySystem._hostShareKeys()) do
        local v = e[k]
        f[k] = type(v) == "number" and math.max(0, math.min(1, v)) or 0
    end
end

--- Load finalisation shared by both loaders: a field with no carry clock starts it today,
--- so a save from before the host step does not decay its first record over the time
--- since the career started. (The loaders restore a saved clock; only _carryElapsedMonths
--- moves it.)
function SoilFertilitySystem:_hostFinalizeLoaded(f)
    if type(f.carryDecayDay) ~= "number" then
        self:_carryElapsedMonths(f)   -- starts the clock today, 0 months
    end
end
