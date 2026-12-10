-- SF-OM-map_sub_step_pass_test.lua: a sprayer pass of an organic product shows in the
-- organic matter map.
--
-- THE REPORT (#1219, order of work step 2). The organic matter value map has 8 bits over
-- 0 to 10: one raw step is 10 / 254 = 0.0394 OM. Draft PR #1220 gives organic products
-- the value of the carbon that stays in the soil: one pass at 1.0x adds 0.001 to 0.011 OM
-- to the field, 0.03 to 0.28 of one raw step. _nutrientPassStrip rounded each pixel's dose
-- to the nearest step, so every pixel got 0 and the map did not show the pass (in game:
-- manure +0.48 on the map today, 0.000 with #1220). The field value rose, the map did not.
--
-- THE FIX. Organic matter goes through error diffusion in _nutrientPassStrip: the
-- remainder below a raw step moves from pixel to pixel and from tick to tick of the pass,
-- so the sum over the pixels is the dose. The two OM strip writes with no pixel loop (the
-- narrow-tool dot, the PositionalPH-absent strip) keep the sub-step part on the field.
-- Storage, units and range stay (0 to 10, 254 steps), so saves, the network sync and
-- every reader are unchanged.
--
-- THE BAR. Every tick runs the REAL onFertilizerApplied and the REAL paintBoomStrip, the
-- order the sprayer hook uses, through the REAL _nutrientPassStrip. addPaintStrip is
-- MODELLED on a raster with production's arithmetic (SoilValueMaps.lua addPaintStrip: the
-- raw delta is floor(delta / unitsPerRaw) toward zero). The raster, its hull and its
-- centre/touch fill readings are the SF-2m bench's own, copied. The OM value of the
-- product is set in the fixture to the values #1220 proposes (the table in #1219), so this
-- bar does not depend on #1220 being merged.
--
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/utils/SoilUtils.lua, src/maps/SoilValueMaps.lua, src/SoilFertilitySystem.lua, src/PositionalPH.lua, src/hooks/HookManager.lua

local function group(name, fn)
  local ok, err = pcall(fn)
  if not ok then T.ok(name .. " [group crashed]", false, tostring(err)) end
end

local saved = { g_server = g_server, g_fillTypeManager = g_fillTypeManager,
  g_sprayTypeManager = g_sprayTypeManager, g_farmlandManager = g_farmlandManager,
  time = g_currentMission.time, print = print }
g_server = true
g_farmlandManager = nil
FillType = FillType or { UNKNOWN = 0 }

local FT = { COMPOST = { name = "COMPOST", index = 5, massPerLiter = 0.001 } }
local BY_INDEX = { [5] = FT.COMPOST }
g_fillTypeManager = {
  getFillTypeByName      = function(_s, n) return FT[n] end,
  getFillTypeByIndex     = function(_s, i) return BY_INDEX[i] end,
  getFillTypeIndexByName = function(_s, n) return FT[n] and FT[n].index end,
}
g_sprayTypeManager = {
  getSprayTypeByName = function() return nil end, getSprayTypeByIndex = function() return nil end,
  getSprayTypeByFillTypeIndex = function() return nil end,
}

local TERRAIN, GRAIN = 2048, 2
local HALF, N = TERRAIN / 2, TERRAIN / GRAIN
local RAW_MIN, RAW_MAX = SoilValueMaps.RAW_MIN, SoilValueMaps.RAW_MAX
local KEYS = { "nitrogen", "phosphorus", "potassium", "organicMatter" }
local DEF  = {
  nitrogen = { minVal = 0, maxVal = 100 }, phosphorus = { minVal = 0, maxVal = 100 },
  potassium = { minVal = 0, maxVal = 100 }, organicMatter = { minVal = 0, maxVal = 10 },
}
local UPR = {}
for _, k in ipairs(KEYS) do UPR[k] = (DEF[k].maxVal - DEF[k].minVal) / 254 end
local START = { nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3.0 }
local START_RAW = {}
for _, k in ipairs(KEYS) do
  START_RAW[k] = RAW_MIN + math.floor((START[k] - DEF[k].minVal) / (DEF[k].maxVal - DEF[k].minVal) * 254 + 0.5)
end
local function rawDeltaFor(delta, upr)
  if delta == 0 then return 0 end
  if delta >= 0 then return math.floor(delta / upr) end
  return -math.floor(-delta / upr)
end

local function cross(o, a, b) return (a.x - o.x) * (b.z - o.z) - (a.z - o.z) * (b.x - o.x) end
local function hull(pts)
  local p = {}
  for _, v in ipairs(pts) do p[#p + 1] = { x = v.x, z = v.z } end
  table.sort(p, function(a, b) if a.x ~= b.x then return a.x < b.x end return a.z < b.z end)
  if #p < 3 then return p end
  local lower, upper = {}, {}
  for _, v in ipairs(p) do
    while #lower >= 2 and cross(lower[#lower - 1], lower[#lower], v) <= 0 do table.remove(lower) end
    lower[#lower + 1] = v
  end
  for i = #p, 1, -1 do
    local v = p[i]
    while #upper >= 2 and cross(upper[#upper - 1], upper[#upper], v) <= 0 do table.remove(upper) end
    upper[#upper + 1] = v
  end
  table.remove(lower); table.remove(upper)
  for _, v in ipairs(upper) do lower[#lower + 1] = v end
  return lower
end
local function strictlyInside(h, x, z)
  local pt = { x = x, z = z }
  for i = 1, #h do if cross(h[i], h[i % #h + 1], pt) <= 1e-12 then return false end end
  return true
end

local function newRaster()
  local vm = { available = true, terrainSize = TERRAIN, calls = {}, raw = {} }
  for _, k in ipairs(KEYS) do vm.raw[k] = {} end
  function vm:getLayerEntry(layer) local d = DEF[layer]; return d ~= nil and { def = d } or nil end
  function vm:getGrainMetres() return GRAIN end
  function vm:cells(verts)
    local h = hull(verts)
    local out = {}
    if #h < 3 then return out end
    local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
    for _, v in ipairs(h) do
      minX = math.min(minX, v.x); maxX = math.max(maxX, v.x); minZ = math.min(minZ, v.z); maxZ = math.max(maxZ, v.z)
    end
    for j = math.floor((minZ + HALF) / GRAIN), math.floor((maxZ + HALF) / GRAIN) do
      for i = math.floor((minX + HALF) / GRAIN), math.floor((maxX + HALF) / GRAIN) do
        local x0, z0 = -HALF + i * GRAIN, -HALF + j * GRAIN
        if strictlyInside(h, x0 + GRAIN / 2, z0 + GRAIN / 2) then out[#out + 1] = { i, j } end
      end
    end
    return out
  end
  -- Production arithmetic (SoilValueMaps.lua addPaintStrip): floor toward zero, then add.
  function vm:addPaintStrip(key, sx, sz, wx, wz, hx, hz, delta)
    self.calls[#self.calls + 1] = { key = key, delta = delta }
    local def = DEF[key]
    if def == nil then return 0 end
    local rawDelta = rawDeltaFor(delta, UPR[key])
    if rawDelta == 0 then return 0 end
    local verts = { { x = sx, z = sz }, { x = wx, z = wz }, { x = hx, z = hz }, { x = wx + hx - sx, z = wz + hz - sz } }
    local layer = self.raw[key]
    for _, c in ipairs(self:cells(verts)) do
      local idx = c[2] * N + c[1]
      local cur = layer[idx] or START_RAW[key]
      layer[idx] = math.max(RAW_MIN, math.min(RAW_MAX, cur + rawDelta))
    end
    return rawDelta * UPR[key]
  end
  return vm
end

local FID = 7
local function newSys()
  local s = setmetatable({}, { __index = SoilFertilitySystem })
  s.settings  = { enabled = true, replenishmentRate = 3 }
  s.fieldData = { [FID] = { fieldArea = 20.0, _farmlandAreaConfirmed = true, sessionCoverageCells = { seeded = true },
                            nitrogen = 50, phosphorus = 50, potassium = 50, organicMatter = 3.0, pH = 6.0 } }
  s.valueMaps   = newRaster()
  s.hookManager = HookManager.new()
  s._lastSprayX, s._lastSprayZ = 0, 0
  s.showNotification = function() end
  return s
end

local BOOM_W = 12
local function runPass(s, o)
  local hx, hz = math.sin(o.heading or 0), math.cos(o.heading or 0)
  local px, pz = hz, -hx
  local density, prevD
  local perM = o.litres / o.step
  local quiet = print
  print = function() end
  for k = 0, o.ticks do
    g_currentMission.time = (o.t0 or 100000) + k * 16
    local d = k * o.step
    local moved = prevD == nil and o.step or math.abs(d - prevD)
    prevD = d
    local cx, cz = o.x0 + hx * d, o.z0 + hz * d
    local ax, az = cx - px * BOOM_W / 2, cz - pz * BOOM_W / 2
    local bx, bz = cx + px * BOOM_W / 2, cz + pz * BOOM_W / 2
    s:onFertilizerApplied(FID, FT.COMPOST.index, perM * math.min(moved, 3 * o.step), nil)
    local sd = s.fieldData[FID]._sprayDose
    if density == nil and sd and sd.dOM then
      density = sd.dOM * sd.area / ((BOOM_W * o.step) / 10000)
    end
    s:paintBoomStrip(FID, { { x = ax, z = az }, { x = bx, z = bz } }, "FERT", { ax = ax, az = az, bx = bx, bz = bz })
  end
  print = quiet
  return density
end

-- The pixels the pass crossed: centres inside the swept area, away from the first and
-- last 3 m (the first tick only seeds the anchor, the last quad is still held).
local function crossed(o, d0, d1)
  local hx, hz = math.sin(o.heading or 0), math.cos(o.heading or 0)
  local px, pz = hz, -hx
  local set, n = {}, 0
  local margin = BOOM_W + (d1 - d0) + 4
  for j = math.floor((o.z0 - margin + HALF) / GRAIN), math.floor((o.z0 + margin + HALF) / GRAIN) do
    for i = math.floor((o.x0 - margin + HALF) / GRAIN), math.floor((o.x0 + margin + HALF) / GRAIN) do
      local cx, cz = -HALF + (i + 0.5) * GRAIN, -HALF + (j + 0.5) * GRAIN
      local along = (cx - o.x0) * hx + (cz - o.z0) * hz
      local across = (cx - o.x0) * px + (cz - o.z0) * pz
      if along > d0 and along < d1 and math.abs(across) < BOOM_W / 2 - 1e-9 then set[j * N + i] = true; n = n + 1 end
    end
  end
  return set, n
end

-- Distance along the heading to the pass's last written line (the held anchor).
local function endOf(s, o)
  local p = s.fieldData[FID]._nutrientPass
  local hx, hz = math.sin(o.heading or 0), math.cos(o.heading or 0)
  if p == nil or p.anchor == nil then return o.step * o.ticks end
  local a = p.anchor
  return ((a.ax + a.bx) / 2 - o.x0) * hx + ((a.az + a.bz) / 2 - o.z0) * hz
end

-- The OM raw gain over every pixel the pass wrote, against the exact dose in steps. The
-- total over the pixels is the dose to within one step (the remainder still carried), so
-- the mean is the dose to within one step over the pixel count.
local function omStats(s, o, density)
  local inside, n = crossed(o, 0, endOf(s, o))
  local layer = s.valueMaps.raw.organicMatter
  local sum, lo, hi, outside = 0, math.huge, -math.huge, 0
  for idx in pairs(inside) do
    local g = (layer[idx] or START_RAW.organicMatter) - START_RAW.organicMatter
    sum = sum + g; lo = math.min(lo, g); hi = math.max(hi, g)
  end
  for idx, v in pairs(layer) do if not inside[idx] and v ~= START_RAW.organicMatter then outside = outside + 1 end end
  local exact = density / UPR.organicMatter
  return { mean = sum / n, sum = sum, lo = lo, hi = hi, n = n, exact = exact, short = exact * n - sum, outside = outside }
end

local PROFILE = SoilConstants.FERTILIZER_PROFILES.COMPOST
local OM_SAVED = PROFILE.OM
local O = { x0 = 107.3, z0 = 100.4, step = 0.046, ticks = 870, litres = 0.276 }   -- 5,000 kg/ha

-- OM values per 1,000 kg (the #1219 table): slurry, chicken manure, compost, pellets, and
-- compost at the 4.0x rate step.
local CASES = {
  { "slurry-size 0.000280",  0.000280 }, { "chicken 0.00145", 0.00145 },
  { "compost 0.00208",       0.00208  }, { "pellets 0.00242", 0.00242 },
  { "compost at 4.0x 0.00832", 0.00832 }, { "old compost 0.12", 0.12 },
}
for _, c in ipairs(CASES) do
  group("M " .. c[1], function()
    PROFILE.OM = c[2]
    local s = newSys()
    local density = runPass(s, O)
    local st = omStats(s, O, density)
    T.ok("M0 " .. c[1] .. " [reached: dose " .. string.format("%.3f", st.exact) .. " raw steps a pixel, "
         .. st.n .. " pixels]", density ~= nil and st.exact > 0 and st.n > 100)
    T.ok(string.format("M1 NAMED %s: the OM map gain summed over the %d pixels is the dose to within one step (%.2f of %.2f steps)",
         c[1], st.n, st.sum, st.exact * st.n), math.abs(st.short) <= 1.0001)
    T.eq("M1b " .. c[1] .. ": no pixel outside the pass changed", st.outside, 0)
    T.ok(string.format("M2 %s: a pixel holds the floor or the ceiling of the dose (%d to %d)", c[1], st.lo, st.hi),
         st.lo >= math.floor(st.exact) and st.hi <= math.ceil(st.exact))
    local rem = s.fieldData[FID]._nutrientPass and s.fieldData[FID]._nutrientPass.omRemainder
    T.ok("M3 " .. c[1] .. ": the carried remainder stays below one step", rem == nil or math.abs(rem) < 1)
  end)
end
PROFILE.OM = 0.00208

-- S: the same dose at 2 cm a tick (several held ticks a write) and 30 cm a tick.
for _, v in ipairs({ { "slow 2 cm", 0.02, 1000 }, { "fast 30 cm", 0.3, 140 } }) do
  group("S " .. v[1], function()
    local o = { x0 = 107.3, z0 = 100.4, step = v[2], ticks = v[3], litres = 0.276 * v[2] / 0.046 }
    local s = newSys()
    local density = runPass(s, o)
    local st = omStats(s, o, density)
    T.ok(string.format("S1 NAMED %s: the OM map gain summed over the %d pixels is the dose to within one step (%.2f of %.2f steps)",
         v[1], st.n, st.sum, st.exact * st.n), math.abs(st.short) <= 1.0001)
  end)
end

-- N: N, P and K keep the nearest-step rounding (the dose is tens of steps; unchanged).
group("N N P K unchanged", function()
  local s = newSys()
  runPass(s, O)
  local want = {}
  for _, k in ipairs({ "nitrogen", "phosphorus", "potassium" }) do
    local seen = {}
    for _, v in pairs(s.valueMaps.raw[k]) do seen[v - START_RAW[k]] = true end
    local n = 0 for _ in pairs(seen) do n = n + 1 end
    T.ok("N1 " .. k .. ": every pixel of the pass holds one gain (" .. n .. " values)", n == 1)
  end
end)

-- E: a second pass, a dose of 0, and the pass state.
group("E two passes", function()
  local s = newSys()
  local d1 = runPass(s, O)
  runPass(s, { x0 = 107.3, z0 = 100.4, step = 0.046, ticks = 870, litres = 0.276, t0 = 900000 })
  local inside, n = crossed(O, 0, O.step * O.ticks - 1)
  local layer, sum = s.valueMaps.raw.organicMatter, 0
  for idx in pairs(inside) do sum = sum + ((layer[idx] or START_RAW.organicMatter) - START_RAW.organicMatter) end
  T.ok(string.format("E1 two passes: summed gain %.2f of %.2f steps (within 2 steps)", sum, 2 * d1 / UPR.organicMatter * n),
       math.abs(sum - 2 * d1 / UPR.organicMatter * n) <= 2.5 + 0.02 * sum)
  local s0 = newSys()
  PROFILE.OM = 0
  runPass(s0, O)
  PROFILE.OM = 0.00208
  local any = 0 for _ in pairs(s0.valueMaps.raw.organicMatter) do any = any + 1 end
  T.eq("E2 a product with no OM writes no OM pixel", any, 0)
end)


-- D: the narrow-tool dot (no boom line): ticks of 0.3 of a raw step each. Without the bank
-- every call floors to 0; with it, 40 calls give 12 steps to every pixel under the square.
group("D dot bank", function()
  PROFILE.OM = 0.00208
  local s = newSys()
  s._lastSprayX, s._lastSprayZ = 301.0, 301.0
  local quiet = print
  print = function() end
  -- Find the litres whose dot dose is 0.3 steps (the dose is linear in litres).
  s:onFertilizerApplied(FID, FT.COMPOST.index, 100, nil)
  print = quiet
  local first = s.fieldData[FID]._sprayDose
  local perLitre = first and first.dOM and (first.dOM / 100) or 0
  T.ok("D0 [reached: the dot dose is " .. tostring(perLitre) .. " OM a litre]", perLitre > 0)
  local s2 = newSys()
  s2._lastSprayX, s2._lastSprayZ = 301.0, 301.0
  local litres = 0.3 * UPR.organicMatter / perLitre
  print = function() end
  for k = 1, 40 do
    g_currentMission.time = 500000 + k * 5000
    s2:onFertilizerApplied(FID, FT.COMPOST.index, litres, nil)
  end
  print = quiet
  local layer, hit, total = s2.valueMaps.raw.organicMatter, 0, 0
  for _, v in pairs(layer) do total = total + (v - START_RAW.organicMatter); hit = hit + 1 end
  T.ok(string.format("D1 NAMED: 40 dot doses of 0.3 steps reach the map (%d pixels, %d steps)", hit, total),
       hit > 0 and total > 0)
end)

-- G: a negative OM dose (a product that removes OM) is diffused toward zero as well.
group("G negative dose", function()
  PROFILE.OM = -0.00208
  local s = newSys()
  local density = runPass(s, O)
  PROFILE.OM = 0.00208
  local st = omStats(s, O, density)
  T.ok(string.format("G1 a negative dose: summed gain %.2f of %.2f steps", st.sum, st.exact * st.n),
       density < 0 and math.abs(st.short) <= 1.0001 and st.hi <= 0)
end)

-- T: the TOTAL written by a whole pass, no sampling. The raster's summed raw steps against the
-- exact dose, Sum(sd.dOM * sd.area) over the ticks, in raw steps of a pixel. A pass of 937 ticks
-- (45 m at 3 m/s, 16 ms a tick) of compost, a boom 18 and 40 m wide, at the #1220 value and at the
-- old one. The total must be the dose within 4 percent: the 2 percent over is the pixel count of
-- the swept quad (pixel centres against the exact area), the same on development at 0.12.
local function passTotal(s, w)
  local o = { x0 = 107.3, z0 = 100.4, step = 0.048, ticks = 937, litres = 1.67 }
  local hx, hz = 0, 1
  local px, pz = hz, -hx
  local exactOMha, prevD = 0, nil
  local perM = o.litres / o.step
  local quiet = print
  print = function() end
  for k = 0, o.ticks do
    g_currentMission.time = 100000 + k * 16
    local d = k * o.step
    local moved = prevD == nil and o.step or math.abs(d - prevD)
    prevD = d
    local cx, cz = o.x0, o.z0 + d
    s._lastSprayX, s._lastSprayZ = cx, cz
    s:onFertilizerApplied(FID, FT.COMPOST.index, perM * math.min(moved, 3 * o.step), nil)
    local sd = s.fieldData[FID]._sprayDose
    if sd and sd.dOM then exactOMha = exactOMha + sd.dOM * sd.area end
    local ax, az = cx - px * w / 2, cz - pz * w / 2
    local bx, bz = cx + px * w / 2, cz + pz * w / 2
    s:paintBoomStrip(FID, { { x = ax, z = az }, { x = bx, z = bz } }, "FERT", { ax = ax, az = az, bx = bx, bz = bz })
  end
  print = quiet
  local sum = 0
  for _, v in pairs(s.valueMaps.raw.organicMatter) do sum = sum + (v - START_RAW.organicMatter) end
  return sum, exactOMha / ((GRAIN * GRAIN) / 10000) / UPR.organicMatter
end
for _, om in ipairs({ 0.00208, 0.12 }) do
  for _, w in ipairs({ 18, 40 }) do
    group(string.format("T total OM %g, boom %d m", om, w), function()
      PROFILE.OM = om
      local sum, exact = passTotal(newSys(), w)
      PROFILE.OM = 0.00208
      T.ok(string.format("T1 NAMED OM %g, boom %d m: the pass writes %.1f of %.1f raw steps (%.1f percent), within 4 percent",
           om, w, sum, exact, exact > 0 and 100 * sum / exact or 0), exact > 100 and math.abs(sum - exact) <= 0.04 * exact)
    end)
  end
end

-- B: the two writes without a pixel loop keep the sub-step part on the field.
group("B bank", function()
  local s = newSys()
  local f = s.fieldData[FID]
  local upr = UPR.organicMatter
  local total = 0
  for _ = 1, 40 do total = total + (s:_addOMStripBanked(f, 0, 0, 1, 0, 0, 1, 0.3 * upr) or 0) end
  T.ok(string.format("B1 40 doses of 0.3 steps hand over 12 steps (%.2f)", total / upr), math.abs(total / upr - 12) < 0.01)
  T.ok("B2 the bank stays below one step", math.abs(f._omMapBank) < upr)
  local g = { }
  local out = s:_addOMStripBanked(g, 0, 0, 1, 0, 0, 1, -2.5 * upr)
  T.ok(string.format("B3 a negative dose gives whole steps toward zero (%.2f), the rest banked", out / upr),
       math.abs(out / upr + 2) < 0.01 and math.abs(g._omMapBank + 0.5 * upr) < 1e-9)
end)

PROFILE.OM = OM_SAVED
g_server, g_fillTypeManager, g_sprayTypeManager = saved.g_server, saved.g_fillTypeManager, saved.g_sprayTypeManager
g_farmlandManager, g_currentMission.time, print = saved.g_farmlandManager, saved.time, saved.print
