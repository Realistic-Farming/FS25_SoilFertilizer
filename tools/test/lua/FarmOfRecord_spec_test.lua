-- FarmOfRecord_spec_test.lua: which farm is responsible for a parcel (suite theme 3a).
--
-- THE BUG (T18). rerollUnownedFields read "unowned" as "free": a field under a running
-- field contract has owner 0 too, so the console command wiped the contracting farm's
-- N/P/K/pH/OM and fertilizerApplied. The helper answers owned / contract / offered / none /
-- unknown, and the reroll re-rolls only none and offered.
--
-- Rows A1..A13 are the land matrix of docs/specs/theme3-farm-of-record.md section 5.
-- Reasons: owned, contract (PREPARING or RUNNING), finished, offered, none, notFarmland, unknown.
-- Group B goes through the real rerollUnownedFields. Group C is a source scan.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/FarmOfRecord.lua, src/SoilFertilitySystem.lua, src/settings/SoilSettingsGUI.lua
--!text: src/FarmOfRecord.lua

local FOR = FarmOfRecord
SoilLogger.info = function() end
SoilLogger.debug = function() end
SoilLogger.warning = function() end

local saved = { fm = g_farmlandManager, mm = g_missionManager, npc = NpcSoilBridge, ta = TargetApplication,
                FM = FarmlandManager, FMan = FarmManager }
FarmlandManager = { NOT_BUYABLE_FARM_ID = 255 }
FarmManager = { MAX_FARM_ID = 8 }

local function group(name, fn)
    local ok, err = pcall(fn)
    if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- status: "created" | "preparing" | "running" | "finished" | "dismissed"
local function mission(parcel, status, farmId, noField, finishState)
    local m = { farmId = farmId, status = status, finishState = finishState }
    if not noField then m.field = { id = 100 + (parcel or 0), farmland = { id = parcel } } end
    m.getIsInProgress = function(self) return self.status == "preparing" or self.status == "running" end
    m.getIsFinished = function(self) return self.status == "finished" end
    return m
end

local function world(owners, missions, raiseOn)
    g_farmlandManager = {
        getFarmlandOwner = function(_, id)
            if id == raiseOn then error("engine raised") end
            return owners[id] == nil and 0 or owners[id]
        end,
        getFarmlandIdAtWorldPosition = function(_, x, z) return math.floor(x) end,
        getFarmlandById = function(_, id) if id == 77 then return nil end return { id = id } end,
    }
    if missions == false then g_missionManager = nil
    else g_missionManager = { missions = missions or {}, getMissions = function(self) return self.missions end } end
end

local function trip(a, b, c) return tostring(a) .. "/" .. tostring(b) .. "/" .. tostring(c ~= nil) end

group("A rows", function()
    local ms = {
        mission(3, "running", 2), mission(4, "created", nil), mission(5, "finished", 4),
        mission(7, "dismissed", 2), mission(8, "running", 2, true), mission(1, "finished", 6),
        mission(14, "preparing", 3), mission(15, "finished", 3, false, "CANCELED"),
    }
    world({ [1] = 1, [2] = 5, [9] = 14, [10] = 15, [11] = "x", [12] = 9, [13] = 8 }, ms)
    T.eq("A1b owner 8 (MAX_FARM_ID) is a farm", trip(FOR.forFarmland(13)), "8/owned/false")
    T.eq("A1 own land", trip(FOR.forFarmland(1)), "1/owned/false")
    T.eq("A2 another farm's land", trip(FOR.forFarmland(2)), "5/owned/false")
    T.eq("A3 running contract: its farm", trip(FOR.forFarmland(3)), "2/contract/true")
    T.eq("A3b finished, not dismissed: its own reason", trip(FOR.forFarmland(5)), "4/finished/true")
    T.eq("A3c dismissed mission is ignored", trip(FOR.forFarmland(7)), "nil/none/false")
    T.eq("A4 offered contract: no farm", trip(FOR.forFarmland(4)), "nil/offered/true")
    T.eq("A5 unowned, no contract", trip(FOR.forFarmland(6)), "nil/none/false")
    T.eq("A5b a mission with no field (transport) is ignored", trip(FOR.forFarmland(8)), "nil/none/false")
    T.eq("A7 non-farmland id 0", trip(FOR.forFarmland(0)), "nil/notFarmland/false")
    T.eq("A7b negative id", trip(FOR.forFarmland(-3)), "nil/notFarmland/false")
    T.eq("A7c the not-buyable id reads owner 0 but is not open land", trip(FOR.forFarmland(255)), "nil/notFarmland/false")
    T.eq("A7d an id the map does not know is not open land", trip(FOR.forFarmland(77)), "nil/notFarmland/false")
    T.eq("A10c owner 9 is above MAX_FARM_ID", trip(FOR.forFarmland(12)), "nil/unknown/false")
    T.eq("A10 guided tour owner is not a farm", trip(FOR.forFarmland(9)), "nil/unknown/false")
    T.eq("A10b invalid owner is not a farm", trip(FOR.forFarmland(10)), "nil/unknown/false")
    T.eq("A11 non-number owner", trip(FOR.forFarmland(11)), "nil/unknown/false")
    T.eq("A11b nil id", trip(FOR.forFarmland(nil)), "nil/unknown/false")
    T.eq("A11c string id", trip(FOR.forFarmland("3")), "nil/unknown/false")
    T.eq("A11d NaN id", trip(FOR.forFarmland(0 / 0)), "nil/unknown/false")
    world({}, ms, 3)
    T.eq("A11e a getter that raises", trip(FOR.forFarmland(3)), "nil/unknown/false")
    g_farmlandManager = nil
    T.eq("A11f no farmland manager", trip(FOR.forFarmland(3)), "nil/unknown/false")
    world({}, false)
    T.eq("A6 no mission manager", trip(FOR.forFarmland(3)), "nil/none/false")
    world({ [1] = 1 }, ms)
    T.eq("A1c owned land with another farm's stale FINISHED mission is still owned", trip(FOR.forFarmland(1)), "1/owned/false")
    T.eq("A3f a PREPARING contract is a contract", trip(FOR.forFarmland(14)), "3/contract/true")
    T.eq("A3g a finished contract keeps its mission (finishState readable)", (function()
        local _, _, m = FOR.forFarmland(15); return tostring(m and m.finishState) end)(), "CANCELED")
    -- A3d the list holds an offered and a started contract on one parcel: the started one wins
    world({}, { mission(3, "created", nil), mission(3, "running", 6) })
    T.eq("A3d started contract wins over an offered one", trip(FOR.forFarmland(3)), "6/contract/true")
    world({}, { mission(3, "finished", 5), mission(3, "running", 6) })
    T.eq("A3h a working contract wins over a finished one", trip(FOR.forFarmland(3)), "6/contract/true")
    -- A3i a started mission that cannot say its state is not open land
    local mute = mission(3, "running", 2); mute.getIsInProgress = nil
    world({}, { mute })
    T.eq("A3i a started mission with no readable state", trip(FOR.forFarmland(3)), "nil/unknown/false")
    local raising = mission(3, "running", 2); raising.getIsFinished = function() error("boom") end
    raising.getIsInProgress = function() return false end
    world({}, { raising })
    T.eq("A3j a started mission whose getter raises", trip(FOR.forFarmland(3)), "nil/unknown/false")
    world({}, {})
    T.eq("A11g a fractional id", trip(FOR.forFarmland(3.5)), "nil/unknown/false")
    -- A3e a started mission whose farm id is not a farm is not trusted
    world({}, { mission(3, "running", 0) })
    T.eq("A3e a started contract with farm id 0 is not a farm", trip(FOR.forFarmland(3)), "nil/none/false")
end)

group("A8 and A9 and A13: the parcel id of a field", function()
    -- a field's id IS its farmland id; the array index of g_fieldManager.fields is not. The
    -- mission's field here has a different object id (100+id) and the parcel id is read.
    world({ [1] = 1 }, { mission(3, "running", 2) })
    T.eq("A9 forField reads field.farmland.id", trip(FOR.forField({ id = 103, farmland = { id = 3 } })), "2/contract/true")
    T.eq("A9b a field whose own number equals ANOTHER parcel id is not confused", trip(FOR.forField({ id = 3, farmland = { id = 6 } })), "nil/none/false")
    T.eq("A9c a field with no parcel", trip(FOR.forField({ id = 3 })), "nil/unknown/false")
    T.eq("A9d nil field", trip(FOR.forField(nil)), "nil/unknown/false")
    local f, r, _, id = FOR.forPosition(3.5, 9)
    T.eq("A13 position read gives the parcel id", tostring(f) .. "/" .. r .. "/" .. tostring(id), "2/contract/3")
    T.eq("A13b NaN position", trip(FOR.forPosition(0 / 0, 1)), "nil/unknown/false")
    T.eq("A13c nil position", trip(FOR.forPosition(nil, 1)), "nil/unknown/false")
    T.eq("A8 contractor access: the landowner", trip(FOR.forFarmland(1)), "1/owned/false")
end)

-- ── B: the real reroll ─────────────────────────────────────────────────────────
local function soil(n)
    return { nitrogen = n, phosphorus = n, potassium = n, organicMatter = 3.0, pH = 6.5,
             fertilizerApplied = 900, zoneData = { keep = true } }
end

local function newSys(fieldData)
    local touched = {}
    local sys = setmetatable({ fieldData = fieldData }, { __index = SoilFertilitySystem })
    sys._computeInitialSoil = function(_, id)
        touched[#touched + 1] = id
        return { nitrogen = 11, phosphorus = 12, potassium = 13, organicMatter = 1.5, pH = 5.5 }
    end
    sys._prePopulateZoneData = function() end
    sys.vmSeedField = function() end
    sys._phRerollField = function() end
    return sys, touched
end

local function sorted(t)
    local c = {}
    for i, v in ipairs(t) do c[i] = v end
    table.sort(c)
    return table.concat(c, ",")
end

group("B reroll", function()
    -- 1 owned by farm 1; 2 plain open; 3 running contract (farm 2); 4 offered; 5 finished
    -- contract (farm 3); 6 dismissed contract still listed
    world({ [1] = 1 }, {
        mission(3, "running", 2), mission(4, "created", nil),
        mission(5, "finished", 3), mission(6, "dismissed", 2),
    })
    NpcSoilBridge, TargetApplication = nil, nil
    local fd = {}
    for id = 1, 6 do fd[id] = soil(70) end
    local sys, touched = newSys(fd)
    local rerolled, skipped = sys:rerollUnownedFields()
    T.eq("B1 only open land and an offered contract are re-rolled", sorted(touched), "2,4,6")
    T.eq("B2 counts 3 re-rolled, 3 kept", tostring(rerolled) .. "/" .. tostring(skipped), "3/3")
    for _, id in ipairs({ 3, 5 }) do
        local f = fd[id]
        T.eq("B3 contract field " .. id .. " keeps N/P/K and fertilizerApplied",
             string.format("%g/%g/%g/%g", f.nitrogen, f.phosphorus, f.potassium, f.fertilizerApplied), "70/70/70/900")
        T.eq("B3b contract field " .. id .. " keeps its zone data", tostring(f.zoneData.keep), "true")
    end
    T.eq("B4 open land took the new roll", fd[2].nitrogen .. "/" .. fd[2].fertilizerApplied, "11/0")
    T.eq("B5 owned land is kept", fd[1].nitrogen, 70)
    T.eq("B7 an owner that cannot be read is kept (unknown fails closed)", (function()
        world({}, {}, 2)
        local s3, t3 = newSys({ [1] = soil(70), [2] = soil(70) })
        s3:rerollUnownedFields()
        return sorted(t3)
    end)(), "1")
    T.eq("B8 an id the map does not know is kept, not re-rolled", (function()
        world({}, {})
        local s4, t4 = newSys({ [2] = soil(70), [77] = soil(70) })
        s4:rerollUnownedFields()
        return sorted(t4)
    end)(), "2")
    T.eq("B9 without FarmOfRecord the command aborts and touches nothing", (function()
        local keep = FarmOfRecord
        FarmOfRecord = nil
        world({}, {})
        local s5, t5 = newSys({ [2] = soil(70) })
        local r, why = s5:rerollUnownedFields()
        FarmOfRecord = keep
        return tostring(r) .. "/" .. tostring(why ~= nil) .. "/" .. #t5
    end)(), "nil/true/0")
    T.eq("B6 no mission manager: open land still re-rolls, nothing crashes", (function()
        world({ [1] = 1 }, false)
        local s2, t2 = newSys({ [1] = soil(70), [2] = soil(70) })
        s2:rerollUnownedFields()
        return sorted(t2)
    end)(), "2")
end)

-- ── C: no local farm id and no farm 1 default in the helper; the canonical copy ──────
-- fengari has no io.open: the runner hands the text in as SOURCE_TEXT (--!text above).
-- Before R-142 this group read the file with io.open, which is nil here, so it passed with
-- a "skipped" row and checked nothing.
group("C source scan", function()
    local src = SOURCE_TEXT ~= nil and SOURCE_TEXT["src/FarmOfRecord.lua"] or nil
    T.ok("C0 the helper source is readable by the bar", type(src) == "string" and #src > 1000)
    if type(src) ~= "string" then return end
    local code = src:gsub("%-%-[^\n]*", "")
    T.ok("C1 the helper never reads getFarmId()", not code:find("getFarmId", 1, true))
    T.ok("C2 the helper never reads farmlandMapping directly", not code:find("farmlandMapping", 1, true))
    for _, bad in ipairs({ "g_localPlayer", "getUserByUserId", "SINGLEPLAYER_FARM_ID", "playerUserId", "or 1%f[%D]" }) do
        T.ok("C3 the helper never reads " .. bad, not code:find(bad, 1, bad:find("%%") == nil))
    end
    -- R-142 decision 5: contractor access is not read by the helper
    for _, bad in ipairs({ "canFarmAccessOtherId", "canFarmAccess", "accessHandler", "getIsAccessible" }) do
        T.ok("C4 the helper never reads contractor access (" .. bad .. ")", not code:find(bad, 1, true))
    end
    -- R-142 decision 4: the input is the farmland id, never an index of g_fieldManager.fields
    T.ok("C5 the helper never reads g_fieldManager", not code:find("g_fieldManager", 1, true))
    -- R-142 decision 1: the canonical file reads nothing of Soil Fertilizer, so a
    -- byte-identical copy works in another mod
    for _, bad in ipairs({ "SoilLogger", "SoilConstants", "SoilFertilitySystem", "g_SoilFertilityManager",
                           "SoilNetworkEvents", "NpcSoilBridge", "modDirectory", "source(" }) do
        T.ok("C6 the canonical file reads nothing of Soil Fertilizer (" .. bad .. ")", not code:find(bad, 1, true))
    end
    T.ok("C6b no other mod-level global (g_currentMod*, g_modManager, a Soil* name)",
         not code:find("g_currentMod", 1, true) and not code:find("g_modManager", 1, true) and not code:find("Soil%u"))
    T.ok("C7 the file says it is the canonical copy and that copies stay byte-identical",
         src:find("CANONICAL FILE", 1, true) ~= nil and src:find("byte-identical", 1, true) ~= nil)
end)

g_farmlandManager, g_missionManager, NpcSoilBridge, TargetApplication =
    saved.fm, saved.mm, saved.npc, saved.ta
FarmlandManager, FarmManager = saved.FM, saved.FMan
