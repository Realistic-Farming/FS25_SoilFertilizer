-- SF-MAINT71-npk_dot_bank_test.lua: the narrow-tool N/P/K dot keeps the part of a dose below
-- one raw step, as the organic matter dot already does.
--
-- THE REPORT. applyFertilizer's narrow-tool dot (no boom line within 500 ms) wrote
-- addPaintStrip("nitrogen" / "phosphorus" / "potassium", dot). addPaintStrip quantises with
-- floor(delta / unitsPerRaw) toward zero and returns 0 when that is 0, with no log, so a dot
-- below one raw step (0.394 for N, P and K on a 0 to 100 layer) wrote nothing, call after
-- call. The field value rose by the dose; the map did not show it.
--
-- THE FIX. The dot goes through _addStripBanked, the helper _addOMStripBanked already was:
-- the remainder below a step stays on the field (field._nMapBank, _pMapBank, _kMapBank,
-- semantic units, never saved because it is below one step) and joins the next dot.
--
-- THE BAR. Every call runs the REAL onFertilizerApplied, which reaches the REAL dot in
-- applyFertilizer, with a boom-less spray position (_lastSprayX / _lastSprayZ) so the dot is
-- the writer, the way the OM bank bar (SF-OM-map_sub_step_pass_test.lua) drives it.
-- addPaintStrip is MODELLED on a raster with production's arithmetic (floor toward zero).
-- The raster and the system fixture are that bench's own, copied. The dose per call is
-- measured from the first call (the bank holds the whole of a sub-step dot), so the bar does
-- not assume the profile numbers or the tuning multipliers.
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

local PROFILE = SoilConstants.FERTILIZER_PROFILES.COMPOST
local SAVED = { N = PROFILE.N, P = PROFILE.P, K = PROFILE.K, OM = PROFILE.OM }
-- COMPOST holds P and K at the same value; give K its own so the three banks differ.
local KTEST = 0.30
local NPK = {
  { "nitrogen", "_nMapBank" }, { "phosphorus", "_pMapBank" }, { "potassium", "_kMapBank" },
}

local function dotCalls(s, litres, calls)
  s._lastSprayX, s._lastSprayZ = 301.0, 301.0
  local quiet = print
  print = function() end
  for k = 1, calls do
    g_currentMission.time = 500000 + k * 5000
    s:onFertilizerApplied(FID, FT.COMPOST.index, litres, nil)
  end
  print = quiet
end

local function layerGain(s, key)
  local n, gain = 0, nil
  for _, v in pairs(s.valueMaps.raw[key]) do
    n = n + 1
    gain = gain or (v - START_RAW[key])
  end
  return n, gain or 0
end

-- D: the dot of a pass of 1 litre is the dose per litre; the bank holds all of it.
local d1, LITRES = {}, nil
group("D1 one sub-step dot is banked, not dropped", function()
  PROFILE.N, PROFILE.P, PROFILE.K, PROFILE.OM = SAVED.N, SAVED.P, KTEST, 0
  local s = newSys()
  dotCalls(s, 1, 1)
  local f = s.fieldData[FID]
  -- The dose of the call is what applyFertilizer records for the dot (dN is entry.N * factor
  -- * tunFert, the same expression as dotN), so it is read the same way with or without the bank.
  local doseKey = { nitrogen = "dN", phosphorus = "dP", potassium = "dK" }
  for _, nk in ipairs(NPK) do
    local key, bank = nk[1], nk[2]
    local sd = f._sprayDose
    d1[key] = sd ~= nil and sd[doseKey[key]] or nil
    T.ok("D1 [reached] " .. key .. " dot dose of 1 litre is " .. tostring(d1[key]), d1[key] ~= nil and d1[key] > 0)
    T.ok("D1 " .. key .. " dose is below one raw step (the case this bar is about)", d1[key] ~= nil and d1[key] < UPR[key])
    local hit = layerGain(s, key)
    T.ok("D1 " .. key .. " wrote no pixel yet", hit == 0)
    T.ok("D1 " .. key .. ": the whole sub-step dose is banked on the field",
         d1[key] ~= nil and f[bank] ~= nil and math.abs(f[bank] - d1[key]) < 1e-12)
  end
  -- Litres per call so that the largest dose is 0.3 of a raw step.
  local worst = 0
  for _, nk in ipairs(NPK) do worst = math.max(worst, (d1[nk[1]] or 0) / UPR[nk[1]]) end
  LITRES = worst > 0 and (0.3 / worst) or nil
  T.ok("D1 [reached] a litre figure for 0.3 of a step was found", LITRES ~= nil)
end)

-- D2: 40 calls of 0.3 of a step reach every pixel under the square; the banks stay below one step.
group("D2 forty sub-step dots reach the map", function()
  if LITRES == nil then T.ok("D2 [reached] no litre figure", false); return end
  -- OM is set to 0.12 (the COMPOST value this bar was written against): the shipped OM is now
  -- per organic product on the real humus scale (SF-A6), about 60 times smaller, and 40 sub-step
  -- dots do not move it a whole step. This row proves that OM banks, not the size of the COMPOST OM.
  PROFILE.N, PROFILE.P, PROFILE.K, PROFILE.OM = SAVED.N, SAVED.P, KTEST, 0.12
  local s = newSys()
  dotCalls(s, LITRES, 40)
  local f = s.fieldData[FID]
  for _, nk in ipairs(NPK) do
    local key, bank = nk[1], nk[2]
    local dose = d1[key] * LITRES
    local exact = 40 * dose / UPR[key]
    local hit, gain = layerGain(s, key)
    T.ok(string.format("D2 %s: %d pixels hold a gain of %d steps (exact %.2f)", key, hit, gain, exact),
         hit > 0 and gain >= 1 and math.abs(gain - exact) < 1.01)
    T.ok(string.format("D2 %s: gain and bank add up to the dose (%.6f of %.6f)", key, gain * UPR[key] + (f[bank] or 0), 40 * dose),
         math.abs(gain * UPR[key] + (f[bank] or 0) - 40 * dose) < 1e-6 * math.max(1, 40 * dose))
    T.ok("D2 " .. key .. ": the bank stays below one step", math.abs(f[bank] or 0) < UPR[key])
  end
  T.ok("D2 the three banks are separate", f._nMapBank ~= f._pMapBank and f._pMapBank ~= f._kMapBank)
  local omHit = layerGain(s, "organicMatter")
  T.ok("D2 organic matter still banks and reaches the map", omHit > 0 and f._omMapBank ~= nil)
end)

-- D3: a dot of more than a step writes its whole steps at once and banks the rest.
group("D3 a dot over a step writes at once", function()
  if LITRES == nil then T.ok("D3 [reached] no litre figure", false); return end
  PROFILE.N, PROFILE.P, PROFILE.K, PROFILE.OM = SAVED.N, SAVED.P, KTEST, 0
  local s = newSys()
  local litres = LITRES * (2.5 / 0.3)
  dotCalls(s, litres, 1)
  local f = s.fieldData[FID]
  local key = "nitrogen"
  local exact = d1[key] * litres / UPR[key]
  local _, gain = layerGain(s, key)
  T.ok(string.format("D3 nitrogen: %d steps written at once (exact %.2f)", gain, exact), gain == math.floor(exact + 1e-9))
  T.ok(string.format("D3 nitrogen: the rest (%.3f step) is banked", (f._nMapBank or 0) / UPR[key]),
       math.abs((f._nMapBank or 0) / UPR[key] - (exact - math.floor(exact + 1e-9))) < 1e-6)
end)

-- B: the helper itself: a negative dose, no field, and an unknown layer.
group("B helper", function()
  local s = newSys()
  local f = {}
  local upr = UPR.nitrogen
  local total = 0
  for _ = 1, 40 do total = total + (s:_addStripBanked(f, "nitrogen", "_nMapBank", 0, 0, 1, 0, 0, 1, 0.3 * upr) or 0) end
  T.ok(string.format("B1 40 doses of 0.3 steps hand over 12 steps (%.2f)", total / upr), math.abs(total / upr - 12) < 0.01)
  T.ok("B2 the bank stays below one step", math.abs(f._nMapBank) < upr)
  local g = {}
  local out = s:_addStripBanked(g, "nitrogen", "_nMapBank", 0, 0, 1, 0, 0, 1, -2.5 * upr)
  T.ok(string.format("B3 a negative dose gives whole steps toward zero (%.2f), the rest banked", out / upr),
       math.abs(out / upr + 2) < 0.01 and math.abs(g._nMapBank + 0.5 * upr) < 1e-9)
  local out2 = s:_addStripBanked(nil, "nitrogen", "_nMapBank", 0, 0, 1, 0, 0, 1, 1.5 * upr)
  T.ok("B4 no field: the plain write, floored as before", math.abs(out2 / upr - 1) < 1e-9)
  local h = {}
  s:_addStripBanked(h, "nitrogen", "_nMapBank", 0, 0, 1, 0, 0, 1, 0.4 * upr)
  s:_addStripBanked(h, "phosphorus", "_pMapBank", 0, 0, 1, 0, 0, 1, 0.3 * upr)
  -- n * upr / upr floors one short for some n (127, 171, 181, 191 on a 0 to 100 layer), so the
  -- helper hands n + 0.5 steps to the floor; a plain n steps would lose one raw step there.
  local shortOk = true
  for _, n in ipairs({ 127, 171, 181, 191 }) do
    local fresh = {}
    local handed = s:_addStripBanked(fresh, "nitrogen", "_nMapBank", 0, 0, 1, 0, 0, 1, (n + 0.3) * upr)
    if math.abs(handed / upr - n) > 1e-6 or math.abs(fresh._nMapBank - 0.3 * upr) > 1e-9 then shortOk = false end
  end
  T.ok("B6 a whole-step count that floors one short still hands over every step", shortOk)
  T.ok("B5 each bank key holds its own remainder",math.abs(h._nMapBank - 0.4 * upr) < 1e-9 and math.abs(h._pMapBank - 0.3 * upr) < 1e-9)
end)

PROFILE.N, PROFILE.P, PROFILE.K, PROFILE.OM = SAVED.N, SAVED.P, SAVED.K, SAVED.OM
g_server, g_fillTypeManager, g_sprayTypeManager = saved.g_server, saved.g_fillTypeManager, saved.g_sprayTypeManager
g_farmlandManager, g_currentMission.time, print = saved.g_farmlandManager, saved.time, saved.print
