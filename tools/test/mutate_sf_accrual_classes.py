# SF accrual classes mutation battery (targeted, a small logic change): the six Time Guard accruals of
# src/integrations/SoilMaterialDownBridge.lua (age, maintenance, condition, hay member, yard ladder) and
# src/integrations/SoilScoutingBridge.lua (scouting age) must be declared flowClass "simulation".
# Rows live in SF-accrual-classes-simulation_entry_test.lua (runs through --loads of the mutated file, so
# every bar that reaches that file runs with it).
#
# Each mutation bends one clause and must be KILLED by a named row. For each: assert the edit LANDED
# (exact occurrence count), run the bars that reach the file, record KILLED/SURVIVED, restore byte for byte
# and PROVE the restore with a hash. "DID NOT APPLY" never counts as a kill. KILLED* means killed only by
# a Lua error (a crash, or a group that raised): a weak kill.
#
# Not run, and why: firstPeriodPolicy and priority of the six are not what this change touches and the Time
# Guard doubles do not read them.
#
# Usage (from the repo root): python3 tools/test/mutate_sf_accrual_classes.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)
def sha(b): return hashlib.sha256(b).hexdigest()

MD = "src/integrations/SoilMaterialDownBridge.lua"
SC = "src/integrations/SoilScoutingBridge.lua"
SIM = 'flowClass         = "simulation",'

def one(prefix_line, cls):
    """Anchor on the registration line pair (id, then the class line) so each lands exactly once."""
    return (prefix_line + "\n            cadence           = \"day\",\n            " + SIM,
            prefix_line + "\n            cadence           = \"day\",\n            " + cls, 1)

MUT = []
def reg(mid, rel, id_expr, cls, why):
    old, new, n = one(id_expr, cls)
    MUT.append((mid, rel, [(old, new, n)], why))

reg("age-calendar",   MD, "okAge = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_AGE, {", 'flowClass         = "calendar",', "age tick left calendar")
reg("maint-calendar", MD, "okMaint = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_MAINTENANCE, {", 'flowClass         = "calendar",', "maintenance left calendar")
reg("cond-calendar",  MD, "okReg = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_CONDITION, {", 'flowClass         = "calendar",', "condition left calendar")
reg("hay-calendar",   MD, "okReg = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_HAY_MEMBER, {", 'flowClass         = "calendar",', "hay member left calendar")
reg("yard-calendar",  MD, "okReg = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_LADDER, {", 'flowClass         = "calendar",', "yard ladder left calendar")
reg("scout-calendar", SC, "okReg = tg:registerAccrual(SoilScoutingBridge.ACCRUAL_AGE, {", 'flowClass         = "calendar",', "scouting age left calendar")
reg("age-usage",      MD, "okAge = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_AGE, {", 'flowClass         = "usage",', "age tick given a money class (usage)")
reg("cond-event",     MD, "okReg = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_CONDITION, {", 'flowClass         = "event",', "condition given a money class (event)")
reg("scout-event",    SC, "okReg = tg:registerAccrual(SoilScoutingBridge.ACCRUAL_AGE, {", 'flowClass         = "event",', "scouting given a money class (event)")
reg("hay-typo",       MD, "okReg = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_HAY_MEMBER, {", 'flowClass         = "simulaton",', "a misspelt class is coerced to calendar by Time Guard")
reg("ladder-typo",    MD, "okReg = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_LADDER, {", 'flowClass         = "Simulation",', "a wrong-case class is coerced to calendar")
reg("maint-omitted",  MD, "okMaint = tg:registerAccrual(SoilMaterialDownBridge.ACCRUAL_MAINTENANCE, {", '-- flowClass omitted', "no class declared defaults to calendar")
# version-skew guard copied from the other three sites: registers nothing on a Time Guard without the class
MUT.append(("scout-guard-old-tg", SC, [(
    "    if tg == nil or tg.registerAccrual == nil then\n        SoilLogger.info(\"[SpatialScouting] Time Guard not detected - walked cells never fade\")",
    "    if tg == nil or tg.registerAccrual == nil\n       or (type(tg.scheduler) == 'table' and tg.scheduler.FLOW_CLASSES ~= nil and tg.scheduler.FLOW_CLASSES.simulation ~= true) then\n        SoilLogger.info(\"[SpatialScouting] Time Guard not detected - walked cells never fade\")", 1)],
    "a version-skew guard that registers nothing on a Time Guard without the class would stop ageing on old Time Guards"))
MUT.append(("age-guard-old-tg", MD, [(
    "    if tg == nil or tg.registerAccrual == nil then\n        -- Neutral when absent",
    "    if tg == nil or tg.registerAccrual == nil\n       or (type(tg.scheduler) == 'table' and tg.scheduler.FLOW_CLASSES ~= nil and tg.scheduler.FLOW_CLASSES.simulation ~= true) then\n        -- Neutral when absent", 1)],
    "the same guard on the material bridge"))

def run_suite(rel):
    r = subprocess.run(["node", p("tools/test/run-tests.mjs"), "--loads", rel], cwd=ROOT,
                       capture_output=True, text=True)
    out = r.stdout + r.stderr
    fails = [l.strip() for l in out.splitlines() if "FAIL" in l]
    crashes = [l.strip() for l in out.splitlines() if "group raised" in l or "Lua error" in l or "load error" in l]
    return r.returncode, fails, crashes

only = sys.argv[1:]
rc, fails, _ = run_suite(MD)
rc2, fails2, _ = run_suite(SC)
if rc != 0 or rc2 != 0:
    print("BASELINE IS NOT GREEN"); print("\n".join((fails + fails2)[:10])); sys.exit(2)
print("baseline green")

killed, crashkills, survived, badedit = [], [], [], []
for mid, rel, edits, why in MUT:
    if only and not any(mid.startswith(o) for o in only):
        continue
    path = p(rel)
    original = open(path, "rb").read()
    mutated, ok = original, True
    for old, new, want in edits:
        n = mutated.count(old.encode())
        if n != want:
            badedit.append((mid, "anchor matched %dx, expected %d" % (n, want)))
            print("  !! %s: ANCHOR MISMATCH (%d != %d)" % (mid, n, want)); ok = False; break
        mutated = mutated.replace(old.encode(), new.encode(), want)
    if not ok:
        continue
    open(path, "wb").write(mutated)
    try:
        rc, fails, crashes = run_suite(rel)
    finally:
        open(path, "wb").write(original)
    if sha(open(path, "rb").read()) != sha(original):
        print("  !! %s: RESTORE FAILED" % mid); sys.exit(3)
    named = [l for l in fails if l.startswith("FAIL ")]
    if rc != 0:
        killed.append(mid); tag = "KILLED  "
        if crashes and not named:
            crashkills.append(mid); tag = "KILLED* "
    else:
        survived.append((mid, why)); tag = "SURVIVED"
    print("  %s %s  (%s)" % (tag, mid, why))
    for l in named[:3]:
        print("        " + l[:160])

print("\n==== MUTATION RESULT ====")
print("killed   %d (of which %d only by a Lua error)" % (len(killed), len(crashkills)))
print("survived %d" % len(survived))
for mid, why in survived: print("   SURVIVED %s: %s" % (mid, why))
print("bad edit %d" % len(badedit))
for mid, why in badedit: print("   BAD EDIT %s: %s" % (mid, why))
sys.exit(0 if not survived and not badedit else 1)
