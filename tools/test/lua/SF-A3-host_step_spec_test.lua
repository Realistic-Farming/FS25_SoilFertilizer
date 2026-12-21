-- SF-A3-host_step_spec_test.lua
--
-- #1210, the shared host step (src/carry/HostStep.lua, src/carry/PestCarry.lua): the host read over the field
-- polygons, the host start and end with hysteresis and the cut deferral, the shared month
-- clock, the worked share per tillage class through the real hooks, and the save and load
-- of the shared fields. Spec SF-A3 (disease carry-over), section 7 rules 1 to 3 and the
-- "Shared host step: contract"; acceptance A6 (clock), A9, A15, A16, A17, A18, A19 (shared
-- part), A26, A27 and A28 (the deferral).
--
-- THE DEFECT: development 9b36da8c has no host. The daily pass grows disease and pest on
-- every field, with or without a crop (SoilFertilitySystem.lua:5758-5826), and nothing
-- tells a living crop from stubble. In game on 9b36da8c a harvested wheat field with no
-- crop went from 0 to 3.27 disease in six days (probe 2026-12-06).
--
-- The world (fruit types, pixel map, density-map objects, fields, FieldState) is
-- SF-A3-host_world.lua. Each row drives production's own entries: updateDailySoil and
-- update() frames, the real _hostReadTick, onHarvest, onSowing and the tillage hooks.
--
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/FieldSentry.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/DiseaseSystem.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua, src/hooks/HookManager.lua, tools/test/lua/SF-A3-host_world.lua

getXMLBool = getXMLBool or function(handle, key) if handle then return handle[key] end end
setXMLBool = setXMLBool or function(handle, key, value) if handle then handle[key] = value end end

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

-- A read taken for a day, through the real job.
local function readNow(sys, id, day)
  sys._dailyBatchDay = day
  sys:_requestHostRead(id, day)
  HW.pumpReads(sys)
  return sys:_livingHostAt(id)
end

local function stepNow(sys, id, day)
  readNow(sys, id, day)
  return sys:_hostStep(id, sys.fieldData[id])
end

-- A 1 ha field (100 x 100 m, 2,500 pixels) on farmland 1, inside a larger farmland.
local function oneField()
  HW.reset()
  HW.farmland(1, -20, -20, 140, 140)
  HW.field(1, 0, 0, 100, 100)
end

-- ══════════════════════════════════════════════════════════
-- R: THE POLYGON READ (A17)
-- ══════════════════════════════════════════════════════════
group("R read", function()
  oneField()
  HW.paint(1, "WHEAT", 4, 0.98)
  HW.paint(1, "WHEAT", 10, 0.02, { from = 0.98 })      -- wheel tracks: state 10 = cut
  local sys = HW.system({ [1] = HW.newField() })
  local r = readNow(sys, 1, 101)
  T.eq("R1 the read is the polygon read", r and r.source, "poly")
  T.eq("R1b its pixel total is the field's (2,500), from the ground map", r and r.total, 2500)
  T.eq("R2 growing wheat with 2 % wheel tracks: living 2,450", r and r.living, 2450)
  T.eq("R2b the tracks (state 10, the wheel state = the cut state) count as cut", r and r.cut, 50)
  T.eq("R3 the crop is wheat", r and r.crop, "wheat")
  T.eq("R4 the read keeps the modal living state", r and r.byFruit.wheat.modalState, 4)
  T.eq("R4b and wheat's minHarvestingGrowthState", r and r.byFruit.wheat.minHarvestState, 8)
  local ev = sys:_hostStep(1, sys.fieldData[1])
  T.eq("R5 a wheat field with wheel tracks starts a wheat host", ev.started, "wheat")
  T.eq("R5b hostGrowthState 4, hostMinHarvestState 8",
       tostring(sys.fieldData[1].hostGrowthState) .. "/" .. tostring(sys.fieldData[1].hostMinHarvestState), "4/8")
  T.ok("R6 the read sliced the polygon: more than one execute per present fruit", HW.stats.executes > 10)
  HW.paint(1, "WHEAT", 10, 0.30, { from = 0.68 })      -- more tracks: 32 % cut
  ev = stepNow(sys, 1, 102)
  T.ok("R7 the host stays at 68 % living (between the thresholds)", ev.ended == nil and sys.fieldData[1].hostLive == true)
end)

group("R withered, cut and bare", function()
  oneField()
  HW.paint(1, "WHEAT", 9, 1.0)
  local sys = HW.system({ [1] = HW.newField() })
  local r = readNow(sys, 1, 101)
  T.eq("R8 withered wheat (state 9) reads withered", r and r.withered, 2500)
  T.eq("R8b and not living", r and r.living, 0)
  HW.paint(1, nil, 0, 1.0)
  r = readNow(sys, 1, 102)
  T.eq("R9 a cultivated field reads bare (no fruit)", r and r.bare, 2500)
  T.eq("R9b no crop", r and r.crop, nil)
end)

group("R meadow and cover crops", function()
  oneField()
  HW.paint(1, "MEADOW", 2, 0.08)
  HW.paint(1, "MEADOW", 3, 0.06, { from = 0.08 })
  HW.paint(1, "MEADOW", 4, 0.06, { from = 0.14 })
  local sys = HW.system({ [1] = HW.newField() })
  local r = readNow(sys, 1, 101)
  T.eq("R10 a bare field with 20 % MEADOW (states 2, 3 and 4) reads 0 living", r and r.living, 0)
  T.eq("R10b MEADOW is bare in every state", r and r.bare, 2500)
  local ev = sys:_hostStep(1, sys.fieldData[1])
  T.ok("R10c no host start, and MEADOW is never the host crop", ev.started == nil and sys.fieldData[1].hostCrop == nil)
  HW.paint(1, "MEADOW", 3, 1.0)
  ev = stepNow(sys, 1, 102)
  T.ok("R11 a field all green MEADOW (state 3) is never a host", ev.started == nil and sys.fieldData[1].hostLive == false)
  HW.paint(1, "OILSEEDRADISH", 2, 1.0)
  ev = stepNow(sys, 1, 103)
  T.ok("R12 a cover crop in NON_CROP_NAMES (oilseed radish) is not a host", ev.started == nil)
  HW.paint(1, "GRASS", 5, 1.0)
  ev = stepNow(sys, 1, 104)
  T.eq("R13 mown grass (perennial forage, cut state 5) counts as living: a grass host", ev.started, "grass")
end)

group("R two fields and a neighbour", function()
  HW.reset()
  HW.farmland(1, 0, 0, 220, 100)
  HW.field(1, 0, 0, 100, 100)
  HW.field(1, 120, 0, 100, 100)
  HW.farmland(2, 240, 0, 100, 100)
  HW.field(2, 240, 0, 100, 100)
  HW.paint(1, "WHEAT", 4, 0.40, { field = 1 })
  HW.paint(1, "WHEAT", 4, 0.70, { field = 2 })
  HW.paint(2, "WHEAT", 4, 1.0)
  local sys = HW.system({ [1] = HW.newField(), [2] = HW.newField() })
  local r = readNow(sys, 1, 101)
  T.eq("R14 a farmland with two fields counts both polygons (5,000 px)", r and r.total, 5000)
  T.eq("R14b living 1,000 + 1,750", r and r.living, 2750)
  T.ok("R15 pixels of the neighbouring farmland are not counted", r and r.total == 5000 and r.living < 5000)
  local ev = sys:_hostStep(1, sys.fieldData[1])
  T.eq("R16 55 % living over the two fields starts a host", ev.started, "wheat")
end)

group("R the point grid", function()
  oneField()
  HW.paint(1, "WHEAT", 10, 1.0)                        -- stubble on the field
  HW.paintOffField(1, "MEADOW", 3)
  HW.paintOffField(1, "WHEAT", 4)                       -- green wheat OFF the field, on the farmland
  g_fieldManager.fields[1].getDensityMapPolygon = function() return nil end   -- polygon read fails
  -- A concave field: its polygon's bounding box covers farmland ground off the field.
  g_fieldManager.fields[1].polygonPoints = HW.nodesFor(-20, -20, 140, 140)
  local sys = HW.system({ [1] = HW.newField({ hostLive = true, hostCrop = "wheat" }) })
  local r = readNow(sys, 1, 101)
  T.eq("R17 with no polygon read the point grid reads", r and r.source, "grid")
  T.eq("R17b the grid counts no point with groundType NONE (no living off-field wheat)", r and r.living, 0)
  T.ok("R17c and counts the field's stubble points as cut", r and r.cut > 0 and r.cut == r.total)
  local ev = sys:_hostStep(1, sys.fieldData[1])
  T.eq("R17d the stubble ends the host", ev.ended, "wheat")
end)

group("R large field circle", function()
  HW.reset()
  HW.farmland(1, 0, 0, 250, 400)
  HW.field(1, 0, 0, 250, 400)                           -- 10 ha
  HW.paint(1, "WHEAT", 6, 1.0)
  local sys = HW.system({ [1] = HW.newField({ hostLive = true, hostCrop = "wheat" }) })
  -- A 60 m circle around the label: about 1.13 ha, 11 % of the field, cultivated.
  local cx, cz = 125, 200
  for i, col in pairs(HW.PIX) do
    for j, p in pairs(col) do
      local x, z = i * 2 + 1, j * 2 + 1
      if (x - cx) ^ 2 + (z - cz) ^ 2 <= 3600 then p.fruit = nil; p.state = 0 end
    end
  end
  local ev = stepNow(sys, 1, 101)
  T.ok("R18 a 60 m circle cultivated around the label of a 10 ha field: still a host",
       ev.ended == nil and sys.fieldData[1].hostLive == true)
  HW.paint(1, "WHEAT", 10, 0.80)
  ev = stepNow(sys, 1, 102)
  T.eq("R19 80 % of the pixels stubble: host end", ev.ended, "wheat")
end)

-- ══════════════════════════════════════════════════════════
-- H: HYSTERESIS, THE CUT DEFERRAL AND onHarvest (A26, A28)
-- ══════════════════════════════════════════════════════════
group("H hysteresis", function()
  oneField()
  local sys = HW.system({ [1] = HW.newField() })
  HW.paint(1, "BARLEY", 2, 0.45)
  local ev = stepNow(sys, 1, 101)
  T.ok("H1 45 % sown: no host start", ev.started == nil and sys.fieldData[1].hostLive == false)
  HW.paint(1, "BARLEY", 2, 0.55)
  ev = stepNow(sys, 1, 102)
  T.eq("H2 55 % sown: host start", ev.started, "barley")
  HW.paint(1, "BARLEY", 3, 1.0)                        -- the field fills in
  HW.paint(1, nil, 0, 0.70)                            -- 30 % left living
  ev = stepNow(sys, 1, 103)
  T.ok("H3 30 % living: the host stays", ev.ended == nil and sys.fieldData[1].hostLive == true)
  HW.paint(1, nil, 0, 0.76)                            -- 24 % left
  ev = stepNow(sys, 1, 104)
  T.eq("H4 24 % living: host end", ev.ended, "barley")
  T.eq("H4b hostCrop clears", sys.fieldData[1].hostCrop, nil)
end)

group("H crop change", function()
  oneField()
  local sys = HW.system({ [1] = HW.newField({ hostLive = true, hostCrop = "wheat", sownAfterEnd = true,
                                               tillPlough = 0.4, hostPeak = 22 }) })
  HW.paint(1, "CANOLA", 3, 1.0)
  local ev = stepNow(sys, 1, 101)
  T.ok("H5 a crop change in one pass gives both events", ev.ended == "wheat" and ev.started == "canola")
  T.eq("H5b the host start resets the worked shares", sys.fieldData[1].tillPlough, 0)
  T.eq("H5c and hostPeak", sys.fieldData[1].hostPeak, 0)
  T.eq("H5d the host end cleared sownAfterEnd", sys.fieldData[1].sownAfterEnd, false)
end)

group("H harvest", function()
  oneField()
  HW.paint(1, "WHEAT", 8, 1.0)
  local field = HW.newField({ diseasePressure = 31, activeDisease = "septoria_tritici", fungicideDaysLeft = 5 })
  local sys = HW.system({ [1] = field })
  HW.runDay(sys, 101)
  T.eq("H6 a ripe wheat field is a wheat host", field.hostCrop, "wheat")
  -- The helper harvests the whole field on day 101: onHarvest once per frame of cutting.
  local before = { field.diseasePressure, field.activeDisease }
  for _ = 1, 3000 do sys:onHarvest(1, 2, 13, 0.6, 13) end
  HW.paint(1, "WHEAT", 10, 1.0)
  T.eq("H7 3,000 onHarvest calls set cutSincePass", field.cutSincePass, true)
  T.ok("H7b and change no disease value (pressure, name)",
       field.diseasePressure == before[1] and field.activeDisease == before[2])
  T.eq("H7c fungicideDaysLeft is 0 (today's idempotent reset, kept)", field.fungicideDaysLeft, 0)
  HW.runDay(sys, 102)
  T.eq("H8 the pass after the harvest day is deferred (pendingEnd)", field._hostEvent.pendingEnd, true)
  T.eq("H8b the host is still stored", field.hostLive, true)
  T.eq("H8c and cutSincePass is cleared by the pass", field.cutSincePass, false)
  HW.runDay(sys, 103)
  T.eq("H9 the next pass with no cut ends the host", field._hostEvent.ended, "wheat")
  T.eq("H9b hostLive false", field.hostLive, false)
end)

group("H sowing", function()
  oneField()
  local field = HW.newField({ hostLive = false })
  local sys = HW.system({ [1] = field })
  sys:onSowing(1, 0.01, 2, 0)
  T.eq("H10 onSowing sets sownAfterEnd", field.sownAfterEnd, true)
  T.eq("H10b and sownCrop", field.sownCrop, "WHEAT")
  -- With no read of the ground at all, the crop sown since the last end is the host.
  g_fieldManager.fields[1].getDensityMapPolygon = function() return nil end
  g_fieldManager.fields[1].polygonPoints = {}
  sys._farmlandPolygons = nil
  sys._dailyBatchDay = 101
  local ev = sys:_hostStep(1, field)
  T.eq("H11 no read possible: the crop sown since the last host end starts the host", ev.started, "wheat")
  local field2 = HW.newField({ sownCrop = "WHEAT" })   -- hostLive nil, a new career
  sys.fieldData[2] = field2
  ev = sys:_hostStep(2, field2)
  T.ok("H12 sownCrop alone (hostLive nil, no read) makes no host event", ev.started == nil and field2.hostLive == nil)
end)


group("H catch-up harvest", function()
  oneField()
  HW.paint(1, "WHEAT", 8, 1.0)
  local field = HW.newField()
  local sys = HW.system({ [1] = field })
  HW.runDay(sys, 201)
  for _ = 1, 50 do sys:onHarvest(1, 2, 13, 0.6, 13) end
  HW.paint(1, "WHEAT", 10, 1.0)
  HW.runDay(sys, 204, { elapsed = 3 })                    -- a 3-day skip right after the harvest
  T.eq("H13 a catch-up batch after a harvest still defers the host end (repeats do not end it)",
       field.hostLive, true)
  T.eq("H13b the batch's event keeps the deferral", field._hostEvent.pendingEnd, true)
  HW.runDay(sys, 205)
  T.eq("H13c the next batch ends the host", field.hostLive, false)
end)

group("H sow after harvest", function()
  oneField()
  HW.paint(1, "WHEAT", 8, 1.0)
  local field = HW.newField()
  local sys = HW.system({ [1] = field })
  HW.runDay(sys, 301)
  for _ = 1, 50 do sys:onHarvest(1, 2, 13, 0.6, 13) end
  HW.paint(1, "WHEAT", 10, 1.0)
  sys:onSowing(1, 0.3, 4, 0)                             -- canola drilled the same day, 30 %
  HW.paint(1, "CANOLA", 1, 0.30)
  HW.runDay(sys, 302)                                    -- deferred
  HW.runDay(sys, 303)                                    -- wheat ends; canola below half
  T.ok("H14 the wheat host ends and the crop drilled after the harvest starts at once (rule 2b)",
       field._hostEvent.ended == "wheat" and field._hostEvent.started == "canola" and field.hostCrop == "canola")
  T.eq("H14b a crop drilled after the harvest keeps sownAfterEnd", field.sownAfterEnd, true)
  -- a crop ploughed in without a harvest
  oneField()
  HW.paint(1, "BARLEY", 4, 1.0)
  local g = HW.newField()
  local sys2 = HW.system({ [1] = g })
  sys2:onSowing(1, 1.0, 3, 0)
  HW.runDay(sys2, 401)
  HW.paint(1, nil, 0, 1.0)                               -- ploughed in
  HW.runDay(sys2, 402)
  T.ok("H15 a crop ploughed in without a harvest: host end clears sownAfterEnd",
       g.hostLive == false and g.sownAfterEnd == false)
end)

group("H sownCrop non-crop", function()
  HW.reset()
  local f = HW.newField({ hostLive = false, sownAfterEnd = true, sownCrop = "OILSEEDRADISH" })
  local sys = HW.system({ [1] = f })
  sys._dailyBatchDay = 501
  local ev = sys:_hostStep(1, f)
  T.ok("H16 no read and a cover crop sown: no host start", ev.started == nil and f.hostLive == false)
end)

group("H drain", function()
  oneField()
  HW.paint(1, "WHEAT", 4, 1.0)
  local f = HW.newField()
  local sys = HW.system({ [1] = f })
  local grids = 0
  local orig = sys._hostGridRead
  sys._hostGridRead = function(...) grids = grids + 1; return orig(...) end
  g_currentMission.environment.currentDay = 601
  sys:updateDailySoil(1)
  g_currentMission.environment.currentDay = 602
  sys:updateDailySoil(1)                                 -- the next day arrived first: it waits
  sys:_drainDailyBatchSync()                                  -- the late batch runs by budget
  T.eq("H17 the drain of a late batch reads no point grid", grids, 0)
  T.eq("H17b and the field keeps its state (no read, no event)", f.hostLive, nil)
end)


group("H30 resow", function()
  -- A30: harvest wheat and drill wheat on the same day (1 day per month)
  oneField()
  HW.paint(1, "WHEAT", 8, 1.0)
  local f = HW.newField()
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 701)
  for _ = 1, 20 do sys:onHarvest(1, 2, 13, 0.6, 13) end
  sys:onSowing(1, 1.0, 2, 0)                             -- wheat drilled into the stubble
  HW.paint(1, "WHEAT", 1, 1.0)
  HW.runDay(sys, 702)
  T.eq("H30 the pass with a cut since the last pass waits", f._hostEvent.pendingEnd, true)
  HW.runDay(sys, 703)
  T.ok("H30b the next pass ends the old wheat and starts the new wheat", f._hostEvent.ended == "wheat" and f._hostEvent.started == "wheat")
  HW.runDay(sys, 704)
  T.ok("H30c and only once", f._hostEvent.ended == nil and f._hostEvent.started == nil and f.hostLive == true)
  -- a sowing with no cut in the cycle changes nothing
  oneField()
  HW.paint(1, "WHEAT", 3, 1.0)
  local g = HW.newField()
  local sys2 = HW.system({ [1] = g })
  HW.runDay(sys2, 801)
  sys2:onSowing(1, 0.2, 2, 0)                            -- re-drilling a gap, no harvest
  HW.runDay(sys2, 802)
  T.ok("H30d a sowing with no cut in the cycle makes no end", g._hostEvent.ended == nil and g.hostLive == true)
end)

group("H mixed farmland", function()
  HW.reset()
  HW.farmland(1, 0, 0, 200, 50)
  HW.field(1, 0, 0, 50, 50); HW.field(1, 50, 0, 50, 50); HW.field(1, 100, 0, 40, 50); HW.field(1, 140, 0, 60, 50)
  HW.paint(1, "WHEAT", 4, 1.0, { field = 1 })            -- 25 %
  HW.paint(1, "BARLEY", 4, 1.0, { field = 2 })           -- 25 %
  HW.paint(1, "OAT", 4, 1.0, { field = 3 })              -- 20 %, field 4 bare (30 %)
  local f = HW.newField()
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 901)
  HW.runDay(sys, 902)
  T.eq("H31 a mixed farmland whose largest crop is at the end share does not start a host (no daily end and start)", f.hostLive, false)
end)

group("H regrowth", function()
  oneField()
  HW.paint(1, "WHEAT", 8, 1.0)
  local f = HW.newField()
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 1001)
  for _ = 1, 5 do sys:onHarvest(1, 2, 13, 0.6, 13) end   -- a strip cut, most still standing
  HW.paint(1, "WHEAT", 10, 0.10)
  HW.runDay(sys, 1002)
  T.eq("H32 a partial cut marks the host as cut", f.cutThisHost, true)
  HW.runDay(sys, 1003)
  T.eq("H32b a pass with no cut that reads the crop standing clears the mark", f.cutThisHost, false)
end)

-- ══════════════════════════════════════════════════════════
-- L: LOAD AND THE BATCH WAIT (A27)
-- ══════════════════════════════════════════════════════════
group("L load", function()
  oneField()
  HW.paint(1, "POTATO", 5, 1.0)
  HW.farmland(2, 200, 0, 100, 100)
  HW.field(2, 200, 0, 100, 100)
  HW.paint(2, "WHEAT", 4, 1.0)
  local f1 = HW.newField({ hostLive = true, hostCrop = "potato" })   -- a stored host
  local f2 = HW.newField({ diseasePressure = 30 })                    -- an old save: no hostLive
  local sys = HW.system({ [1] = f1, [2] = f2 })
  sys:update(16)
  T.ok("L1 after load (first update) a host read is queued or running for every active field",
       sys:_hostReadPending(1) and sys:_hostReadPending(2))
  HW.pumpReads(sys)
  T.eq("L2 the load read refreshes the stored host's growth state (not saved)", f1.hostGrowthState, 5)
  T.eq("L2b and makes no host event on the old save's field", f2.hostLive, nil)
  local frames = HW.runDay(sys, 101)
  T.ok("L3 the day's batch waited on its host reads (more than one frame)", frames > 1)
  T.eq("L4 old save, standing crop, sownCrop nil: the first pass starts the host", f2.hostCrop, "wheat")
  T.eq("L4b and keeps the saved pressure", f2.diseasePressure ~= nil and f2.diseasePressure >= 30, true)
end)

group("L no read", function()
  HW.reset()                                            -- no engine field for farmland 1
  local f = HW.newField({ diseasePressure = 30 })
  local sys = HW.system({ [1] = f })
  HW.runDay(sys, 101)
  T.eq("L5 hostLive nil and no read: no host event", f._hostEvent and f._hostEvent.started, nil)
  T.eq("L5b hostLive stays nil", f.hostLive, nil)
end)

group("L older read", function()
  oneField()
  HW.paint(1, "WHEAT", 4, 1.0)
  local f = HW.newField()
  local sys = HW.system({ [1] = f })
  readNow(sys, 1, 101)
  sys._dailyBatchDay = 102
  HW.paint(1, nil, 0, 1.0)
  g_fieldManager.fields[1].getDensityMapPolygon = function() return nil end
  local r = sys:_livingHostAt(1)
  T.ok("L6 a read from an older day is never used (the grid reads today's bare ground)",
       r ~= nil and r.source == "grid" and r.living == 0)
end)

-- ══════════════════════════════════════════════════════════
-- G: GATES. The host step runs outside the setting gates, after the meadow return (A15, A18)
-- ══════════════════════════════════════════════════════════
group("G settings off", function()
  oneField()
  HW.paint(1, "WHEAT", 4, 1.0)
  local f = HW.newField()
  local sys = HW.system({ [1] = f }, { diseasePressure = false, pestPressure = false })
  HW.runDay(sys, 101)
  T.eq("G1 disease and pest off: the host step still runs", f.hostCrop, "wheat")
end)

group("G sentry", function()
  oneField()
  HW.paint(1, "WHEAT", 4, 1.0)
  local f = HW.newField({ carryDecayDay = 100 })
  local sys = HW.system({ [1] = f })
  local saved = FieldSentry_API.isFieldSimDisabled
  local mode = "disabled"
  FieldSentry_API.isFieldSimDisabled = function()
    if mode == "disabled" then return true, "test", false end
    if mode == "meadow" then return false, nil, true end
    return false, nil, false
  end
  HW.runDay(sys, 130)
  T.ok("G2 a FieldSentry-disabled field makes no host event", f.hostLive == nil and f._hostEvent == nil)
  T.eq("G2b and its clock does not move", f.carryDecayDay, 100)
  mode = "meadow"
  HW.runDay(sys, 160)
  T.ok("G3 a meadow field makes no host event (the step runs after the meadow return)", f.hostLive == nil)
  mode = "on"
  HW.runDay(sys, 172)
  T.near("G4 when the pass resumes, the clock catches up the whole gap (72 days, 72 months)", f._carryMonths, 72, 1e-9)
  T.eq("G4b and the host starts", f.hostCrop, "wheat")
  FieldSentry_API.isFieldSimDisabled = saved
end)

-- ══════════════════════════════════════════════════════════
-- C: THE MONTH CLOCK (A6, shared part)
-- ══════════════════════════════════════════════════════════
group("C clock", function()
  local sys = HW.system({})
  for _, dpp in ipairs({ 1, 12, 28 }) do
    g_currentMission.environment.daysPerPeriod = dpp
    g_currentMission.environment.currentMonotonicDay = 1000
    local f = { carryDecayDay = 1000 - 8 * dpp }
    T.near("C1 eight months at " .. dpp .. " days per month", sys:_carryElapsedMonths(f), 8, 1e-9)
    T.eq("C1b the clock moves to today", f.carryDecayDay, 1000)
    T.eq("C1c a second call the same day gives 0", sys:_carryElapsedMonths(f), 0)
  end
  g_currentMission.environment.daysPerPeriod = 1
  local f = {}
  T.eq("C2 no clock: 0 months and today", sys:_carryElapsedMonths(f) .. "/" .. f.carryDecayDay, "0/1000")
end)

group("C catch-up", function()
  oneField()
  HW.paint(1, "WHEAT", 4, 1.0)
  local f = HW.newField({ carryDecayDay = 100 })
  local sys = HW.system({ [1] = f })
  local calls = 0
  local orig = sys._carryElapsedMonths
  sys._carryElapsedMonths = function(self, field)
    local m = orig(self, field)
    if m > 0 then calls = calls + 1 end
    return m
  end
  HW.runDay(sys, 105, { elapsed = 5 })
  T.eq("C3 a catch-up of 5 repeats gets the 5 days once", calls, 1)
  T.near("C3b 5 days = 5 months at 1 day per month", f.carryDecayDay, 105, 0)
end)

-- ══════════════════════════════════════════════════════════
-- T: THE WORKED SHARE PER TOOL CLASS, THROUGH THE REAL HOOKS (A9, A16)
-- ══════════════════════════════════════════════════════════
Utils = Utils or {}
function Utils.appendedFunction(oldFunc, newFunc)
  return oldFunc ~= nil and function(...) oldFunc(...); return newFunc(...) end or newFunc
end
MathUtil = MathUtil or {}
MathUtil.areaToHa = MathUtil.areaToHa or function(pixels, sqm) return (pixels or 0) * (sqm or 1) / 10000 end
g_currentMission.getFruitPixelsToSqm = function() return 1 end

local function hookWorld(field)
  local sys = HW.system({ [1] = field }, { compactionEnabled = false, weedPressure = true })
  sys.recordTillageTrailPoint = function() end
  local hm = HookManager.new()
  hm.getFieldIdAtWorldPosition = function() return 1 end
  hm._recordTillagePoint = function() end
  g_SoilFertilityManager = { soilSystem = sys, settings = sys.settings }
  return sys, hm
end

local function tick(class, vehicle, m2)
  vehicle.isServer = true
  vehicle.rootNode = { x = 1, y = 0, z = 1 }
  local spec = vehicle.spec_cultivator or vehicle.spec_plow or vehicle.spec_weeder
  spec.workAreaParameters = { lastChangedArea = m2, lastTotalArea = m2 }
  class.onEndWorkAreaProcessing(vehicle, 16, true)
end

group("T classes", function()
  T.eq("T1 cultivator, useDeepMode true: chisel",
       HookManager.cultivatorToolClass({ spec_cultivator = { useDeepMode = true } }, false), "chisel")
  T.eq("T2 useDeepMode false: disc harrow or seedbed combination",
       HookManager.cultivatorToolClass({ spec_cultivator = { useDeepMode = false } }, false), "disc")
  T.eq("T3 isSubsoiler: subsoiler",
       HookManager.cultivatorToolClass({ spec_cultivator = { isSubsoiler = true } }, true), "subsoiler")
  T.eq("T4 a plough-action cultivator: plough",
       HookManager.cultivatorToolClass({ spec_cultivator = {}, spec_plow = {} }, true), "plough")
end)

group("T hooks", function()
  local f = HW.newField({ fieldArea = 1.0 })
  local sys, hm = hookWorld(f)
  Cultivator = { onEndWorkAreaProcessing = function() end }
  Plow = { onEndWorkAreaProcessing = function() end }
  Weeder = { onEndWorkAreaProcessing = function() end }
  T.ok("T5 [hooks installed]", hm:installPlowingHook() and hm:installDedicatedPlowHook() and hm:installWeederHook())

  tick(Cultivator, { spec_cultivator = { useDeepMode = false } }, 2500)   -- 0.25 ha
  T.near("T6 a disc harrow tick adds its area / field area to the disc share", f.tillDisc, 0.25, 1e-9)
  tick(Cultivator, { spec_cultivator = { useDeepMode = true } }, 5000)
  T.near("T7 a chisel tick to the chisel share", f.tillChisel, 0.5, 1e-9)
  tick(Cultivator, { spec_cultivator = { isSubsoiler = true } }, 1000)
  T.near("T8 a subsoiler tick to the subsoiler share", f.tillSubsoil, 0.1, 1e-9)
  tick(Plow, { spec_plow = {} }, 3000)
  T.near("T9 a dedicated plough tick to the plough share", f.tillPlough, 0.3, 1e-9)
  local shares = { f.tillPlough, f.tillChisel, f.tillDisc, f.tillSubsoil, f.tillStrip or 0 }
  for _ = 1, 50 do tick(Weeder, { spec_weeder = {} }, 10000) end
  T.ok("T10 50 full weeder passes change no share",
       f.tillPlough == shares[1] and f.tillChisel == shares[2] and f.tillDisc == shares[3]
       and f.tillSubsoil == shares[4] and (f.tillStrip or 0) == shares[5])
  for _ = 1, 3 do tick(Plow, { spec_plow = {} }, 10000) end
  T.eq("T11 the share caps at 1", f.tillPlough, 1)
  -- A second disc pass on the same day: the per-day area cap of onCultivation is spent,
  -- but the share is taken before it.
  tick(Cultivator, { spec_cultivator = { useDeepMode = false } }, 10000)
  T.near("T12 a second tool on the same day still counts (before the per-day cap)", f.tillDisc, 1, 1e-9)
  T.near("T13 disc then plough over the full field: surface 0.45 x 0.05 x chisel x subsoiler",
         sys:_tillSurface({ tillDisc = 1, tillPlough = 1 }), 0.0225, 1e-9)
  T.near("T14 a 10 % plough strip: surface 1 - 0.1 x 0.95", sys:_tillSurface({ tillPlough = 0.1 }), 0.905, 1e-9)
  T.eq("T15 an unknown class adds nothing", sys:_tillShare(f, "mower", 0.5), false)
  g_SoilFertilityManager = nil
end)

-- ══════════════════════════════════════════════════════════
-- S: SAVE AND LOAD OF THE SHARED FIELDS (A19, shared part)
-- ══════════════════════════════════════════════════════════
group("S save", function()
  local sys = HW.system({})
  local f = { hostLive = true, hostCrop = "canola", cutSincePass = true, sownAfterEnd = true,
              carryDecayDay = 777, tillPlough = 0.3, tillChisel = 0.2, tillDisc = 0.1,
              tillSubsoil = 0.05, tillStrip = 0.4, hostGrowthState = 5 }
  local xml = {}
  sys:_hostSaveXML(xml, "k", f)
  local g = {}
  sys:_hostLoadXML(xml, "k", g)
  local e = {}
  sys:_hostToTable(f, e)
  local h = {}
  sys:_hostFromTable(e, h)
  SoilFertilitySystem.TILL_CLASSES.testclass = { key = "tillTest", surface = 0.5 }
  f.tillTest, f.cutThisHost, f.sownAfterCut = 0.7, true, true
  sys:_hostSaveXML(xml, "k", f)
  sys:_hostLoadXML(xml, "k", g)
  sys:_hostToTable(f, e)
  sys:_hostFromTable(e, h)
  SoilFertilitySystem.TILL_CLASSES.testclass = nil
  for _, k in ipairs({ "hostLive", "hostCrop", "cutSincePass", "sownAfterEnd", "carryDecayDay",
                       "tillPlough", "tillChisel", "tillDisc", "tillSubsoil", "tillStrip", "tillTest",
                       "cutThisHost", "sownAfterCut" }) do
    T.eq("S1 XML round trip: " .. k, g[k], f[k])
    T.eq("S2 StateLedger round trip: " .. k, h[k], f[k])
  end
  T.eq("S3 hostGrowthState is not saved", g.hostGrowthState, nil)
  local off = {}
  sys:_hostSaveXML(xml, "k2", { hostLive = false })
  sys:_hostLoadXML(xml, "k2", off)
  T.eq("S4 hostLive false round-trips as false (not nil)", off.hostLive, false)
  local old = {}
  sys:_hostLoadXML({}, "old", old)
  T.eq("S5 an old save has no hostLive: nil", old.hostLive, nil)
  g_currentMission.environment.currentMonotonicDay = 4321
  sys:_hostFinalizeLoaded(old)
  T.eq("S6 an old save without carryDecayDay starts the clock on load", old.carryDecayDay, 4321)
  local oldT = {}
  sys:_hostFromTable({}, oldT)
  T.eq("S7 an old StateLedger entry has no hostLive: nil", oldT.hostLive, nil)
end)

group("S real save", function()
  -- Through the real saveToXMLFile and loadFromXMLFile.
  local sys = HW.system({ [7] = HW.newField({ hostLive = false, sownAfterEnd = true, tillChisel = 0.6,
                                               carryDecayDay = 50 }) })
  local xml = {}
  local okS, errS = pcall(sys.saveToXMLFile, sys, xml, "sf")
  local sys2 = HW.system({})
  local okL, errL = pcall(sys2.loadFromXMLFile, sys2, xml, "sf")
  T.ok("S8 the real save and load ran", okS and okL, tostring(errS) .. " / " .. tostring(errL))
  local g = sys2.fieldData[7] or {}
  T.ok("S9 hostLive false, sownAfterEnd, tillChisel and carryDecayDay survive",
       g.hostLive == false and g.sownAfterEnd == true and g.tillChisel == 0.6 and g.carryDecayDay == 50)
end)

HW.restore()
