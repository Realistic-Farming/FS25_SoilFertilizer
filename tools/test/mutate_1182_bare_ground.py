# #1182 battery: AUTO on a field with no crop (BARE_GROUND, the manual hint with its key,
# the paused rate row) and the pre-plant P/K build with its player setting (PB rows), and land access on unowned land. The bars
# are SF-1182-bare_ground_witness_test.lua, SF-1182-preplant_build_setting_spec_test.lua and
# the B, K, Z, T, M, U, X and PB groups of SF-73-W1a-hud_target_block_spec_test.lua.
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
SCHEMA = "src/config/SettingsSchema.lua"
PANEL = "src/ui/SoilSettingsPanel.lua"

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
 ("PB1-n-counted-short", "src/target/TargetApplication.lua",
  [('        local counted = not (plan.build and n == "N")', '        local counted = true', 1)],
  "a pre-plant build counts N short although it has no N target"),
 ("PB2-n-binds", "src/target/TargetApplication.lua",
  [("C.bindingLitres(needs, bindCoefs,", "C.bindingLitres(needs, coefs,", 1)],
  "the product's N binds a build dose to nothing"),
 ("PB3-n-only-eligible", "src/target/TargetApplication.lua",
  [("    if not (pos(profile.P) or pos(profile.K)) then return false end\n", "", 1)],
  "an N-only product builds on bare ground"),
 ("PB4-build-off", "src/target/TargetApplication.lua",
  [("    local build = not verdict.accepted and TA.bareBuildEligible(verdict, profile)", "    local build = false", 1)],
  "the pre-plant build never runs"),
 ("PB5-n-not-written", "src/target/TargetApplication.lua",
  [("        bindCoefs = { N = 0, P = coefs.P, K = coefs.K }", "        coefs.N = 0; bindCoefs = coefs", 1)],
  "the product's N does not land in the soil on a build"),
 ("PB6-growing-buildable", FP,
  [("            if living or not ck then verdict.notBuildable = true end", "            if not ck then verdict.notBuildable = true end", 1)],
  "a growing crop under the width takes a build"),
 ("PB7-perennial-buildable", FP,
  [("            if living or not ck then verdict.notBuildable = true end", "            if living then verdict.notBuildable = true end", 1)],
  "cut grass or an unknown crop takes a build"),
 ("PB8-mark-ignored", "src/target/TargetApplication.lua",
  [("    if verdict.notBuildable == true then return false end\n", "", 1)],
  "the build ignores the witness's not-buildable mark"),
 ("PB9-stubble-not-eligible", "src/target/TargetApplication.lua",
  [("TA.BUILD_REASONS = { BARE_GROUND = true, UNSUPPORTED_CROP = true }", "TA.BUILD_REASONS = { BARE_GROUND = true }", 1)],
  "stubble never takes a build (the fall case)"),
 ("PB10-any-reason-eligible", "src/target/TargetApplication.lua",
  [("        if not TA.BUILD_REASONS[r] then return false end\n", "", 1)],
  "a build runs past another reason (boundary, access)"),
 ("PB11-build-names-stubble", "src/target/TargetApplication.lua",
  [("        cropKey = (not build) and verdict.cropKey or nil, sourceMode", "        cropKey = verdict.cropKey, sourceMode", 1)],
  "a build pass names the stubble as its crop"),
 ("PB12-default-off", SCHEMA,
  [('        id = "preplantBuild",\n        type = "boolean",\n        default = true,',
    '        id = "preplantBuild",\n        type = "boolean",\n        default = false,', 1)],
  "the pre-plant build ships off (the owner's decision 1 is on)"),
 ("PB13-setting-ignored", "src/target/TargetApplication.lua",
  [("    if not TA.preplantBuildOn() then return false end\n", "", 1)],
  "the player's off is ignored: AUTO still builds"),
 ("PB14-absent-is-off", "src/target/TargetApplication.lua",
  [('settings.preplantBuild ~= false', 'settings.preplantBuild == true', 1)],
  "a settings table from before the setting reads as off"),
 ("PB15-organic-builds", "src/target/TargetApplication.lua",
  [("    if profile.OM ~= nil and not (C.finite(profile.OM) and profile.OM == 0) then return false end\n", "", 1)],
  "manure, slurry and digestate build on bare ground"),
 ("PB16-npk-builds", "src/target/TargetApplication.lua",
  [("    if pos(profile.N) and pos(profile.P) and pos(profile.K) then return false end\n", "", 1)],
  "a mixed NPK (polifoska, the base-game fertilizers) builds"),
 ("PB17-dap-refused", "src/target/TargetApplication.lua",
  [("    if pos(profile.N) and pos(profile.P) and pos(profile.K) then return false end",
    "    if pos(profile.N) then return false end", 1)],
  "any N refuses the build, so DAP and MAP pause"),
 ("PB18-setting-local", SCHEMA,
  [('        uiId = "sf_preplant_build",\n', '        uiId = "sf_preplant_build",\n        localOnly = true,\n', 1)],
  "the setting is per player: never saved by the server, never sent to clients"),
 ("PB19-not-in-panel", PANEL,
  [('"cropRotation", "autoRateControl", "preplantBuild" }', '"cropRotation", "autoRateControl" }', 1)],
  "the settings page has no row for it"),
 ("PB20-desc-unmapped", PANEL,
  [('    preplantBuild     = "sf_desc_preplantBuild",\n', '', 1)],
  "the settings row has no description"),
 ("PB21-de-label-missing", "translations/translation_de.xml",
  [('    <e k="sf_preplant_build_short" v="P- und K-Aufbau vor der Saat" eh="a1cedf87" />\n', '', 1)],
  "a language file lacks the label"),
 ("PB22-build-row-names-crop", HUD,
  [("    if build then\n        rows[#rows + 1] = { text = string.format(tgt.text(K.passBuild)",
    "    if false then\n        rows[#rows + 1] = { text = string.format(tgt.text(K.passBuild)", 1)],
  "a build pass row reads '<product> on ?, field 7'"),
 ("PB23-build-n-row", HUD,
  [("            if x ~= nil and not (build and n == \"N\") then", "            if x ~= nil then", 1)],
  "a build pass shows an N window and 'below' although it has no N target"),
 ("PB24-pause-kept", "src/target/TargetApplication.lua",
  [("    if TA.isBuildOutcome(r) and self.lastPauseByField ~= nil then self.lastPauseByField[r.fieldId] = nil end\n", "", 1)],
  "the PDA keeps 'no growing crop' after a build dosed the field"),
 ("PB25-any-outcome-is-build", "src/target/TargetApplication.lua",
  [("        and r.cropKey == nil and r.cropFruitIndex == nil\nend", "        and true\nend", 1)],
  "every outcome reads as a build: crop passes lose their crop row and their pause"),
 ("PB26-build-needs-no-reason", "src/target/TargetApplication.lua",
  [("        and r.cropKey == nil and r.cropFruitIndex == nil\nend",
    "        and r.cropKey == nil and r.cropFruitIndex == nil and #(r.reasons or {}) == 0\nend", 1)],
  "a build outcome with a SHORT_* reason reads 'on ?' with an N row and keeps the PDA pause"),
 ("PB27-nothing-counted-on-build", "src/target/TargetApplication.lua",
  [('        local counted = not (plan.build and n == "N")', '        local counted = not plan.build', 1)],
  "no nutrient is ever counted short on a build: potash with P low reads REACHED"),
 ("PB28-target-p30", "src/config/Constants.lua",
  [("        P = SoilConstants.CROP_NUTRIENT_TARGETS.default.P,", "        P = { min = 25, opt = 30 },", 1)],
  "the build window's P is 30, not the default row's 40"),
 ("PB29-target-k30", "src/config/Constants.lua",
  [("        K = SoilConstants.CROP_NUTRIENT_TARGETS.default.K,", "        K = { min = 20, opt = 30 },", 1)],
  "the build window's K is 30, not the default row's 40"),
 ("PB30-stubble-crop-row", "src/target/TargetApplication.lua",
  [("    local entry = build and SoilConstants.SF73_BARE_BUILD.targets\n",
    "    local entry = (build and SoilConstants.CROP_NUTRIENT_TARGETS[verdict.cropKey or \"\"]) or (build and SoilConstants.SF73_BARE_BUILD.targets)\n", 1)],
  "a build on stubble uses the stubble crop's row (barley P 35, K 35)"),
 ("PB31-bare-first-ignores-mark", "src/target/TargetApplication.lua",
  [("    if verdict.notBuildable == true then return false end\n",
    "    if verdict.notBuildable == true and (verdict.reasons or {})[1] ~= \"BARE_GROUND\" then return false end\n", 1)],
  "a width that starts bare builds over a growing crop beside it"),
 ("PB32-withered-is-living", FP,
  [("            if living and type(desc.getIsWithered) == \"function\" and desc:getIsWithered(c.growth) then living = false end\n", "", 1)],
  "withered remains count as a growing crop and never build"),
 ("PB33-priming-names-crop", "src/target/TargetApplication.lua",
  [("              fruitIndex = (not build) and verdict.fruitIndex or nil,\n              cropKey = (not build) and verdict.cropKey or nil })",
    "              fruitIndex = verdict.fruitIndex,\n              cropKey = verdict.cropKey })", 1)],
  "the build's priming result names the stubble crop"),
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
