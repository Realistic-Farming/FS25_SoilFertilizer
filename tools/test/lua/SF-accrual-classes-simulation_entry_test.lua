-- SF-accrual-classes-simulation_entry_test.lua
--
-- Soil's six non-money Time Guard accruals are declared `simulation`, so that a Time Guard that gives up
-- a period it was switched off for (Time Guard PR #15, proposal #14) cannot stop Soil's materials and
-- scouting data from ageing.
--
-- THE DEFECT THIS PINS (development c03fc5e): SoilMaterialDownBridge registers five day accruals (age,
-- maintenance, condition, hay member, yard ladder) and SoilScoutingBridge one (scouting age), all with
-- flowClass "calendar". They move no money (the only addMoney sites in src are the fertiliser purchase and
-- refund paths and the scout fee, none reachable from these six onSettle bodies). Under #15 a `calendar`
-- accrual gives up a period that was off for all of it, so a material or a walked cell would not age while
-- Time Guard is off.
--
-- THE ENTRY POINTS are the five public register functions the mod's main.lua calls (main.lua:486-517),
-- fed a real MaterialDown (its onAgeTick is the real one, over a value map double that counts the delta
-- it is asked to add) and a real SpatialScouting (its age() is the real one), plus recording doubles for
-- MaterialWetness, HayBet and YardLadder (their settle bodies are not what is under test: the class the
-- bridge files them under is).
--
-- THREE TIME GUARDS, each a model of the real scheduler:
--   dev   Time Guard development (1bd0cf8): TimeGuardScheduler.lua:30 accepts `simulation`; the class is
--         stored and never read. While the switch is off `_settleIfServer` returns before it settles
--         (TimeGuard.lua:229-237), and the first settle after it is on catches up every missed period in
--         one call with boundariesCrossed = the count (TimeGuardScheduler.lua:164-178).
--   pr15  Time Guard PR #15 (f360667): a period that was off for all of it is given up by an accrual
--         declared `calendar`, `usage` or `event` (advanceWithoutSettle); `simulation` settles each
--         boundary live while off.
--   old   Time Guard v1.0.0.0: no `simulation` class, an unknown class is coerced to `calendar`
--         (TimeGuardScheduler.lua:66-70 on development); the off rule of `dev`.
--
--   A  every accrual is filed under the class its kind of Time Guard has for it (reached: all six filed)
--   B  Time Guard on all the time: the six settle each day, on every kind of Time Guard
--   C  Time Guard off for 5 days: under #15 the six still settle those days; a money control (calendar)
--      is given up; under development the six pause and catch up (unchanged by the class)
--   D  scouting: a walked cell fades while off under #15 (real SpatialScouting:age)
--   E  edge cases: no Time Guard, a Time Guard with no registerAccrual, one that refuses, one that
--      ignores the class, a re-registration
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/MaterialDown.lua, src/SpatialScouting.lua, src/integrations/SoilMaterialDownBridge.lua, src/integrations/SoilScoutingBridge.lua
--!text: src/integrations/SoilMaterialDownBridge.lua, src/integrations/SoilScoutingBridge.lua

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group raised: " .. tostring(err) .. "]", false) end
end

local GIVE_UP = { calendar = true, usage = true, event = true }

--- A Time Guard of the given kind. `acceptsSimulation` is the class list; `ignoresClass` models a Time
--- Guard that never reads it.
local function newTG(kind)
  local classes = { calendar = true, usage = true, event = true, simulation = (kind ~= "old") }
  local tg = { kind = kind, accruals = {}, filed = {}, day = 100, pending = 0 }
  tg.scheduler = setmetatable({}, { __index = { FLOW_CLASSES = classes } })
  function tg:registerAccrual(id, spec)
    if type(spec) ~= "table" or type(spec.onSettle) ~= "function" then return false end
    local fc = spec.flowClass or "calendar"
    if not classes[fc] then fc = "calendar" end            -- TimeGuardScheduler.lua:66-70
    self.accruals[id] = { id = id, class = fc, prio = spec.priority or 100, fn = spec.onSettle,
                          boundaries = 0, calls = 0 }
    self.filed[id] = fc
    return true
  end
  function tg:unregisterAccrual(id) self.accruals[id] = nil; return true end
  local function ordered(self)
    local list = {}
    for _, a in pairs(self.accruals) do list[#list + 1] = a end
    table.sort(list, function(a, b) if a.prio ~= b.prio then return a.prio < b.prio end return a.id < b.id end)
    return list
  end
  local function settle(a, day, n)
    a.calls = a.calls + 1
    a.boundaries = a.boundaries + n
    a.fn({ cadence = "day", boundariesCrossed = n, monotonicDay = day, proration = 1 })
  end
  --- Advance `days` game days with the switch on or off.
  function tg:run(days, off)
    for _ = 1, days do
      self.day = self.day + 1
      if kind == "pr15" then
        for _, a in ipairs(ordered(self)) do
          if not (off and GIVE_UP[a.class]) then settle(a, self.day, 1) end
        end
      elseif off then
        self.pending = self.pending + 1                    -- development: _settleIfServer returns, cursors stay
      else
        local n = self.pending + 1
        self.pending = 0
        for _, a in ipairs(ordered(self)) do settle(a, self.day, n) end
      end
    end
  end
  return tg
end

local IDS = {
  age   = "SoilFertilizer_MaterialDown_age",
  maint = "SoilFertilizer_MaterialDown_maintenance",
  cond  = "SoilFertilizer_MaterialWetness_condition",
  hay   = "SoilFertilizer_HayBet_resolution",
  yard  = "SoilFertilizer_YardLadder_pass",
  scout = "SoilFertilizer_SpatialScouting_age",
}
local SIX = { "age", "maint", "cond", "hay", "yard", "scout" }

--- Production's registration, as main.lua:486-517 calls it, against `tg`.
local function world(kind, tgOverride)
  local tg = tgOverride or newTG(kind)
  g_server = {}
  g_currentMission = { timeGuard = tg }
  local w = { tg = tg, deltaTotal = 0, maintCalls = 0, condDays = 0, hayDays = 0, ladderDays = 0 }

  local md = MaterialDown.new()
  md.armed = true
  md.valueMaps = { applyRawDeltaToLayer = function(_, _, n) w.deltaTotal = w.deltaTotal + n; return 1 end }
  md.runValidationSweep = function() w.maintCalls = w.maintCalls + 1 end
  w.md = md
  local mw  = { onConditionAccrual = function(_, ctx) w.condDays = w.condDays + ctx.boundariesCrossed end }
  local hay = { isArmed = function() return true end,
                onSettle = function(_, ctx) w.hayDays = w.hayDays + ctx.boundariesCrossed end }
  local yl  = { isArmed = function() return true end,
                onLadderPass = function(_, ctx) w.ladderDays = w.ladderDays + ctx.boundariesCrossed end }
  local sc = SpatialScouting.new()
  sc:arm({ available = true, readValueAtWorld = function() return 40 end, writeValueAtWorld = function() end })
  w.sc = sc

  w.reg = {
    SoilMaterialDownBridge.registerAccruals(md),
    SoilMaterialDownBridge.registerConditionAccrual(mw),
    SoilMaterialDownBridge.registerHayMember(hay),
    SoilMaterialDownBridge.registerLadderPass(yl),
    SoilScoutingBridge.registerAccruals(sc),
  }
  -- A money accrual of calendar class, as ProStaffCoOp's monthly fee registers one: the control that shows
  -- the Time Guard model bites.
  tg:registerAccrual("Control_money", { cadence = "day", flowClass = "calendar", onSettle = function() end })
  return w
end

local function classes(w)
  local out = {}
  for _, k in ipairs(SIX) do out[#out + 1] = tostring(w.tg.filed[IDS[k]]) end
  return table.concat(out, ",")
end

local function bounds(w, k) return w.tg.accruals[IDS[k]].boundaries end

group("A", function()
  for _, kind in ipairs({ "dev", "pr15" }) do
    local w = world(kind)
    T.eq("A0 [reached] " .. kind .. ": all five register functions returned true", table.concat({
      tostring(w.reg[1]), tostring(w.reg[2]), tostring(w.reg[3]), tostring(w.reg[4]), tostring(w.reg[5]) }, ","),
      "true,true,true,true,true")
    T.eq("A1 " .. kind .. ": the six are filed under simulation", classes(w),
      "simulation,simulation,simulation,simulation,simulation,simulation")
    T.eq("A1 " .. kind .. ": the money control stays calendar", w.tg.filed["Control_money"], "calendar")
  end
  local w = world("old")
  T.eq("A2 old Time Guard (no simulation class): the six register and are coerced to calendar, as today",
    classes(w) .. "|" .. tostring(w.reg[1] and w.reg[2] and w.reg[3] and w.reg[4] and w.reg[5]),
    "calendar,calendar,calendar,calendar,calendar,calendar|true")
end)

group("B", function()
  for _, kind in ipairs({ "dev", "pr15", "old" }) do
    local w = world(kind)
    w.sc:noteWalk(1, 5, "1", 100, 40, 5, 5)
    w.tg:run(5, false)
    local all = {}
    for _, k in ipairs(SIX) do all[#all + 1] = bounds(w, k) end
    T.eq("B1 " .. kind .. ": on for 5 days, each of the six settled 5 days", table.concat(all, ","), "5,5,5,5,5,5")
    T.eq("B2 " .. kind .. ": the real MaterialDown age tick added 5 and the maintenance tick ran", w.deltaTotal .. "/" .. w.maintCalls, "5/5")
    T.eq("B3 " .. kind .. ": the condition, hay and ladder bodies saw 5 days", w.condDays .. "/" .. w.hayDays .. "/" .. w.ladderDays, "5/5/5")
  end
end)

group("C", function()
  -- 3 days on, 5 off, 2 on
  local function scenario(kind)
    local w = world(kind)
    w.tg:run(3, false)
    w.afterOnPhase = { delta = w.deltaTotal, cond = w.condDays }
    w.tg:run(5, true)
    w.afterOff = { delta = w.deltaTotal, cond = w.condDays, hay = w.hayDays, ladder = w.ladderDays,
                   maint = w.maintCalls, scout = bounds(w, "scout") }
    w.tg:run(2, false)
    return w
  end

  local w = scenario("pr15")
  T.eq("C1 [#15] off for 5 days: the real age tick still added 5 more (8 in all)", w.afterOff.delta, 8)
  T.eq("C2 [#15] off for 5 days: condition, hay, ladder, maintenance and scouting each settled 8 days",
    w.afterOff.cond .. "/" .. w.afterOff.hay .. "/" .. w.afterOff.ladder .. "/" .. w.afterOff.maint .. "/" .. w.afterOff.scout,
    "8/8/8/8/8")
  T.eq("C3 [#15] the money control was given up for the 5 off days (3 + 2 settled)", w.tg.accruals["Control_money"].boundaries, 5)
  T.eq("C4 [#15] after it is on again nothing is owed: the age total is 10 and no catch-up call was needed",
    w.deltaTotal .. "/" .. w.tg.accruals[IDS.age].calls, "10/10")

  for _, kind in ipairs({ "dev", "old" }) do
    w = scenario(kind)
    T.eq("C5 [" .. kind .. "] off for 5 days: the pause is unchanged (age total still 3)", w.afterOff.delta, 3)
    T.eq("C6 [" .. kind .. "] on again: one catch-up call settles the 5 days (age total 10 in 5 calls)",
      w.deltaTotal .. "/" .. w.tg.accruals[IDS.age].calls, "10/5")
    T.eq("C7 [" .. kind .. "] the money control back-bills exactly as before (10 days in 5 calls)",
      w.tg.accruals["Control_money"].boundaries .. "/" .. w.tg.accruals["Control_money"].calls, "10/5")
  end
end)

group("D", function()
  -- A walked cell is 7 days of age limit. Walk on day 100, off from day 101 to 109.
  local function walked(kind)
    local w = world(kind)
    w.sc:noteWalk(1, 5, "1", 100, 40, 5, 5)
    w.tg:run(9, true)
    return w
  end
  local w = walked("pr15")
  T.eq("D1 [#15] a cell walked on day 100 has faded by day 109 although Time Guard was off all that time",
    w.sc.masks[1] == nil, true)
  w = walked("dev")
  T.eq("D2 [dev] the cell is still there while it is off (pause), as today", w.sc.masks[1] ~= nil, true)
  w.tg:run(1, false)
  T.eq("D3 [dev] and fades at the first settle after it is on", w.sc.masks[1] == nil, true)
end)

group("E", function()
  -- no Time Guard at all
  g_server = {}
  g_currentMission = {}
  local sc = SpatialScouting.new()
  T.eq("E1 no Time Guard: the scouting registration is false and does not raise", SoilScoutingBridge.registerAccruals(sc), false)
  T.eq("E1 no Time Guard: the material registration is false and does not raise",
    SoilMaterialDownBridge.registerAccruals(MaterialDown.new()), false)

  -- a Time Guard without registerAccrual
  g_currentMission = { timeGuard = {} }
  T.eq("E2 a Time Guard with no registerAccrual: false", SoilScoutingBridge.registerAccruals(sc), false)

  -- a Time Guard that refuses (returns false)
  local refused = newTG("pr15")
  refused.registerAccrual = function() return false end
  g_currentMission = { timeGuard = refused }
  T.eq("E3 a Time Guard that refuses: scouting reports false", SoilScoutingBridge.registerAccruals(sc), false)

  -- a Time Guard that ignores the class (stores nothing about it)
  local blind = newTG("dev")
  local inner = blind.registerAccrual
  blind.registerAccrual = function(self, id, spec) spec.flowClass = nil; return inner(self, id, spec) end
  local w = world("dev", blind)
  T.eq("E4 a Time Guard that ignores the class: all five register and file as calendar (today's behaviour)",
    classes(w), "calendar,calendar,calendar,calendar,calendar,calendar")
  w.tg:run(3, false)
  T.eq("E4 and they still settle", w.deltaTotal .. "/" .. w.condDays, "3/3")

  -- registering twice (a reload) keeps one accrual per id under simulation
  w = world("pr15")
  SoilMaterialDownBridge.registerAccruals(w.md)
  SoilScoutingBridge.registerAccruals(w.sc)
  w.tg:run(2, true)
  T.eq("E5 a second registration of the same ids: still simulation and settling while off",
    w.tg.filed[IDS.age] .. "/" .. w.tg.filed[IDS.scout] .. "/" .. bounds(w, "age"), "simulation/simulation/2")
end)

-- Source witness: no calendar class is left in the two bridge files, and six are simulation.
group("F", function()
  local function count(text, needle)
    local n, i = 0, 1
    while true do
      local a, b = text:find(needle, i, true)
      if not a then return n end
      n = n + 1; i = b + 1
    end
  end
  local md = SOURCE_TEXT["src/integrations/SoilMaterialDownBridge.lua"]
  local sc = SOURCE_TEXT["src/integrations/SoilScoutingBridge.lua"]
  T.eq("F1 the material bridge declares flowClass calendar nowhere", count(md, 'flowClass         = "calendar"'), 0)
  T.eq("F2 the material bridge declares simulation five times", count(md, 'flowClass         = "simulation"'), 5)
  T.eq("F3 the scouting bridge declares calendar nowhere and simulation once",
    count(sc, 'flowClass         = "calendar"') .. "/" .. count(sc, 'flowClass         = "simulation"'), "0/1")
end)
