# SF-A3 pest growth battery: one mutant for each plausible wrong build in the spec's
# table (W rows) and for each model rule (M rows). The bars are the SF-A3-pest_growth_*
# tests: model (G1 to G9, G11, G13 to G16, G19, G21, G22), spray (G7 through the
# sprayer hook), cut (G10, G19, G20 through the cutter wrapper), stream (G17) and
# longrun (G12 against the design simulator) and carry (G6, G18: the host rules of the
# carry-over PR with this PR's growth state).
#
# For each mutation: assert the edit LANDED (exact occurrence count), run the tests that can
# reach the mutated file (run-tests.mjs --loads), record KILLED/SURVIVED with the rows that
# failed, restore the file byte-for-byte and PROVE the restore with a hash.
#
# Anchors are written with "\n"; in a CRLF file they are matched as "\r\n".
#
# RUN IT ALONE: no other test run may share this tree. A battery edits production files in place.
#
# Usage: python3 tools/test/mutate_sf_a3_pest_growth.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)
def sha(b): return hashlib.sha256(b).hexdigest()

SFS = "src/SoilFertilitySystem.lua"
NET = "src/network/NetworkEvents.lua"
HM = "src/hooks/HookManager.lua"
CONST = "src/config/Constants.lua"
PEST = "src/carry/PestCarry.lua"

MUTATIONS = [
 # ── the spec's wrong-build table ────────────────────────────────────────────
 ("W1-one-step-per-pass", SFS,
  [("local n = math.max(1, math.ceil(pg.SUBSTEPS_PER_MONTH * timeFactor - 1e-9))", "local n = 1", 1)],
  "one growth step per pass, no sub-steps (G2)"),
 ("W2a-protection-game-days", SFS,
  [("field.insecticideMonthsLeft = SoilConstants.PEST_GROWTH.PROTECT_MONTHS",
    "field.insecticideMonthsLeft = 10 / ((g_currentMission and g_currentMission.environment and g_currentMission.environment.daysPerPeriod) or 1)", 1)],
  "protection counted as 10 game days (G7, G16)"),
 ("W2b-protection-season-scaled", SFS,
  [("field.insecticideMonthsLeft = SoilConstants.PEST_GROWTH.PROTECT_MONTHS",
    "field.insecticideMonthsLeft = SoilDuration.seasonScaled(10) / 30", 1)],
  "protection through SoilDuration (G16)"),
 ("W3-loss-from-pressure", SFS,
  [("    return math.min(g.L, g.k * J)\n",
    "    local P = field.pestPressure or 0\n    return (P < 20 and 0) or (P < 50 and 5) or (P < 75 and 12) or 20\n", 1)],
  "the loss read from the pressure at the cut (today's tiers) (G5, G10)"),
 ("W4-pest-in-shared-helper", SFS,
  [("    -- Pests are not in this helper (SF-A3): the pest loss is the season injury, read\n",
    "    if (field.pestPressure or 0) >= 20 then modifier = modifier * 0.95 end\n    -- Pests are not in this helper (SF-A3): the pest loss is the season injury, read\n", 1)],
  "the pest penalty kept inside _yieldModifierFromNutrients (G11)"),
 ("W5a-spray-subtracts-points", SFS,
  [("    local own = math.max(0, (field.pestPressure or 0) - gen) * (1 - kill * cov) / (1 - kill * old)\n",
    "    local own = math.max(0, (field.pestPressure or 0) - gen - 100 * kill * (cov - old))\n", 1)],
  "a spray subtracts points (G7)"),
 ("W5b-spray-waits-for-pass", SFS,
  [("    field.pestPressure = math.min(pg.K, own + gen)\n    return true\n",
    "    field._pestSprayPending = math.min(pg.K, own + gen)\n    return true\n", 1)],
  "a spray does not write the pressure; it waits for the next pass (G7)"),
 ("W6a-spray-kills-generalist", SFS,
  [("    local gen = math.max(0, field.pestGeneralist or 0)\n    if field._pestSprayDay ~= today then\n",
    "    local gen = 0; field.pestGeneralist = 0\n    if field._pestSprayDay ~= today then\n", 1)],
  "a spray kills the generalist part (G6, G7)"),
 ("W6b-generalist-multiplies", SFS,
  [("        gen = gen * genDecay\n", "        gen = K / (1 + (K / math.max(gen, 1e-9) - 1) * math.exp(-r * h)) * genDecay\n", 1)],
  "another group's carry multiplies (G6)"),
 ("W7-generalist-not-saved", SFS,
  [("    field.pestGeneralist = math.max(0, math.min(field.pestPressure or 0, num(e.pestGeneralist) or 0))\n",
    "    field.pestGeneralist = 0\n", 1)],
  "the generalist part is not saved (the own part becomes all of the pressure) (G15)"),
 ("W8a-rain-bonus", SFS,
  [("        own = math.min(K, own + g.I * Y * s * f * (1 - q) * tun * h)\n",
    "        own = math.min(K, own + g.I * Y * s * f * (1 - q) * tun * h + (rain and 0.3 * h or 0))\n", 1)],
  "the rain bonus kept (G8)"),
 ("W8b-rain-on-immigration", SFS,
  [("        own = math.min(K, own + g.I * Y * s * f * (1 - q) * tun * h)\n",
    "        own = math.min(K, own + g.I * Y * s * f * (1 - q) * tun * h * rainMult)\n", 1)],
  "rain also cuts immigration (G8)"),
 ("W9a-year-from-math-random", SFS,
  [("            local x = SoilFertilitySystem.pestHash01(self.pestYearSeed, self.pestYearIndex, gi)\n",
    "            local x = math.random()\n", 1)],
  "the year rolled from math.random (G9)"),
 ("W9b-year-on-period-1-only", SFS,
  [("       or period < self.pestYearLastPeriod then\n", "       or period == 1 then\n", 1)],
  "the year rolls only on the day period 1 is seen (G9)"),
 ("W10-loss-skipped-when-slept", SFS,
  [('    if type(context) ~= "table" or context.path == "contract" then return 1 end\n',
    '    if type(context) ~= "table" or context.path == "contract" then return 1 end\n'
    '    if FieldSentry_API and FieldSentry_API.isFieldSimDisabled(context.fieldId) then return 1 end\n', 1)],
  "the loss skipped on any FieldSentry-disabled field, a slept one too (G19)"),
 ("W11-forecast-freezes", SFS,
  [("            mod = mod * self:_pestKeepNow(field, cropName)\n",
    "            mod = mod * self:pestKeepAtCut({ fieldId = fieldId, fruitTypeIndex = liveFruitTypeIndex, path = \"fallback\" })\n", 1)],
  "the forecast freezes the keep (G20)"),
 ("W12-percent-under-J-name", NET,
  [("    streamWriteFloat32(streamId, field.pestDamagePct or 0)\n", "    streamWriteFloat32(streamId, field.pestInjury or 0)\n", 1)],
  "the stream sends J where the percent belongs (G17)"),
 ("W13-cells-left-to-stamps", SFS,
  [("        self:_pestRescaleCells(field)\n", "", 1)],
  "the cells are left to the SF-19 stamps (G21)"),
 ("W14-temperature-per-field", SFS,
  [("    local T = self._pestBatchTemp\n", "    local T = self:_pestTempSnapshot()\n", 1)],
  "the temperature read per field when it runs, not once per batch (G22)"),
 # ── the model rules ─────────────────────────────────────────────────────────
 ("M1-no-decline-above-To", SFS,
  [("    if g.cutoff then return 1 end\n", "    do return 1 end\n", 1)],
  "aphid-led groups do not slow down above the optimum (G1)"),
 ("M2-no-ripening-decline", SFS,
  [("            own = own * math.exp(-m * h)\n", "", 1)],
  "no decline as the crop ripens (G4)"),
 ("M3-injury-ignores-weight", SFS,
  [("        J = J + (w * math.max(0, own - g.D)", "        J = J + (math.max(0, own - g.D)", 1)],
  "the injury ignores the stage weight (G5)"),
 ("M4-no-enemy-recovery", SFS,
  [("        E = 1 - (1 - E) * enemyKeep\n", "", 1)],
  "natural enemies never recover (G2, G12)"),
 ("M5-protection-ignored", SFS,
  [("        local q = math.min(1, prot / h)\n", "        local q = 0\n", 1)],
  "the residual does not stop growth or immigration (G7)"),
 ("M6-spray-leaves-enemies", SFS,
  [("    field.pestEnemies = E * (1 - pg.SPRAY_ENEMY_CUT * cov) / (1 - pg.SPRAY_ENEMY_CUT * old)\n", "", 1)],
  "a spray does not cost natural enemies (G7)"),
 ("M7-contract-loses", SFS,
  [('    if type(context) ~= "table" or context.path == "contract" then return 1 end\n',
    '    if type(context) ~= "table" then return 1 end\n', 1)],
  "the contract path takes the pest loss (G10)"),
 ("M8-no-keep-at-cut", HM,
  [("                            scalar = scalar * soilSystem:pestKeepAtCut(context)\n", "", 1)],
  "the cutter wrapper does not apply the pest keep (G10)"),
 ("M10-residual-stuck-off-host", SFS,
  [("            field.insecticideMonthsLeft = math.max(0, field.insecticideMonthsLeft - timeFactor)\n", "", 1)],
  "with no growing host the residual never runs out (R1)"),
 ("M11-old-save-no-injured-crop", SFS,
  [("    if field.pestInjuryFruit == nil then\n        field.pestInjuryFruit = string.lower(crop)\n",
    "    if false then\n        field.pestInjuryFruit = string.lower(crop)\n", 1)],
  "an old save's standing crop never takes its pest loss (R3)"),
 ("M12-client-forecast-ignores-percent", SFS,
  [("    if field.pestInjury == nil and field.pestInjuryFruit == nil then\n", "    if false then\n", 1)],
  "a client's forecast leaves out the synced damage (R5)"),
 ("M13-rescale-capped-multiply", SFS,
  [("        local v = P + a * ((cell.pestPressure or 0) - mean)\n", "        local v = (cell.pestPressure or 0) * P / mean\n", 1)],
  "the cells are multiplied by P / mean and cut at 100: a sparse pattern loses its mean (G21)"),
 ("M14-host-start-keeps-injury", SFS,
  [("    field.pestInjury = 0\n    field.pestInjuryFruit = crop and string.lower(crop) or nil\n",
    "    field.pestInjuryFruit = crop and string.lower(crop) or nil\n", 1)],
  "a host start keeps the last crop's injury J (G6, G18, RW)"),
 ("M15-other-group-into-pressure-only", PEST,
  [("        field.pestGeneralist = math.max(field.pestGeneralist or 0, eff * frac)\n        field.pestPressure = math.min(100, own + field.pestGeneralist)\n",
    "        field.pestPressure = math.max(field.pestPressure or 0, eff * frac)\n", 1)],
  "another group's carry goes into the own population (the carry-over PR's rule before this PR) (G6)"),
 ("M16-host-end-keeps-generalist", PEST,
  [("    field.pestGeneralist = 0          -- SF-A3 pest growth: the generalist part goes with it\n", "", 1)],
  "host end and the level rule leave pestGeneralist (G18, LR)"),
 ("M17-growth-on-pending-end", SFS,
  [("        local grows = host ~= nil and not (hostEvent and hostEvent.pendingEnd)\n",
    "        local grows = host ~= nil\n", 1)],
  "pests grow on the pass where the host end waits for the combine (PE)"),
 ("M18-drop-floor-0.5", CONST,
  [("    DROP_BELOW = 0.05,", "    DROP_BELOW = 0.5,", 1)],
  "the carry-over floor at 0.5 points: small carries are lost and continuous crops do not build up (G12)"),
 ("M19-other-product-coverage-kills", SFS,
  [("    if product ~= nil and types ~= nil and types[product] == nil\n", "    if false\n", 1)],
  "another product's coverage of the day counts as the insecticide's kill share (S-OP)"),
 ("M20-spray-from-first-tick-snapshot", SFS,
  [("    local own = math.max(0, (field.pestPressure or 0) - gen) * (1 - kill * cov) / (1 - kill * old)\n",
    "    field._o0 = (old == 0) and math.max(0, (field.pestPressure or 0) - gen) or field._o0\n    local own = field._o0 * (1 - kill * cov)\n", 1)],
  "the kill is taken from the first tick's population: a daily pass between two ticks loses its growth (SP)"),
 ("M21-host-start-only-with-setting-on", SFS,
  [("    if hostEvent and hostEvent.started and not SoilFertilitySystem._pestIsNonCrop(hostEvent.started) then\n        self:_pestGrowthHostStart(field, hostEvent.started)\n    end\n", "", 1)],
  "with the setting off on the host-start day the last crop's growth state stays (HS)"),
 ("M22-no-reset-next-day", SFS,
  [("    if last == nil or scf < last then last = 0 end\n", "    if last == nil then last = 0 end\n", 1)],
  "a spray on a later day reads a negative share and kills nothing (CD)"),
 ("M26-secondary-tank-no-kill", SFS,
  [("       and not (type(self._multiTankCoverageHold) == \"string\" and self._multiTankCoverageHold == product) then\n",
    "       and true then\n", 1)],
  "insecticide in a secondary tank kills nothing (CD5)"),
 ("M27-hold-opens-every-field", SFS,
  [("       and not (type(self._multiTankCoverageHold) == \"string\" and self._multiTankCoverageHold == product) then\n",
    "       and not self._multiTankCoverageHold then\n", 1)],
  "during a secondary replay a neighbouring field's other-product coverage counts (CD6)"),
 ("M9-wheat-k-first-calibration", CONST,
  [("                   D = 5,  k = 1.4, L = 30, kill = 0.9,", "                   D = 5,  k = 3.5, L = 30, kill = 0.9,", 1)],
  "the first (Temperate) calibration's k for cereals (G5, G12)"),
]

def run(rel):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    return r.returncode, out.splitlines()

only = sys.argv[1:]
todo = [m for m in MUTATIONS if not only or any(m[0].startswith(o) for o in only)]
for rel in sorted(set(m[1] for m in todo)):
    rc, _ = run(rel)
    if rc != 0:
        print("BASELINE IS NOT GREEN for %s; fix that before trusting the battery." % rel)
        sys.exit(2)
print("baseline green")

killed, survived, bad = [], [], []
for mid, rel, edits, why in todo:
    path = p(rel)
    original = open(path, "rb").read()
    crlf = b"\r\n" in original
    enc = lambda s: (s.replace("\n", "\r\n") if crlf else s).encode("utf-8")
    mutated, ok = original, True
    for old, new, want in edits:
        n = mutated.count(enc(old))
        if n != want:
            print("  !! %s: ANCHOR MISMATCH (%d != %d), mutation NOT applied" % (mid, n, want))
            ok = False
            break
        mutated = mutated.replace(enc(old), enc(new))
    if not ok:
        bad.append(mid)
        continue
    open(path, "wb").write(mutated)
    try:
        assert open(path, "rb").read() == mutated and mutated != original, "edit did not land"
        rc, lines = run(rel)
    finally:
        open(path, "wb").write(original)
    if sha(open(path, "rb").read()) != sha(original):
        print("  !! RESTORE FAILED for %s" % rel)
        sys.exit(3)
    rows = [l.strip() for l in lines if l.strip().startswith("FAIL ") and "assertions passed" not in l]
    if rc != 0:
        killed.append(mid)
        print("  KILLED   %s  [%s]" % (mid, rel))
    else:
        survived.append(mid)
        print("  SURVIVED %s  [%s]" % (mid, rel))
    print("        (%s)" % why)
    for l in rows[:3]:
        print("        " + l[:170])

print("\n==== MUTATION RESULT ====")
print("killed   %d" % len(killed))
print("survived %d %s" % (len(survived), " ".join(survived)))
print("bad edit %d %s" % (len(bad), " ".join(bad)))
print("all files restored byte-identical (hash-checked)")
sys.exit(0 if not survived and not bad else 1)
