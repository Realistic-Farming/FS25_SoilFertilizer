-- rotation_foresight_test.lua - the pre-plant rotation projection that the field-detail
-- dialog's Rotation Foresight section reads. Guards _rotationStatusFor (the shared pure
-- status helper) and projectRotation (the read-only "what happens if I plant X next"),
-- so the preview can never disagree with the status the player actually gets on harvest.
--!load: src/utils/Logger.lua, src/config/Constants.lua, src/config/SoilBlends.lua, src/ResistanceBands.lua, src/HybridStrains.lua, src/SoilFertilitySystem.lua, src/carry/HostStep.lua, src/carry/DiseaseCarry.lua, src/carry/PestCarry.lua

local cr = SoilConstants.CROP_ROTATION

local function newSys()
  return setmetatable({}, { __index = SoilFertilitySystem })
end

-- A system whose getFieldInfo is stubbed to a fixed crop history, so projectRotation
-- can be exercised without the live-field / FieldState machinery.
local function sysWithHistory(lastCrop, lastCrop2)
  local sys = newSys()
  sys.getFieldInfo = function(_self, _fieldId)
    return { lastCrop = lastCrop, lastCrop2 = lastCrop2 }
  end
  return sys
end

-- ── _rotationStatusFor: the pure status rule ───────────────
do
  local sys = newSys()
  T.eq("rf: same crop repeated → Fatigue",            sys:_rotationStatusFor("wheat", "wheat"),   "Fatigue")
  T.eq("rf: legume after non-legume → Bonus",         sys:_rotationStatusFor("soybean", "wheat"),  "Bonus")
  T.eq("rf: two different cereals → OK",               sys:_rotationStatusFor("wheat", "barley"),   "OK")
  T.eq("rf: legume after legume → OK (not Bonus)",     sys:_rotationStatusFor("peas", "soybean"),   "OK")
  T.eq("rf: perennial forage repeated → OK (not Fatigue)", sys:_rotationStatusFor("grass", "grass"), "OK")
  T.eq("rf: incomplete history → nil",                 sys:_rotationStatusFor("wheat", nil),        nil)
  T.eq("rf: nil candidate → nil",                      sys:_rotationStatusFor(nil, "wheat"),        nil)
end

-- ── projectRotation: read-only projection, disease module ABSENT ──
-- With no SoilDiseaseSystem loaded, the disease direction guard must degrade to "neutral".
do
  local sys = sysWithHistory("wheat", "barley")

  local fatigue = sys:projectRotation(1, "wheat")   -- wheat after wheat
  T.eq("rf: project same crop → Fatigue status",  fatigue.status, "Fatigue")
  T.ok("rf: project same crop → fatigue flag",    fatigue.fatigue == true)
  T.near("rf: project fatigue multiplier = 1.15", fatigue.fatigueMultiplier, cr.FATIGUE_MULTIPLIER)
  T.eq("rf: project same crop → nitrogen neutral", fatigue.nitrogen, "neutral")
  T.eq("rf: project same crop → follows current",  fatigue.follows, "wheat")
  T.eq("rf: disease neutral when module absent",   fatigue.disease, "neutral")

  local bonus = sys:projectRotation(1, "soybean")   -- legume after wheat
  T.eq("rf: project legume → Bonus status",  bonus.status,   "Bonus")
  T.eq("rf: project legume → nitrogen up",   bonus.nitrogen, "up")
  T.ok("rf: project legume → no fatigue",    bonus.fatigue == false)

  local ok = sys:projectRotation(1, "barley")       -- neutral cereal after wheat
  T.eq("rf: project neutral cereal → OK status", ok.status,   "OK")
  T.eq("rf: project neutral cereal → nitrogen neutral", ok.nitrogen, "neutral")
end

-- ── projectRotation: undefined + invalid inputs ───────────
do
  local blank = sysWithHistory(nil, nil)
  local proj = blank:projectRotation(1, "wheat")
  T.eq("rf: no crop history → status nil",  proj.status,  nil)
  T.eq("rf: no crop history → follows nil", proj.follows, nil)

  local sys = sysWithHistory("wheat", "barley")
  T.ok("rf: fieldId nil → nil",         sys:projectRotation(nil, "wheat") == nil)
  T.ok("rf: fieldId <= 0 → nil",        sys:projectRotation(0, "wheat")   == nil)
  T.ok("rf: empty candidate → nil",     sys:projectRotation(1, "")        == nil)
  T.ok("rf: nil candidate → nil",       sys:projectRotation(1, nil)       == nil)
end

-- ── projectRotation: disease direction (#1210) ─────────────
-- The planner no longer reads the crop rotation multiplier (decision D3): the inoculum
-- records model rotation. "up" needs a record that infects the candidate (or one
-- projected from the crop in the ground); "down" is no longer produced. The record
-- rows are in SF-A3-disease_carry_spec_test.lua (A25).
do
  local calls = 0
  local saved = SoilDiseaseSystem
  SoilDiseaseSystem = { rotationMult = function() calls = calls + 1; return 1.2 end }
  local sys = sysWithHistory("wheat", "barley")
  T.eq("rf: #1210 no record waits: the disease direction is neutral", sys:projectRotation(1, "wheat").disease, "neutral")
  T.eq("rf: #1210 the planner does not call rotationMult", calls, 0)
  SoilDiseaseSystem = saved
end

-- ── #739 data surface: the blessed public contract the planner reads ──
-- getCropFamily wraps SoilConstants.CROP_FAMILY (case-insensitive, nil for unknown);
-- getRotationCandidatePool publishes the SAME curated pool the field-detail dialog
-- uses, so the planner surface can never disagree with the foresight rows.
do
  local sys = newSys()

  T.eq("739: getCropFamily grain",           sys:getCropFamily("wheat"),   "grain")
  T.eq("739: getCropFamily pulse (legume)",  sys:getCropFamily("soybean"), "pulse")
  T.eq("739: getCropFamily case-insensitive", sys:getCropFamily("SoyBean"), "pulse")
  T.eq("739: getCropFamily forage",          sys:getCropFamily("grass"),   "forage")
  T.eq("739: getCropFamily unknown → nil",   sys:getCropFamily("unobtanium"), nil)
  T.eq("739: getCropFamily nil → nil",       sys:getCropFamily(nil),       nil)
  T.eq("739: getCropFamily empty → nil",     sys:getCropFamily(""),        nil)

  local pool = sys:getRotationCandidatePool()
  T.ok("739: pool identity == the blessed constant", pool == SoilConstants.ROTATION_CANDIDATE_POOL)
  T.ok("739: pool exposes a legume set",  type(pool.LEGUME) == "table" and #pool.LEGUME > 0)
  T.ok("739: pool exposes a neutral set", type(pool.NEUTRAL) == "table" and #pool.NEUTRAL > 0)
  -- every published candidate must resolve to a real family, or a UI row reads blank
  local allResolve = true
  for _, list in pairs(pool) do
    for _, name in ipairs(list) do
      if sys:getCropFamily(name) == nil then allResolve = false end
    end
  end
  T.ok("739: every pool candidate resolves to a family", allResolve)
  -- the legume pool must actually be legumes (pulse/forage), or the Bonus row lies
  local legumesAreLegumes = true
  for _, name in ipairs(pool.LEGUME) do
    local fam = sys:getCropFamily(name)
    if fam ~= "pulse" and fam ~= "forage" then legumesAreLegumes = false end
  end
  T.ok("739: legume pool holds only pulse/forage crops", legumesAreLegumes)
end
