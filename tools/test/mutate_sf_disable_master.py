# SoilDisable master switch mutation battery: every gate added by this change must be KILLED by a
# named row of SF-disable-master_switch_accruals_test.lua or SF-disable-master_switch_sprayer_test.lua.
# For each mutation: assert the anchor lands exactly once, run the tests that load the file
# (--loads <file>), restore byte-for-byte and prove it with a hash.
#
# Usage (from the repo root): python3 -u tools/test/mutate_sf_disable_master.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

EF = "src/EstablishmentFailure.lua"
VM = "src/ViabilityMask.lua"
GC = "src/GrowthCredit.lua"
CM = "src/CompostManager.lua"
MD = "src/integrations/SoilMaterialDownBridge.lua"
SC = "src/integrations/SoilScoutingBridge.lua"
HM = "src/hooks/HookManager.lua"
DW = "src/DogEarlyWarning.lua"

GATE = "if HookManager.modSwitchedOff() then return end\n"

MUTATIONS = [
 ("M01-establishment-ungated", EF,
  [("                if modSwitchedOff() then return end\n", "", 1)],
  "the establishment kill sweep still settles after SoilDisable"),
 ("M02-viability-ungated", VM,
  [("onSettle = function() if not modSwitchedOff() then self:startPass() end end,", "onSettle = function() self:startPass() end,", 1)],
  "the viability pass still starts after SoilDisable"),
 ("M03-growthcredit-ungated", GC,
  [("onSettle = function(ctx) if not modSwitchedOff() then self:runDailyPass(ctx) end end,", "onSettle = function(ctx) self:runDailyPass(ctx) end,", 1)],
  "growth credit still accrues after SoilDisable"),
 ("M04-compost-accrual-ungated", CM,
  [("if not modSwitchedOff() and g_currentMission ~= nil and g_currentMission:getIsServer() then", "if g_currentMission ~= nil and g_currentMission:getIsServer() then", 1)],
  "compost still decomposes on the Time Guard clock after SoilDisable"),
 ("M05-compost-fallback-ungated", CM,
  [("    if modSwitchedOff() then self.lastProcessedDay = day return end\n", "", 1)],
  "compost still decomposes on the fallback clock after SoilDisable"),
 ("M05b-compost-fallback-replays", CM,
  [("    if modSwitchedOff() then self.lastProcessedDay = day return end\n", "    if modSwitchedOff() then return end\n", 1)],
  "SoilEnable replays every disabled day of compost in one frame"),
 ("M06-material-age-ungated", MD,
  [("if not SoilMaterialDownBridge.modSwitchedOff() then materialDown:onAgeTick(ctx) end end,", "materialDown:onAgeTick(ctx) end,", 1)],
  "material records still age after SoilDisable"),
 ("M07-material-maint-ungated", MD,
  [("if not SoilMaterialDownBridge.modSwitchedOff() then materialDown:onMaintenanceTick(ctx) end end,", "materialDown:onMaintenanceTick(ctx) end,", 1)],
  "material maintenance still runs after SoilDisable"),
 ("M08-material-condition-ungated", MD,
  [("if not SoilMaterialDownBridge.modSwitchedOff() then materialWetness:onConditionAccrual(ctx) end end,", "materialWetness:onConditionAccrual(ctx) end,", 1)],
  "material condition still accrues after SoilDisable"),
 ("M09-hay-ungated", MD,
  [("if not SoilMaterialDownBridge.modSwitchedOff() then hayBet:onSettle(ctx) end end,", "hayBet:onSettle(ctx) end,", 1)],
  "the hay pass still settles after SoilDisable"),
 ("M10-ladder-ungated", MD,
  [("if not SoilMaterialDownBridge.modSwitchedOff() then yardLadder:onLadderPass(ctx) end end,", "yardLadder:onLadderPass(ctx) end,", 1)],
  "the yard ladder still settles after SoilDisable"),
 ("M11-scouting-ungated", SC,
  [("                if SoilScoutingBridge.modSwitchedOff() then return end\n", "", 1)],
  "walked cells still fade after SoilDisable"),
 ("M12-bridge-helper-inverted", MD,
  [("return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false", "return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == true", 1)],
  "the helper reads the switch backwards, so an enabled mod is frozen"),
 ("M13-bridge-helper-nil-is-off", MD,
  [("return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false", "return sfm ~= nil and sfm.settings ~= nil and not sfm.settings.enabled", 1)],
  "a settings table with no enabled value yet counts as a disable"),
 ("M14-bridge-helper-nomgr-is-off", MD,
  [("return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false", "return sfm == nil or (sfm.settings ~= nil and sfm.settings.enabled == false)", 1)],
  "no manager at all counts as a disable"),
 ("M15-establishment-helper-nil-is-off", EF,
  [("return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false", "return sfm ~= nil and sfm.settings ~= nil and not sfm.settings.enabled", 1)],
  "establishment treats a missing enabled value as a disable"),
 ("M16-rate-multiplier-ungated", HM,
  [("            if not g_SoilFertilityManager or not g_SoilFertilityManager.sprayerRateManager then return end\n            " + GATE, "            if not g_SoilFertilityManager or not g_SoilFertilityManager.sprayerRateManager then return end\n", 1)],
  "the per-vehicle rate multiplier still scales usage after SoilDisable"),
 ("M17-section-sensor-ungated", HM,
  [("            if not sfm or not sfm.sensorManager or not sfm.soilSystem then return end\n            " + GATE + "            -- [SF-73] one physical", "            if not sfm or not sfm.sensorManager or not sfm.soilSystem then return end\n            -- [SF-73] one physical", 1)],
  "field boundary and smart sensor still switch sections after SoilDisable"),
 ("M18-see-and-spray-ungated", HM,
  [("            if not sfm or not sfm.soilSystem then return end\n            " + GATE, "            if not sfm or not sfm.soilSystem then return end\n", 1)],
  "See & Spray still switches sections after SoilDisable"),
 ("M19-variable-rate-ungated", HM,
  [("            if not sfm or not sfm.sensorManager or not sfm.soilSystem then return end\n            " + GATE + "\n            if sfm.settings and sfm.settings.variableRateEnabled", "            if not sfm or not sfm.sensorManager or not sfm.soilSystem then return end\n\n            if sfm.settings and sfm.settings.variableRateEnabled", 1)],
  "variable rate still writes section rates after SoilDisable"),
 ("M20-overlap-ungated", HM,
  [("            if not sfm then return end\n            " + GATE, "            if not sfm then return end\n", 1)],
  "overlap prevention still suppresses sections after SoilDisable"),
 ("M21-overlap-gate-before-flag-clear", HM,
  [("            sprayerSelf._sfOverlapBlockedPass = nil\n\n            local sfm = g_SoilFertilityManager\n            if not sfm then return end\n            " + GATE,
    "            if HookManager.modSwitchedOff() then return end\n            sprayerSelf._sfOverlapBlockedPass = nil\n\n            local sfm = g_SoilFertilityManager\n            if not sfm then return end\n", 1)],
  "a block set before SoilDisable is never cleared, so the permanent gate keeps refusing"),
 ("M22-hook-helper-inverted", HM,
  [("return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false", "return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == true", 1)],
  "the sprayer helper reads the switch backwards"),
 ("M24-dog-warning-ungated", DW,
  [("    if sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false then return end\n", "", 1)],
  "the dog early warning still raises HUD warnings after SoilDisable"),
 ("M25-dog-warning-nil-is-off", DW,
  [("sfm.settings.enabled == false then return end", "not sfm.settings.enabled then return end", 1)],
  "the dog warning treats a missing enabled value as a disable"),
 ("M23-hook-helper-nil-is-off", HM,
  [("return sfm ~= nil and sfm.settings ~= nil and sfm.settings.enabled == false", "return sfm ~= nil and sfm.settings ~= nil and not sfm.settings.enabled", 1)],
  "the sprayer helper counts a missing enabled value as a disable"),
]

def sha(b): return hashlib.sha256(b).hexdigest()


def run_suite(rel):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: (re.sub(r"\x1b\[[0-9;]*m", "", l).strip().encode("ascii", "replace").decode("ascii"))
    fails = [strip(l) for l in out.splitlines() if "FAIL" in l and "assertions passed" not in l]
    crashes = [strip(l) for l in out.splitlines() if "Lua error while loading/running" in l]
    return r.returncode, fails, crashes


only = sys.argv[1:]
for rel in sorted(set(m[1] for m in MUTATIONS)):
    rc, fails, crashes = run_suite(rel)
    if rc != 0:
        print("BASELINE IS NOT GREEN for --loads %s; fix that before trusting any mutation result." % rel)
        for l in fails[:10]:
            print("   " + l)
        sys.exit(2)
    print("baseline green (--loads %s)" % rel)

killed, crashkills, survived, badedit = [], [], [], []
for mid, rel, edits, why in MUTATIONS:
    if only and not any(mid.startswith(o) for o in only):
        continue
    path = p(rel)
    with open(path, "rb") as f:
        original = f.read()
    crlf = b"\r\n" in original
    enc = lambda s: (s.replace("\n", "\r\n") if crlf else s).encode("utf-8")
    ok, mutated = True, original
    for old, new, want in edits:
        ob, nb = enc(old), enc(new)
        n = mutated.count(ob)
        if n != want:
            badedit.append((mid, "anchor matched %dx, expected %d" % (n, want)))
            print("  !! %s: ANCHOR MISMATCH (%d != %d), mutation NOT applied" % (mid, n, want))
            ok = False
            break
        mutated = mutated.replace(ob, nb, want)
    if not ok:
        continue
    with open(path, "wb") as f:
        f.write(mutated)
    with open(path, "rb") as f:
        landed = f.read()
    if landed == original or landed != mutated:
        with open(path, "wb") as f:
            f.write(original)
        badedit.append((mid, "edit did not land"))
        print("  !! %s: EDIT DID NOT LAND" % mid)
        continue
    try:
        rc, fails, crashes = run_suite(rel)
    finally:
        with open(path, "wb") as f:
            f.write(original)
    with open(path, "rb") as f:
        if sha(f.read()) != sha(original):
            print("  !! %s: RESTORE FAILED, stopping" % mid)
            sys.exit(3)
    named = [l for l in fails if l.startswith("FAIL ")]
    if rc != 0:
        killed.append(mid)
        tag = "KILLED  "
        if crashes and not named:
            crashkills.append(mid)
            tag = "KILLED* "
    else:
        survived.append((mid, why))
        tag = "SURVIVED"
    print("  %s %s  [%s]" % (tag, mid, rel))
    print("        (%s)" % why)
    for l in named[:6]:
        print("        " + l[:140])
    for l in crashes[:2]:
        print("        CRASH " + l[:170])

print("\n==== MUTATION RESULT ====")
print("killed   %d (of which %d only by a Lua error, marked KILLED*)" % (len(killed), len(crashkills)))
print("survived %d" % len(survived))
for mid, why in survived:
    print("   SURVIVED %s: %s" % (mid, why))
print("bad edit %d" % len(badedit))
for mid, why in badedit:
    print("   BAD EDIT %s: %s" % (mid, why))
print("all files restored byte-identical (hash-checked per mutation)")
sys.exit(1 if (survived or badedit or crashkills) else 0)
