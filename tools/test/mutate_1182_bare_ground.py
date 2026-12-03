# #1182 battery: AUTO on a field with no crop (BARE_GROUND, the manual hint with its key,
# the paused rate row, and land access on unowned land). The bars are SF-1182-bare_ground_witness_test.lua and the B, K, Z, T,
# M, U and X groups of SF-73-W1a-hud_target_block_spec_test.lua.
#
# For each mutation: assert the edit LANDED (exact occurrence count), run the tests that can
# reach the mutated file (run-tests.mjs --loads), record KILLED/SURVIVED with the rows that
# failed, restore the file byte-for-byte and PROVE the restore with a hash.
#
# Anchors are written with "\n"; in a CRLF file they are matched as "\r\n".
#
# RUN IT ALONE: no other test run may share this tree. A battery edits production files in place.
#
# Usage: py tools/test/mutate_1182_bare_ground.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

FP = "src/target/TargetFootprint.lua"
CORE = "src/target/TargetNutrientCore.lua"
HUD = "src/ui/SoilHUD.lua"

MUTATIONS = [
 ("A11-open-area-still-asks", FP,
  [("if opts.openArea ~= true then", "if true then", 1)],
  "a work area that needs no owned farmland is asked anyway"),
 ("A8-first-cell-decides", FP,
  [("seenFarmlands[c.farmland] = true", "if seenFarmlands[c.farmland] then return end seenFarmlands[c.farmland] = true", 1)],
  "only the first cell of a farmland is read: a contract edge is refused"),
 ("A9-no-final-refusal", FP,
  [('if not access[id] then add("FARM_ACCESS") end', "", 1)],
  "a farmland with no yes is not refused"),
 ("A10-open-area-ignored", "src/target/TargetApplication.lua",
  [(" openArea = geometry.openArea,", "", 1)],
  "a work area that needs no owned farmland is refused"),
 ("A1-farmland-manager-only", FP,
  [("if workAreaType ~= nil and vehicle ~= nil and type(vehicle.getIsAccessibleAtWorldPosition)", "if false and type(vehicle.getIsAccessibleAtWorldPosition)", 1)],
  "the sprayer's own access test is never asked"),
 ("A2-sprayer-no-ignored", FP,
  [("if ok then return accessible == true end", "if ok and accessible == true then return true end", 1)],
  "a no from the sprayer falls through to the farmland rule"),
 ("A3-unowned-fallback-open", FP,
  [("fm:getFarmlandOwner(fm:getFarmlandIdAtWorldPosition(x, z)) == 0 then", "fm:getFarmlandOwner(fm:getFarmlandIdAtWorldPosition(x, z)) == -1 then", 1)],
  "without the sprayer's test, unowned land is accessible"),
 ("A4-no-pcall", FP,
  [("local ok, accessible = pcall(vehicle.getIsAccessibleAtWorldPosition, vehicle, farmId, x, z, workAreaType)",
    "local ok, accessible = true, vehicle:getIsAccessibleAtWorldPosition(farmId, x, z, workAreaType)", 1)],
  "a raising sprayer test breaks the witness"),
 ("A5-witness-drops-vehicle", FP,
  [("env.canAccess(opts.farmId, c.x, c.z, opts.vehicle, opts.workAreaType)", "env.canAccess(opts.farmId, c.x, c.z)", 1)],
  "the witness does not pass the vehicle to the access test"),
 ("A6-caller-drops-vehicle", "src/target/TargetApplication.lua",
  [("vehicle = sprayer, workAreaType = geometry.areaType, ", "", 1)],
  "target application does not pass the vehicle: a mission on unowned land is refused"),
 ("A7-no-area-type", FP,
  [("areaType = chosen[1].type,", "", 1)],
  "the geometry carries no work area type: a mission on unowned land is refused"),
 ("B1-bare-reads-unknown", FP,
  [('add("BARE_GROUND") return end', 'add("UNKNOWN_GROUND") return end', 1)],
  "bare ground on a known field is unread ground again (the reported text)"),
 ("B2-nil-fruit-not-bare", FP,
  [("if c.fruit == nil or c.fruit == 0 then add(\"BARE_GROUND\")", "if c.fruit == 0 then add(\"BARE_GROUND\")", 1)],
  "a nil fruit answer on a known field falls through to the crop checks"),
 ("B3-bare-no-return", FP,
  [('add("BARE_GROUND") return end', 'add("BARE_GROUND") end', 1)],
  "a bare cell goes on to the crop checks and also adds a crop reason"),
 ("B4-no-reader-is-bare", FP,
  [('            if c.fruit == false then add("UNKNOWN_GROUND") return end\n', '', 1)],
  "a missing fruit reader reads as no growing crop (UNSUPPORTED_CROP), not unread ground"),
 ("B5-wrapper-answers-nil", FP,
  [("getFruitTypeIndexAtWorldPos == nil then return false end", "getFruitTypeIndexAtWorldPos == nil then return nil end", 1)],
  "the engine wrapper answers nil (bare) when the fruit reader is missing"),
 ("I1-part-sown-names-crop", "src/target/TargetApplication.lua",
  [(" or has.UNSUPPORTED_CROP or has.BARE_GROUND then", " or has.UNSUPPORTED_CROP then", 1)],
  "a part-sown refusal names the sown crop as its target"),
 ("O1-bare-not-displayed", CORE,
  [('    "BARE_GROUND", "UNSUPPORTED_CROP",', '    "UNSUPPORTED_CROP",', 1)],
  "no surface names bare ground (the reason is carried but never displayed)"),
 ("O2-bare-below-no-crop", CORE,
  [('    "BARE_GROUND", "UNSUPPORTED_CROP",', '    "UNSUPPORTED_CROP", "BARE_GROUND",', 1)],
  "bare ground over stubble is named as no growing crop and becomes a PDA crop pause"),
 ("O3-bare-not-on-wire-list", CORE,
  [('    "SOURCE_CONTRACT_UNAVAILABLE", "DOUBLED_AMOUNT_ACTIVE", "FOOTPRINT_PRIMING",\n    "BARE_GROUND",\n}',
    '    "SOURCE_CONTRACT_UNAVAILABLE", "DOUBLED_AMOUNT_ACTIVE", "FOOTPRINT_PRIMING",\n}', 1)],
  "the reason is missing from the reason list"),
 ("H1-hint-any-reason", HUD,
  [("        if not SoilHUD.TARGET_NO_CROP[x] then return false end\n", "", 1)],
  "the manual hint shows beside any other reason"),
 ("H2-hint-on-empty", HUD,
  [("    if type(reasons) ~= \"table\" or #reasons == 0 then return false end",
    "    if type(reasons) ~= \"table\" then return false end", 1)],
  "a result with no reason counts as no crop"),
 ("H3-bare-not-no-crop", HUD,
  [("SoilHUD.TARGET_NO_CROP = { UNSUPPORTED_CROP = true, BARE_GROUND = true }",
    "SoilHUD.TARGET_NO_CROP = { UNSUPPORTED_CROP = true }", 1)],
  "bare ground gets no manual hint"),
 ("H4-unbound-key-named", HUD,
  [("    if ok and kind == \"live\" and type(chord) == \"string\" and chord ~= \"\" then",
    "    if ok and kind ~= \"absent\" and type(chord) == \"string\" and chord ~= \"\" then", 1)],
  "an unbound action prints 'Press unassigned to turn AUTO off'"),
 ("H5-empty-chord-named", HUD,
  [("    if ok and kind == \"live\" and type(chord) == \"string\" and chord ~= \"\" then",
    "    if ok and kind == \"live\" and type(chord) == \"string\" then", 1)],
  "an empty live chord prints 'Press  to turn AUTO off'"),
 ("H6-notice-raw-format", HUD,
  [("            if view.noteArg ~= nil then note = string.format(note, tostring(view.noteArg)) end\n            body =",
    "            body =", 1)],
  "the notice shows the raw '%s' in place of the key"),
 ("R1-rate-not-zeroed", HUD,
  [("self:formatRate(autoPaused and 0 or curMult, rateConfig)", "self:formatRate(curMult, rateConfig)", 1)],
  "the rate row shows the selected step while nothing is applied"),
 ("R2-final-is-pause", HUD,
  [("    if type(view) ~= \"table\" or view.final or view.reason == nil then return false end",
    "    if type(view) ~= \"table\" or view.reason == nil then return false end", 1)],
  "the final result after AUTO goes off still reads as a live pause"),
 ("R3-priming-is-pause", HUD,
  [("    return c ~= nil and not c.notRefusal\n", "    return c ~= nil\n", 1)],
  "the first boom line (priming) reads as a pause"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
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
