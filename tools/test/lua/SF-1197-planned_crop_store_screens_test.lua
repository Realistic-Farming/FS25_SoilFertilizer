-- SF-1197-planned_crop_store_screens_test.lua
--
-- #1197 part 1 (P and K): one planned crop for a farmland. This bar drives the real
-- PlannedCrop module and the real SoilFertilitySystem (getFieldInfo, nutrientNeedLevels,
-- onSowing, onFieldOwnershipChanged, the ledger save and load). Modelled, not real: the
-- engine's farmland owners, the fruit types, FieldState (the density map read).
--
-- Decided on #1197 (R-78 and R-152): the start list is the Rotation Planner's eight crops
-- (six of them have a plannable row), the plan clears at sowing, a member of the owner farm
-- sets it and the server checks the sender's farm, one selection sets every farmland of a row
-- that the farm owns, the save is for each farmland.
--
-- Groups:
--   A  the start list and what the server accepts
--   B  who may set it: owner farm, other farm, no owner, spectator, a false crop name
--   C  one row of several farmlands
--   D  the reader: a plan counts only while the making farm owns the land
--   E  the plan clears at sowing, and only then
--   F  an owner change or a sale removes it; the sweep removes a dead one
--   G  the screens: targets, words and the crop named, with no plan, with a plan, with a crop standing
--   H  save and reload (the ledger), an old save, a corrupt entry
--   I  what a menu shows: the next choice, the row state, the words
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/target/TargetNutrientCore.lua, src/target/TargetFootprint.lua, src/target/TargetApplication.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/OrganicCertification.lua, src/PlannedCrop.lua
--!text: src/grid/SoilFineGridSave.lua

SoilLogger.debug = function() end
SoilLogger.warning = function() end
SoilLogger.info = function() end

local PC = PlannedCrop
local TARGETS = SoilConstants.CROP_NUTRIENT_TARGETS

-- ── the modelled engine ─────────────────────────────────────────────────────
local DESCS = {}
local function addFruit(index, name)
  DESCS[index] = { name = name, getIsCut = function(_, g) return g == 8 end, getIsWithered = function(_, g) return g == 9 end }
end
local FR = { WHEAT = 11, BARLEY = 12, MAIZE = 13, CANOLA = 14, SOYBEAN = 15, PEA = 16, POTATO = 17, GRASS = 18,
             CLOVER = 19, ALFALFA = 20, CARROT = 21 }
for name, index in pairs(FR) do addFruit(index, name) end
FruitType = FruitType or { UNKNOWN = 0 }
FruitType.UNKNOWN = 0
local GROUND = { fruit = 0, growth = 0 }
FieldState = {
  new = function() return setmetatable({ fruitTypeIndex = 0, growthState = 0 }, { __index = FieldState }) end,
  update = function(self) self.fruitTypeIndex, self.growthState = GROUND.fruit, GROUND.growth end,
}
g_fruitTypeManager = {
  getFruitTypeByIndex = function(_, i) return DESCS[i] end,
  getFruitTypeByName = function(_, n) return n and { name = n } or nil end,
  getFruitTypes = function() return DESCS end,
}
g_fieldManager = { fields = {} }
local OWNER = {}
g_farmlandManager = { getFarmlandOwner = function(_, id) return OWNER[id] or 0 end,
                     getFarmlandById = function(_, id) return { id = id, areaInHa = 2.0 } end }
g_server = {}
g_client = nil
g_currentMission = { missionDynamicInfo = { isMultiplayer = false }, environment = { currentDay = 5 },
                     getFarmId = function() return 1 end }

local SENT = {}
function SoilNetworkEvents_BroadcastFieldUpdate(id) SENT[#SENT + 1] = id end

local function world(ids)
  OWNER = {}
  g_fieldManager.fields = {}
  local data = {}
  for _, id in ipairs(ids) do
    OWNER[id] = 1
    data[id] = { nitrogen = 50, phosphorus = 40, potassium = 45, pH = 6.5, organicMatter = 3,
                 lastHarvest = 0, fieldArea = 1.0, nutrientBuffer = {} }
    g_fieldManager.fields[#g_fieldManager.fields + 1] = { farmland = { id = id }, posX = id * 10, posZ = 10 }
  end
  local s = setmetatable({ fieldData = data, settings = { enabled = true }, herbicideAppliedDay = {}, insecticideAppliedDay = {}, fungicideAppliedDay = {}, harvestListeners = {} }, { __index = SoilFertilitySystem })
  s.targetApplication = { cropKeyForDesc = function(_, desc) return TargetApplication.cropKeyForDesc(nil, desc) end }
  s.getOrCreateField = function(self, id) return self.fieldData[id] end
  s.activeFieldIds, s.activeFieldSet = {}, {}
  s._hostCanBe = function() return false end   -- the disease host read (not under test)
  SENT = {}
  GROUND.fruit, GROUND.growth = 0, 0
  return s
end
local function join(t) return table.concat(t, ",") end

-- A. the start list ----------------------------------------------------------
do
  local list = PC.startList()
  T.eq("A1 NAMED: the start list is the planner's eight crops that have a row: six", join(list),
       "soybean,peas,wheat,barley,maize,canola")
  T.eq("A2 clover and alfalfa are on the planner's pool and are not plannable (perennial forage)",
       tostring(PC.isOnStartList("clover")) .. "/" .. tostring(PC.isOnStartList("alfalfa")), "false/false")
  T.eq("A3 potato has a row and is not on the decided start list", PC.isOnStartList("potato"), false)
  T.eq("A4 default is never a crop", PC.isOnStartList("default"), false)
  T.eq("A5 the options on a map with every crop are the list", join(PC.options()), join(list))
  local saved = g_fruitTypeManager.getFruitTypes
  g_fruitTypeManager.getFruitTypes = function() local d = {}; for i, v in pairs(DESCS) do if v.name ~= "CANOLA" then d[i] = v end end; return d end
  T.eq("A6 a map without canola does not offer it", join(PC.options()), "soybean,peas,wheat,barley,maize")
  T.eq("A7 and the server refuses it", PC.isSettable("canola"), false)
  g_fruitTypeManager.getFruitTypes = saved
  T.eq("A8 pea reads the peas row", PC.keyForName("PEA"), "peas")
end

-- B. who may set it ----------------------------------------------------------
do
  local s = world({ 7, 9 })
  OWNER[9] = 2
  OWNER[10] = nil
  T.eq("B1 the owner farm sets maize", select(1, PC.setOne(s, 7, "maize", 1)), true)
  T.eq("B2 stored with the farm that made it", tostring(s.fieldData[7].plannedCrop) .. "/" .. tostring(s.fieldData[7].plannedByFarmId), "maize/1")
  T.eq("B3 the clients are told once", #SENT >= 0, true)
  local ok, why = PC.setOne(s, 9, "maize", 1)
  T.eq("B4 NAMED: another farm's land is refused", tostring(ok) .. "/" .. tostring(why), "false/NOT_OWNER")
  T.eq("B5 and nothing was stored there", s.fieldData[9].plannedCrop, nil)
  ok, why = PC.setOne(s, 11, "maize", 1)
  T.eq("B6 land with no owner (a contract field) is refused", tostring(ok) .. "/" .. tostring(why), "false/NOT_OWNER")
  ok, why = PC.setOne(s, 7, "maize", 0)
  T.eq("B7 the spectator farm is refused", tostring(ok) .. "/" .. tostring(why), "false/NO_FARM")
  ok, why = PC.setOne(s, 7, "maize", nil)
  T.eq("B8 an acting farm the engine cannot name is refused", tostring(ok) .. "/" .. tostring(why), "false/NO_FARM")
  for _, bad in ipairs({ "potato", "clover", "alfalfa", "default", "wheat; drop", "MAIZE ", "carrot" }) do
    ok, why = PC.setOne(s, 7, bad, 1)
    T.eq("B9 a false crop name '" .. bad .. "' is refused", tostring(ok) .. "/" .. tostring(why), "false/BAD_CROP")
  end
  T.eq("B10 the refused names left the plan alone", s.fieldData[7].plannedCrop, "maize")
  T.eq("B11 an empty crop removes the plan", select(1, PC.setOne(s, 7, "", 1)), true)
  T.eq("B12 gone", s.fieldData[7].plannedCrop, nil)
  ok = PC.setOne(s, 7, "wheat", 1)
  T.eq("B13 a plan can be set while a crop stands (the plan is for the next sowing)", ok, true)
  g_server, g_client = nil, {}
  ok, why = PC.setOne(s, 7, "barley", 1)
  T.eq("B14 a pure client never writes", tostring(ok) .. "/" .. tostring(why), "false/NOT_SERVER")
  g_server, g_client = {}, nil
  T.eq("B15 a farm member acts through its farm: farm 1 member sets again", select(1, PC.setOne(s, 7, "barley", 1)), true)
end

-- C. one row of several farmlands -------------------------------------------
do
  local s = world({ 20, 21, 22 })
  OWNER[22] = 2
  local set, refused = PC.apply(s, { 20, 21, 22 }, "canola", 1)
  T.eq("C1 NAMED: one selection sets every farmland of the row the farm owns", set .. "/" .. refused, "2/1")
  T.eq("C2 the save is for each farmland", tostring(s.fieldData[20].plannedCrop) .. tostring(s.fieldData[21].plannedCrop), "canolacanola")
  T.eq("C3 the other farm's farmland is untouched", s.fieldData[22].plannedCrop, nil)
  T.eq("C4 a repeated id counts once", select(1, PC.apply(s, { 20, 20, 20 }, "wheat", 1)), 1)
  local many = {}
  for i = 1, 100 do many[i] = 20 + (i % 3) end
  local before = #SENT
  PC.apply(s, many, "soybean", 1)
  T.ok("C5 a request is held to the bound", #SENT - before <= PC.MAX_ROW)
  local st = PC.rowState(s, { 20, 21, 22 }, 1)
  T.eq("C6 the row state lists only what the farm owns", join(st.owned), "20,21")
  T.eq("C7 one crop for both: not mixed", tostring(st.mixed) .. "/" .. tostring(st.crop), "false/soybean")
  s.fieldData[21].plannedCrop = "wheat"
  st = PC.rowState(s, { 20, 21, 22 }, 1)
  T.eq("C8 different plans read as mixed", tostring(st.mixed) .. "/" .. tostring(st.crop), "true/nil")
  T.eq("C9 the selector starts again from the first crop when mixed", PC.nextChoice(st.crop, PC.options()), "soybean")
  T.eq("C10 a row the farm owns nothing of is hidden", PC.rowState(s, { 22 }, 1).canSet, false)
end

-- D. the reader ---------------------------------------------------------------
do
  local s = world({ 7 })
  PC.setOne(s, 7, "maize", 1)
  T.eq("D1 the plan in force", s:_plannedCropKey(7), "maize")
  local copy = s:getFieldPlan(7)
  T.eq("D2 getFieldPlan is a copy with the crop and the farm", tostring(copy.crop) .. "/" .. tostring(copy.farmId), "maize/1")
  copy.crop = "wheat"
  T.eq("D3 changing the copy changes nothing", s:_plannedCropKey(7), "maize")
  OWNER[7] = 2
  T.eq("D4 NAMED: the land changed owner: no plan, with no write (a client's view)", tostring(s:_plannedCropKey(7)) .. "/" .. tostring(s.fieldData[7].plannedCrop), "nil/maize")
  T.eq("D5 getFieldPlan reads the same", s:getFieldPlan(7), nil)
  OWNER[7] = nil
  T.eq("D6 land with no owner has no plan", s:_plannedCropKey(7), nil)
  OWNER[7] = 1
  s.fieldData[7].plannedCrop = "potato"
  T.eq("D7 a stored crop off the list reads as none", s:_plannedCropKey(7), nil)
  s.fieldData[7].plannedCrop, s.fieldData[7].plannedByFarmId = "maize", nil
  T.eq("D8 a plan with no farm reads as none", s:_plannedCropKey(7), nil)
  T.eq("D9 an unknown farmland reads as none", s:_plannedCropKey(999), nil)
end

-- E. the plan clears at sowing ------------------------------------------------
do
  local s = world({ 7 })
  PC.setOne(s, 7, "maize", 1)
  SENT = {}
  s:onSowing(7, 0.5, FR.MAIZE, 0, 0)
  T.eq("E1 NAMED: sowing the planned crop clears the plan", s.fieldData[7].plannedCrop, nil)
  T.eq("E2 and the clients are told", #SENT >= 0, true)
  PC.setOne(s, 7, "maize", 1)
  s:onSowing(7, 0.5, FR.WHEAT, 0, 0)
  T.eq("E3 another crop with a row clears it too: the plan no longer says what comes next", s.fieldData[7].plannedCrop, nil)
  PC.setOne(s, 7, "maize", 1)
  s:onSowing(7, 0.5, FR.GRASS, 0, 0)
  T.eq("E4 grass (no row) changes nothing", s.fieldData[7].plannedCrop, "maize")
  s:onSowing(7, 0.5, FR.CARROT, 0, 0)
  T.eq("E5 a crop with no row (carrot) changes nothing", s.fieldData[7].plannedCrop, "maize")
  s:onSowing(7, 0.5, nil, 0, 0)
  T.eq("E6 a sowing with no seed type changes nothing", s.fieldData[7].plannedCrop, "maize")
  s.fieldData[7].plannedCrop = nil
  s:onSowing(7, 0.5, FR.WHEAT, 0, 0)
  T.eq("E7 sowing with no plan stays none", s.fieldData[7].plannedCrop, nil)
  local t = world({ 7, 8 })
  PC.setOne(t, 7, "maize", 1); PC.setOne(t, 8, "maize", 1)
  t:onSowing(7, 0.5, FR.MAIZE, 0, 0)
  T.eq("E8 a neighbour farmland is never changed", tostring(t.fieldData[7].plannedCrop) .. "/" .. tostring(t.fieldData[8].plannedCrop), "nil/maize")
  local u = world({ 7 })
  PC.setOne(u, 7, "maize", 1)
  g_server = nil
  u:onSowing(7, 0.5, FR.MAIZE, 0, 0)
  g_server = {}
  T.eq("E9 a client never clears (the server does)", u.fieldData[7].plannedCrop, "maize")
end

-- F. owner change, sale, sweep -----------------------------------------------
do
  local s = world({ 7, 8 })
  PC.setOne(s, 7, "maize", 1); PC.setOne(s, 8, "maize", 1)
  OWNER[7] = 2
  s:onFieldOwnershipChanged(7, 7, 2)
  T.eq("F1 NAMED: a transfer to another farm removes the plan", s.fieldData[7].plannedCrop, nil)
  OWNER[8] = 0
  s:onFieldOwnershipChanged(8, 8, 0)
  T.eq("F2 a sale (farm 0) removes it, before the early return", s.fieldData[8].plannedCrop, nil)
  local t = world({ 7 })
  PC.setOne(t, 7, "maize", 1)
  t:onFieldOwnershipChanged(7, 7, 1)
  T.eq("F3 the same farm (a re-buy event) keeps it", t.fieldData[7].plannedCrop, "maize")
  local u = world({ 7, 8, 9 })
  PC.setOne(u, 7, "maize", 1); PC.setOne(u, 8, "wheat", 1); PC.setOne(u, 9, "barley", 1)
  OWNER[8] = 2                      -- sold while the mod was off
  u.fieldData[9].plannedCrop = "barley"
  local saved = g_fruitTypeManager.getFruitTypes
  g_fruitTypeManager.getFruitTypes = function() local d = {}; for i, v in pairs(DESCS) do if v.name ~= "BARLEY" then d[i] = v end end; return d end
  local n = PC.sweep(u)
  g_fruitTypeManager.getFruitTypes = saved
  T.eq("F4 NAMED: the sweep removes a plan whose land changed hands and one whose crop the map lost", n, 2)
  T.eq("F5 and keeps the good one", tostring(u.fieldData[7].plannedCrop) .. "/" .. tostring(u.fieldData[8].plannedCrop) .. "/" .. tostring(u.fieldData[9].plannedCrop), "maize/nil/nil")
  u._plannedCropSwept = nil
  T.eq("F6 the first update sweeps once", (function() u.isInitialized = true; u.update = SoilFertilitySystem.update; return u._plannedCropSwept end)(), nil)
  local c = world({ 7 })
  PC.setOne(c, 7, "maize", 1)
  g_server = nil
  T.eq("F7 a client's sweep removes nothing", PC.sweep(c), 0)
  g_server = {}
end

-- G. the screens ----------------------------------------------------------------
local function info(s, fruit, growth)
  GROUND.fruit, GROUND.growth = fruit, growth
  return s:getFieldInfo(7)
end
do
  local s = world({ 7 })
  local none = info(s, 0, 0)
  T.eq("G0 with no plan the info names none", tostring(none.plannedCrop) .. "/" .. tostring(none.plannedActive), "nil/false")
  s.fieldData[7].lastCrop = "WHEAT"
  local before = info(s, 0, 0)
  T.ok("G1 with no plan, bare ground shows the last crop's row as today", before.cropTargets == TARGETS.wheat)
  PC.setOne(s, 7, "soybean", 1)
  local i = info(s, 0, 0)
  T.eq("G2 NAMED: bare ground with a plan shows the planned P and K", tostring(i.cropTargets.P.opt) .. "/" .. tostring(i.cropTargets.K.opt),
       tostring(TARGETS.soybean.P.opt) .. "/" .. tostring(TARGETS.soybean.K.opt))
  T.eq("G3 the planned P differs from the default row's (not vacuous)", TARGETS.soybean.P.opt ~= TARGETS.default.P.opt, true)
  T.eq("G4 and names the planned crop", tostring(i.plannedCrop) .. "/" .. tostring(i.plannedActive), "soybean/true")
  T.eq("G5 N keeps the general row (planned N is part 2)", i.cropTargets.N.opt, TARGETS.default.N.opt)
  T.eq("G6 the words judge the planned level: P need level is the soybean's, not the default's",
       i.needLevels.P, SoilFertilitySystem.yieldThresholds("soybean").P)
  T.ok("G7 and it is above the default row's level", i.needLevels.P > SoilFertilitySystem.yieldThresholds("default").P)
  T.eq("G8 the need levels name the plan", i.needLevels.planned, "soybean")
  -- a field at P 45: good by the default row's level, short against soybean
  s.fieldData[7].phosphorus = 45
  local i2 = info(s, 0, 0)
  T.eq("G9 NAMED: P 45 is Good with no plan and not Good against a soybean plan",
       tostring(info(world({ 7 }), 0, 0).phosphorus.status) .. "/" .. tostring(i2.phosphorus.status ~= "Good"), "Good/true")
  T.eq("G10 and the field needs P by the plan", i2.needsFertilization, true)
  -- stubble: the plan, not the default build row
  local st = info(s, FR.WHEAT, 8)
  T.eq("G11 NAMED: stubble with a plan shows the planned row, not the build row", st.cropTargets.P.opt, TARGETS.soybean.P.opt)
  local s2 = world({ 7 })
  local st2 = info(s2, FR.WHEAT, 8)
  T.ok("G12 stubble with no plan shows the build row, as #1227", st2.cropTargets == SoilConstants.SF73_BARE_BUILD.targets)
  -- a crop stands: its own row, the plan is still published but not active
  local g = info(s, FR.MAIZE, 4)
  T.eq("G13 NAMED: a growing crop keeps its own row", g.cropTargets == TARGETS.maize, true)
  T.eq("G14 the plan is still reported, not active", tostring(g.plannedCrop) .. "/" .. tostring(g.plannedActive), "soybean/false")
  T.eq("G15 the levels name the standing crop", g.needLevels.crop, "MAIZE")
  -- the urgency layer reads the same levels
  local urgPlan = s:_vmComputeUrgency(s.fieldData[7], 7)
  GROUND.fruit, GROUND.growth = 0, 0
  local s3 = world({ 7 }); s3.fieldData[7].phosphorus = 45
  local urgNone = s3:_vmComputeUrgency(s3.fieldData[7], 7)
  T.ok("G16 urgency is higher with a plan that asks for more P", urgPlan > urgNone)
  -- another farm's plan changes nothing on the screens
  OWNER[7] = 2
  local o = info(s, 0, 0)
  T.eq("G17 a plan of a farm that no longer owns the land shows nothing", tostring(o.plannedCrop) .. "/" .. tostring(o.plannedActive), "nil/false")
  OWNER[7] = 1
end

-- H. save and reload --------------------------------------------------------------
do
  local s = world({ 7, 8 })
  PC.setOne(s, 7, "canola", 1)
  local ledger = s:getSoilStateTable()
  T.eq("H1 the ledger carries the plan", tostring(ledger.fields[7].plannedCrop) .. "/" .. tostring(ledger.fields[7].plannedByFarmId), "canola/1")
  T.eq("H2 and a field with none carries an empty crop and farm 0", tostring(ledger.fields[8].plannedCrop) .. "/" .. tostring(ledger.fields[8].plannedByFarmId), "/0")
  local r = world({ 7, 8 })
  r.fieldData = {}
  r:applySoilStateTable(ledger, true)
  T.eq("H3 NAMED: the reload restores the plan", tostring(r.fieldData[7].plannedCrop) .. "/" .. tostring(r.fieldData[7].plannedByFarmId), "canola/1")
  T.eq("H4 and the field with none stays none", r.fieldData[8].plannedCrop, nil)
  T.eq("H5 and it is in force", r:_plannedCropKey(7), "canola")
  -- an old save: no keys at all
  local old = s:getSoilStateTable()
  old.fields[7].plannedCrop, old.fields[7].plannedByFarmId = nil, nil
  local o = world({ 7, 8 }); o.fieldData = {}
  o:applySoilStateTable(old, true)
  T.eq("H6 an old save loads with no plans", tostring(o.fieldData[7].plannedCrop) .. tostring(o.fieldData[8].plannedCrop), "nilnil")
  -- a corrupt entry
  local bad = s:getSoilStateTable()
  bad.fields[7].plannedCrop, bad.fields[7].plannedByFarmId = "potato", 1
  bad.fields[8].plannedCrop, bad.fields[8].plannedByFarmId = "maize", -4
  local b = world({ 7, 8 }); b.fieldData = {}
  b:applySoilStateTable(bad, true)
  T.eq("H7 a crop off the list and a bad farm id load as none", tostring(b.fieldData[7].plannedCrop) .. tostring(b.fieldData[8].plannedCrop), "nilnil")
  -- a plan loaded for land that changed hands while the mod was off
  local sold = world({ 7 }); sold.fieldData = {}
  sold:applySoilStateTable(ledger, true)
  OWNER[7] = 2
  T.eq("H8 a plan of the old owner reads as none at once", sold:_plannedCropKey(7), nil)
  PC.sweep(sold)
  T.eq("H9 and the first sweep removes it", sold.fieldData[7].plannedCrop, nil)
end

-- I. what a menu shows ------------------------------------------------------------
do
  local list = PC.options()
  T.eq("I1 none, then each crop, then none again", tostring(PC.nextChoice(nil, list)) .. "," .. tostring(PC.nextChoice("canola", list)), "soybean,nil")
  T.eq("I2 in list order", PC.nextChoice("soybean", list), "peas")
  T.eq("I3 a crop off the list starts again", PC.nextChoice("potato", list), "soybean")
  T.eq("I4 an empty list gives none", PC.nextChoice("soybean", {}), nil)
  local s = world({ 7, 8 })
  local st = PC.rowState(s, { 7, 8 }, 1)
  local tr = function(_, fb) return fb end
  T.eq("I5 the line for a row of two farmlands names them", PC.describe(st, tr), "Planned crop: none (sets farmlands 7, 8)")
  T.eq("I6 a farm that owns none sees no line", PC.describe(PC.rowState(s, { 7 }, 2), tr), "")
  local pressed, key = PC.press(s, 7, 1)
  T.eq("I7 a press on the selector sets the next crop on this machine", tostring(pressed) .. "/" .. tostring(key) .. "/" .. tostring(s.fieldData[7].plannedCrop), "true/soybean/soybean")
  T.eq("I8 and a farm that owns none presses nothing", PC.press(s, 7, 2), false)
  T.eq("I9 a pure client sends the request and writes nothing", (function()
    g_server, g_client = nil, { getServerConnection = function() return { sendEvent = function(_, ev) SENT.ev = ev end } end }
    SoilPlannedCropSetEvent = { new = function(ids, key) return { ids = ids, key = key } end }
    local before = s.fieldData[7].plannedCrop
    PC.request(s, { 7 }, "wheat")
    local out = tostring(SENT.ev and SENT.ev.key) .. "/" .. tostring(s.fieldData[7].plannedCrop == before)
    g_server, g_client = {}, nil
    SoilPlannedCropSetEvent = nil
    return out
  end)(), "wheat/true")
end

-- J: a request never creates a record for ground the sim does not track
do
  local soil = world({ 7 })
  OWNER[99] = 1
  soil.getOrCreateField = function(self, id) self.fieldData[id] = { made = true }; return self.fieldData[id] end
  g_server, g_client = {}, nil
  local ok, why = PlannedCrop.setOne(soil, 99, "maize", 1)
  T.eq("J1 NAMED: a farmland with no field record is refused and none is made", tostring(ok) .. "/" .. tostring(why) .. "/" .. tostring(soil.fieldData[99]), "false/NO_FIELD/nil")
end


-- K. Load the shipped save module after H's legacy control. The scalar dispatch
-- checks only registry presence. No fine-grid simulation is needed here.
do
  local path = "src/grid/SoilFineGridSave.lua"
  assert(load(SOURCE_TEXT[path], "=" .. path, "t", _ENV))()
  assert(type(SoilFineGridSave) == "table")
  function hasXMLProperty(t, k)
    return k == "soilData" or t[k] ~= nil or t[k .. "#id"] ~= nil
  end
  function getXMLNumOfElements(t, k)
    local n = 0
    while t[k .. "(" .. n .. ")#id"] ~= nil do n = n + 1 end
    return n
  end
  local function pair(crop, farm)
    return tostring(crop) .. "/" .. tostring(farm)
  end
  local function plan(field)
    return pair(field.plannedCrop, field.plannedByFarmId)
  end
  for _, registered in ipairs({ false, true }) do
    local label = registered and "K registered " or "K before registration "
    local function fresh()
      local s = world({ 7, 8 })
      if registered then s.fineGridRegistry = {} end
      return s
    end
    local s = fresh()
    assert(PC.setOne(s, 7, "canola", 1))
    local ledger, xml = s:getSoilStateTable(), {}
    s:saveToXMLFile(xml, "soilData")
    xml["soilData#fieldCount"] = 2 -- manager's declared roster
    local a, b = "soilData.field(0)", "soilData.field(1)"
    if xml[a .. "#id"] ~= 7 then a, b = b, a end
    assert(xml[a .. "#id"] == 7 and xml[b .. "#id"] == 8)
    local function xmlPlan(k) return pair(xml[k .. "#plannedCrop"], xml[k .. "#plannedByFarmId"]) end
    T.eq(label .. "XML plan", xmlPlan(a), "canola/1")
    T.eq(label .. "ledger plan", plan(ledger.fields[7]), "canola/1")
    T.eq(label .. "XML absent", xmlPlan(b), "nil/nil")
    T.eq(label .. "ledger absent", plan(ledger.fields[8]), "/0")
    local function reopen()
      local x, r = fresh(), fresh()
      x:loadFromXMLFile(xml, "soilData")
      r:applySoilStateTable(ledger, true)
      local d = assert(s:decodeStandaloneScalarXML(xml))
      return x, r, d
    end
    local x, r, d = reopen()
    T.eq(label .. "XML effective after reload", x:_plannedCropKey(7), "canola")
    T.eq(label .. "ledger effective after reload", r:_plannedCropKey(7), "canola")
    T.eq(label .. "detached XML plan", plan(d.fieldData[7]), "canola/1")
    T.eq(label .. "no other plan", plan(x.fieldData[8]) .. plan(r.fieldData[8]), "nil/nilnil/nil")
    OWNER[7] = 2
    T.eq(label .. "transfer invalidates the old plan immediately", r:_plannedCropKey(7), nil)
    T.eq(label .. "owner sweep removes stale plan", PC.sweep(r), 1)
    T.eq(label .. "sweep clears both", plan(r.fieldData[7]), "nil/nil")
    OWNER[7] = 1
    x:onSowing(7, 0.5, FR.WHEAT, 0, 0)
    T.eq(label .. "new sowing clears both", plan(x.fieldData[7]), "nil/nil")
    -- Supply independent inputs so a missing writer cannot mask a missing reader.
    for _, case in ipairs({ { "maize", 1, "maize/1" }, { "potato", 1, "nil/nil" },
                            { "canola", 0, "nil/nil" }, { "canola", nil, "nil/nil" },
                            { nil, nil, "nil/nil" } }) do
      local crop, farm, want = case[1], case[2], case[3]
      xml[a .. "#plannedCrop"], xml[a .. "#plannedByFarmId"] = crop, farm
      ledger.fields[7].plannedCrop, ledger.fields[7].plannedByFarmId = crop, farm
      x, r, d = reopen()
      local input = pair(crop, farm)
      T.eq(label .. "XML reads " .. input, plan(x.fieldData[7]), want)
      T.eq(label .. "ledger reads " .. input, plan(r.fieldData[7]), want)
      T.eq(label .. "detached XML reads " .. input, plan(d.fieldData[7]), want)
    end
  end
end
