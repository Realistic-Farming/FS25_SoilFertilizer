-- establishment_scs_scale_entry_test.lua - the waterlogging kill never trips at or below
-- SeasonalCropStress's field capacity.
--
--   THE DEFECT THIS PINS: EstablishmentFailure judged a seedbed waterlogged at
--   (0.85 - 0.20 x compaction/100) x seedbedWeight of SCS moisture, floor 0.5. Those numbers are
--   from SCS's old scale. SCS's water model part A publishes getMoisture as 0 = wilting point,
--   field capacity 0.8, 1 = saturation, and a field sits near 0.8 after rain. A direct-drilled
--   seedbed (stubble tillage, weight 0.85) tripped at 0.7225, a compacted one at 0.65 or lower:
--   at or below field capacity, so the daily check killed young crops on ground that only held
--   the water it keeps (decision 6 on SCS #273: the threshold must stay above field capacity).
--   THE FIX: with an SCS that publishes getFieldWater, the trip point is field capacity plus a
--   quarter of the way to saturation, shrunk by compaction and the seedbed weight in the old
--   proportions on that margin only. An SCS without getFieldWater (the released one) keeps
--   today's numbers.
--   Driven through the real daily entry, EstablishmentFailure:dailyKillCheck, on the field path
--   (no zone cells) and on the per-cell path.
--!load: src/utils/Logger.lua, src/utils/SoilL10n.lua, src/EstablishmentFailure.lua

local function newSystem()
  local soilSystem = { fieldData = {} }
  soilSystem.getOrCreateField = function(_self, fieldId, _create)
    if soilSystem.fieldData[fieldId] == nil then
      soilSystem.fieldData[fieldId] = { fieldId = fieldId, compaction = 0 }
    end
    return soilSystem.fieldData[fieldId]
  end
  soilSystem._currentMonotonicDay = function() return 40 end
  local est = EstablishmentFailure.new({ soilSystem = soilSystem })
  est.isInitialized = true
  est._fieldPolygonWorld = function() return {} end
  est.killRegion = function() end
  est._notify = function() end
  return est, soilSystem
end

-- scale: "mm" (getFieldWater with fieldCapacity), "old" (getMoisture only),
-- "raise" (getFieldWater raises), "nil" (getFieldWater answers nil), nil (no SCS).
local function scs(scale, moisture, fc)
  if scale == nil then g_currentMission.cropStressManager = nil; return end
  local cs = { getMoisture = function(_s, _f, _x, _z) return moisture end }
  if scale == "mm" then
    cs.getFieldWater = function(_s, _f) return { mm = 0, fieldCapacity = fc or 0.8, aboveFcMm = 213, tawMm = 155 } end
  elseif scale == "raise" then
    cs.getFieldWater = function() error("no water") end
  elseif scale == "nil" then
    cs.getFieldWater = function() return nil end
  end
  g_currentMission.cropStressManager = cs
end

-- One field, sown, one daily check. opts.cells: one zone cell (the per-cell path).
local function killed(scale, moisture, opts)
  opts = opts or {}
  local est, soil = newSystem()
  est:onSowing(1, opts.weight)
  local f = soil.fieldData[1]
  f.compaction = opts.compaction or 0
  if opts.cells then f.zoneData = { { gx = 0, gz = 0, compaction = opts.compaction or 0 } } end
  scs(scale, moisture, opts.fc)
  est:dailyKillCheck(1)
  return f.establishingKilled == true
end

local STUBBLE = EstablishmentFailure.SEEDBED_WEIGHT.STUBBLE_TILLAGE

-- A1: the trip points on the mm scale (fc 0.8): 0.8 + 0.05 x keep, keep = 1 plain,
-- 0.85 stubble, 0.7647 compaction 100, 0.65 both: 0.85, 0.8425, 0.8382, 0.8325.
T.eq("A1 mm plowed at field capacity 0.80: no kill", killed("mm", 0.80), false)
T.eq("A1 mm plowed at 0.84: no kill", killed("mm", 0.84), false)
T.eq("A1 mm plowed at 0.86 (>= 0.85): killed", killed("mm", 0.86), true)
T.eq("A1 mm stubble at 0.80: no kill (old trip 0.7225 killed it)", killed("mm", 0.80, { weight = STUBBLE }), false)
T.eq("A1 mm stubble at 0.84: no kill", killed("mm", 0.84, { weight = STUBBLE }), false)
T.eq("A1 mm stubble at 0.845 (>= 0.8425): killed", killed("mm", 0.845, { weight = STUBBLE }), true)
T.eq("A1 mm compaction 100 at 0.80: no kill (old trip 0.65)", killed("mm", 0.80, { compaction = 100 }), false)
T.eq("A1 mm compaction 100 at 0.835: no kill", killed("mm", 0.835, { compaction = 100 }), false)
T.eq("A1 mm compaction 100 at 0.84 (>= 0.8382): killed", killed("mm", 0.84, { compaction = 100 }), true)
T.eq("A1 mm compaction 100 stubble at 0.80: no kill (old trip 0.5525)", killed("mm", 0.80, { weight = STUBBLE, compaction = 100 }), false)
T.eq("A1 mm compaction 100 stubble at 0.83: no kill", killed("mm", 0.83, { weight = STUBBLE, compaction = 100 }), false)
T.eq("A1 mm compaction 100 stubble at 0.835 (>= 0.8325): killed", killed("mm", 0.835, { weight = STUBBLE, compaction = 100 }), true)
T.eq("A1 compaction above 100 is held at 100", killed("mm", 0.83, { weight = STUBBLE, compaction = 400 }), false)
T.eq("A1 negative compaction is held at 0: plain trip 0.85 still kills at 0.851", killed("mm", 0.851, { compaction = -50 }), true)
T.eq("A1 cell path: mm stubble at 0.80: no kill", killed("mm", 0.80, { weight = STUBBLE, cells = true }), false)
T.eq("A1 cell path: mm stubble at 0.845: killed", killed("mm", 0.845, { weight = STUBBLE, cells = true }), true)
T.eq("A1 cell path: mm compaction 100 stubble at 0.83: no kill", killed("mm", 0.83, { weight = STUBBLE, compaction = 100, cells = true }), false)
T.eq("A1 cell path: mm compaction 100 stubble at 0.835: killed", killed("mm", 0.835, { weight = STUBBLE, compaction = 100, cells = true }), true)

-- A2: the drainage tail and a field that sits at field capacity are never a kill, whatever
-- the seedbed (the whole point of decision 6).
for _, w in ipairs({ 1.0, STUBBLE, 0.5 }) do
  for _, c in ipairs({ 0, 25, 50, 100 }) do
    for _, m in ipairs({ 0.60, 0.7992, 0.80, 0.8002, 0.81 }) do
      T.eq(string.format("A2 mm weight %.2f compaction %d at %.4f: no kill", w, c, m),
        killed("mm", m, { weight = w, compaction = c }), false)
    end
  end
end

-- A3: the trip point itself, through effectiveThreshold: above field capacity for every
-- compaction, weight and published field capacity.
do
  local est = newSystem()
  for _, fc in ipairs({ 0.7, 0.8, 0.9 }) do
    local lowest = math.huge
    for _, w in ipairs({ 1.0, STUBBLE, 0.5, 0.1 }) do
      for c = -10, 120, 5 do
        local t = est:effectiveThreshold({ compaction = c, seedbedWeight = w }, nil, fc)
        if t < lowest then lowest = t end
        if not (t > fc and t < 1) then T.eq(string.format("A3 trip point in (fc, 1) at fc %.2f weight %.2f compaction %d", fc, w, c), t, "in range") end
      end
    end
    T.eq(string.format("A3 trip point above fc %.2f for every seedbed", fc), lowest > fc, true)
  end
  T.near("A3 plain seedbed at fc 0.8 is today's 0.85", est:effectiveThreshold({ compaction = 0 }, nil, 0.8), 0.85, 1e-9)
  T.near("A3 compaction 100 stubble at fc 0.8", est:effectiveThreshold({ compaction = 100, seedbedWeight = STUBBLE }, nil, 0.8), 0.8325, 1e-9)
  T.near("A3 the old floor ratio holds the margin: weight 0.1 at fc 0.8", est:effectiveThreshold({ compaction = 0, seedbedWeight = 0.1 }, nil, 0.8), 0.8 + 0.05 * (0.5 / 0.85), 1e-9)
  T.near("A3 fc 0.7 plain: 0.7 + 0.3 x 0.25", est:effectiveThreshold({ compaction = 0 }, nil, 0.7), 0.775, 1e-9)
end

-- A4: the published field capacity is read, not assumed: fc 0.70 plain trips at 0.775.
T.eq("A4 published field capacity 0.70: at 0.77, no kill", killed("mm", 0.77, { fc = 0.70 }), false)
T.eq("A4 published field capacity 0.70: at 0.78, killed", killed("mm", 0.78, { fc = 0.70 }), true)

-- A5: getFieldWater raises, answers nil, or answers a bad number: SCS's own 0.8, never the
-- old trip points.
do
  local ok = pcall(killed, "raise", 0.80, { weight = STUBBLE })
  T.eq("A5 a raising getFieldWater does not raise out of the daily check", ok, true)
  local est = newSystem()
  T.eq("A5 a moisture source that is not a table reads as no scale (number)", select(2, pcall(est._scsFieldCapacity, est, 5, 1)), nil)
  T.eq("A5 a moisture source that is not a table reads as no scale (nil)", est:_scsFieldCapacity(nil, 1), nil)
end
for _, scale in ipairs({ "raise", "nil" }) do
  T.eq("A5 " .. scale .. " getFieldWater, stubble at 0.80: no kill", killed(scale, 0.80, { weight = STUBBLE }), false)
  T.eq("A5 " .. scale .. " getFieldWater, compaction 100 stubble at 0.82: no kill", killed(scale, 0.82, { weight = STUBBLE, compaction = 100 }), false)
  T.eq("A5 " .. scale .. " getFieldWater, plowed at 0.86: killed", killed(scale, 0.86), true)
end
for _, bad in ipairs({ 0, 1, 1.5, -0.2, 0 / 0, "0.8" }) do
  T.eq("A5 published field capacity " .. tostring(bad) .. " reads as 0.8: stubble at 0.80 no kill", killed("mm", 0.80, { weight = STUBBLE, fc = bad }), false)
  T.eq("A5 published field capacity " .. tostring(bad) .. " reads as 0.8: plowed at 0.86 killed", killed("mm", 0.86, { fc = bad }), true)
end

-- A6: an SCS without getFieldWater (the released one, old scale) keeps today's numbers.
T.eq("A6 old SCS, stubble at 0.73 (>= 0.7225): killed as today", killed("old", 0.73, { weight = STUBBLE }), true)
T.eq("A6 old SCS, stubble at 0.72: no kill as today", killed("old", 0.72, { weight = STUBBLE }), false)
T.eq("A6 old SCS, compaction 100 at 0.65: killed as today", killed("old", 0.65, { compaction = 100 }), true)
T.eq("A6 old SCS, compaction 100 stubble at 0.553: killed as today (0.5525)", killed("old", 0.553, { weight = STUBBLE, compaction = 100 }), true)
T.eq("A6 old SCS at 0.84: no kill as today", killed("old", 0.84), false)
T.eq("A6 old SCS at 0.85: killed as today", killed("old", 0.85), true)
T.eq("A6 old SCS cell path at 0.85: killed as today", killed("old", 0.85, { cells = true }), true)
do
  local est0 = newSystem()
  T.near("A6 old threshold unchanged: compaction 100 stubble", est0:effectiveThreshold({ compaction = 100, seedbedWeight = STUBBLE }), 0.65 * 0.85, 1e-9)
  T.near("A6 old threshold unchanged: floor", est0:effectiveThreshold({ compaction = 100, seedbedWeight = 0.1 }), 0.5, 1e-9)
end

-- A7: the severity dial scales only the water above field capacity on the mm scale
-- (fc + (m - fc) x severity); on the old scale it scales the whole value as before.
do
  local saved = EstablishmentFailure.SEVERITY
  EstablishmentFailure.SEVERITY = 1.2
  T.eq("A7 severity 1.2, stubble at field capacity 0.80: no kill (0.96 on the whole value)", killed("mm", 0.80, { weight = STUBBLE }), false)
  T.eq("A7 severity 1.2, plowed at 0.84: no kill (0.848 < 0.85)", killed("mm", 0.84), false)
  T.eq("A7 severity 1.2, plowed at 0.845: killed (0.854 >= 0.85)", killed("mm", 0.845), true)
  T.eq("A7 severity 1.2, old SCS at 0.72: killed (0.864 >= 0.85), as the old rule", killed("old", 0.72), true)
  T.eq("A7 cell path, severity 1.2, stubble at field capacity 0.80: no kill", killed("mm", 0.80, { weight = STUBBLE, cells = true }), false)
  T.eq("A7 cell path, severity 1.2, plowed at 0.845: killed", killed("mm", 0.845, { cells = true }), true)
  EstablishmentFailure.SEVERITY = 0.5
  T.eq("A7 severity 0.5, plowed at 0.88: no kill (0.84 < 0.85); on the whole value 0.44", killed("mm", 0.88), false)
  T.eq("A7 severity 0.5, plowed at 0.92: killed (0.86 >= 0.85)", killed("mm", 0.92), true)
  T.eq("A7 severity 0.5, old SCS at 0.80: no kill (0.40 < 0.85)", killed("old", 0.80), false)
  EstablishmentFailure.SEVERITY = 0
  T.eq("A7 severity 0, mm at 0.99: no kill", killed("mm", 0.99), false)
  EstablishmentFailure.SEVERITY = 5
  T.eq("A7 severity 5, mm at field capacity: no kill", killed("mm", 0.80, { weight = STUBBLE, compaction = 100 }), false)
  EstablishmentFailure.SEVERITY = saved
end

-- A8: no SCS, no thinning.
T.eq("A8 no SCS at all: no kill", killed(nil, nil, { weight = STUBBLE, compaction = 100 }), false)
