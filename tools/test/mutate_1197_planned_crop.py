# #1197 battery: the planned crop (P and K part). The bars are SF-1197-planned_crop_dose_test.lua,
# SF-1197-planned_crop_store_screens_test.lua, SF-1197-planned_crop_hud_l10n_test.lua, the PC group of
# MAINT-85-event_authorization_spec_test.lua, networksync_roundtrip_test.lua and the R9a rows of
# SF-73-mode_and_result_events_spec_test.lua. All are selected by --loads src/PlannedCrop.lua.
#
# For each mutation: assert the edit LANDED (exact occurrence count), run the selected tests, record
# KILLED when a test fails that did not fail at baseline, restore the file byte for byte and PROVE the
# restore with a hash. Six test files are red at baseline on development (too many local variables in the
# joined chunk); their names are read first and ignored, not hidden.
#
# RUN IT ALONE: a battery edits production files in place.
# Usage: python3 tools/test/mutate_1197_planned_crop.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

PC = "src/PlannedCrop.lua"
SFS = "src/SoilFertilitySystem.lua"
TA = "src/target/TargetApplication.lua"
NE = "src/network/NetworkEvents.lua"
BR = "src/integrations/SoilNetworkSyncBridge.lua"
HUD = "src/ui/SoilHUD.lua"

MUTATIONS = [
 ("M01-read-ignores-owner", PC,
  [("    if PC.ownerOf(farmlandId) ~= by then return nil end\n", "", 1)],
  "a plan of a farm that no longer owns the land stays in force"),
 ("M02-set-ignores-owner", PC,
  [('    if PC.ownerOf(farmlandId) ~= actingFarmId then return false, "NOT_OWNER" end\n', "", 1)],
  "any farm may set any farmland's plan"),
 ("M03-set-ignores-crop", PC,
  [("    if not clear and not PC.isSettable(key) then", "    if false then", 1)],
  "the server accepts a false crop name"),
 ("M04-catch-crop-clears", PC,
  [("    if desc == nil or PC.keyForName(desc.name) == nil then return false end", "    if desc == nil then return false end", 1)],
  "a crop with no target row (grass, carrot) clears the plan"),
 ("M05-sowing-never-clears", PC,
  [('    return clearField(farmlandId, field, "sown " .. tostring(desc.name))', "    return false", 1)],
  "the plan outlives the sowing"),
 ("M06-same-farm-clears", PC,
  [("    if newFarmId ~= nil and newFarmId > 0 and field.plannedByFarmId == newFarmId then return false end\n", "", 1)],
  "an ownership event for the same farm removes the plan"),
 ("M07-perennials-plannable", PC,
  [("            local key = PC.keyForName(name)\n            if key ~= nil and not seen[key] then", "            local key = name\n            if key ~= nil and not seen[key] then", 1)],
  "clover and alfalfa join the start list"),
 ("M08-sanitize-no-list", PC,
  [("    if not PC.isOnStartList(key) then return nil, nil end\n    return key, farmId", "    return key, farmId", 1)],
  "a crop off the list survives a load and the wire"),
 ("M09-sweep-ignores-map", PC,
  [("if key == nil or not PC.onMap(key) then dead", "if key == nil then dead", 1)],
  "a crop the map lost stays planned"),
 ("M10-rowstate-all-members", PC,
  [("        if PC.ownerOf(id) == farmId then\n            out.owned", "        if true then\n            out.owned", 1)],
  "a menu lists farmlands the farm does not own"),
 ("M11-next-wraps", PC,
  [("        if key == current then return options[i + 1] end", "        if key == current then return options[i % #options + 1] end", 1)],
  "the selector never comes back to none"),
 ("M12-build-default-row", TA,
  [("(planKey and SoilConstants.CROP_NUTRIENT_TARGETS[planKey] or SoilConstants.SF73_BARE_BUILD.targets)", "(SoilConstants.SF73_BARE_BUILD.targets)", 1)],
  "AUTO builds to the default row whatever the plan"),
 ("M13-result-drops-plan", TA,
  [("        r.plannedCropKey = plan.plannedCropKey   -- #1197: the plan a build aimed at (nil otherwise)\n", "", 1)],
  "the result does not name the plan"),
 ("M14-needlevels-no-plan", SFS,
  [("    local planKey = self:_plannedCropKey(fieldId)\n    if planKey ~= nil then\n        local th = SoilFertilitySystem.yieldThresholds(planKey)", "    local planKey = nil\n    if planKey ~= nil then\n        local th = SoilFertilitySystem.yieldThresholds(planKey)", 1)],
  "the words and treatment rows ignore the plan"),
 ("M15-info-plan-inactive", SFS,
  [("    if plannedCrop ~= nil and needLevels.crop == nil and needLevels.planned ~= nil then", "    if false then", 1)],
  "the monitor shows the last crop's targets, not the plan's"),
 ("M16-sowing-hook-removed", SFS,
  [("    if PlannedCrop ~= nil then PlannedCrop.onSowing(fieldId, field, seedsFruitType) end\n", "", 1)],
  "the sowing pass never reaches the plan"),
 ("M17-ownership-hook-removed", SFS,
  [("        PlannedCrop.onOwnerChanged(fieldId, self.fieldData[fieldId], farmId)\n", "        local _ = farmId\n", 1)],
  "a sale does not remove the plan"),
 ("M18-ledger-save-drops", SFS,
  [('                plannedCrop           = field.plannedCrop or "",         -- #1197', '                plannedCrop           = "",         -- #1197', 1)],
  "the ledger forgets the plan"),
 ("M19-ledger-load-drops", SFS,
  [("                plannedCrop           = e.plannedCrop,                   -- #1197", "                plannedCrop           = nil,                   -- #1197", 1)],
  "a reload from the ledger forgets the plan"),
 ("M20-event-trusts-wire-farm", NE,
  [("    local farmId = SoilNetworkEvents_ActingFarmId(connection)\n    PlannedCrop.apply(", "    local farmId = 1\n    PlannedCrop.apply(", 1)],
  "the server acts for farm 1 whoever sends"),
 ("M21-event-no-bound", NE,
  [('    if not sfCountWithinBound(count, PlannedCrop.MAX_ROW) then self.refused = "COUNT" return end\n', "", 1)],
  "a forged row count is read"),
 ("M22-tail-drops-plan", NE,
  [("        plannedCrop             = plannedCrop,\n        plannedByFarmId         = plannedBy,", "        plannedCrop             = nil,\n        plannedByFarmId         = nil,", 1)],
  "a client drops the plan from the wire"),
 ("M23-bridge-drops-farm", BR,
  [("PlannedCrop.applyToField(field, arr[i], tonumber(arr[i + 1])) end", "PlannedCrop.applyToField(field, arr[i], 1) end", 1)],
  "the whole-map batch gives every plan farm 1"),
 ("M24-hud-no-plan-row", HUD,
  [('    if build and type(r.plannedCropKey) == "string" and r.plannedCropKey ~= "" then', "    if false then", 1)],
  "the last pass does not say what it built for"),
 ("M25-result-schema-stale", NE,
  [("SoilApplicationTargetResultEvent.SCHEMA = 2", "SoilApplicationTargetResultEvent.SCHEMA = 1", 1)],
  "the result event refuses every result of this build"),

 ("M26-request-creates-record", PC,
  [('    if type(field) ~= "table" then return false, "NO_FIELD" end\n    if clear then', '    if field == nil then field = soil:getOrCreateField(farmlandId, true) end\n    if type(field) ~= "table" then return false, "NO_FIELD" end\n    if clear then', 1)],
  "a request makes a record for ground that is not a field"),
 ("M27-planner-ipairs", "src/ui/RotationPlannerData.lua",
  [("        for i = 1, 3 do   -- not ipairs: an entry may be nil\n            local c = rest[i]\n", "        for _, c in ipairs(rest) do\n", 1)],
  "a nil last crop cuts the planner rows to one"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run(rel=None):
    args = ["--loads", PC] + (["--loads", rel] if rel and rel != PC else [])
    r = subprocess.run(["node", "run-tests.mjs"] + args, cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    bad = set(re.findall(r"^✗ (\S+)", out, re.M))
    rows = [l.strip() for l in out.splitlines() if l.strip().startswith("FAIL ") and "assertions passed" not in l]
    return bad, rows

BASES = {}
def base_for(rel):
    if rel not in BASES: BASES[rel] = run(rel)[0]
    return BASES[rel]
base, _ = run()
print("baseline red files (ignored, they fail on development too):", sorted(base))
only = sys.argv[1:]
todo = [m for m in MUTATIONS if not only or any(m[0].startswith(o) for o in only)]
killed, survived, badedit = [], [], []
for mid, rel, edits, why in todo:
    path = p(rel)
    original = open(path, "rb").read()
    mutated, ok = original, True
    for old, new, want in edits:
        n = mutated.count(old.encode("utf-8"))
        if n != want:
            print("  !! %s: ANCHOR MISMATCH (%d != %d), mutation NOT applied" % (mid, n, want))
            ok = False
            break
        mutated = mutated.replace(old.encode("utf-8"), new.encode("utf-8"))
    if not ok:
        badedit.append(mid)
        continue
    base = base_for(rel)
    open(path, "wb").write(mutated)
    try:
        assert open(path, "rb").read() == mutated and mutated != original, "edit did not land"
        bad, rows = run(rel)
    finally:
        open(path, "wb").write(original)
    if sha(open(path, "rb").read()) != sha(original):
        print("  !! RESTORE FAILED for %s" % rel)
        sys.exit(3)
    new = sorted(bad - base)
    if new or len(rows) > 0:
        killed.append(mid)
        print("  KILLED   %s  [%s]  %s" % (mid, rel, " ".join(new)))
    else:
        survived.append(mid)
        print("  SURVIVED %s  [%s]" % (mid, rel))
    print("        (%s)" % why)
    for l in rows[:2]:
        print("        " + l[:170])

print("\n==== MUTATION RESULT ====")
print("killed   %d of %d" % (len(killed), len(todo)))
print("survived %d %s" % (len(survived), " ".join(survived)))
print("bad edit %d %s" % (len(badedit), " ".join(badedit)))
print("all files restored byte-identical (hash-checked)")
sys.exit(0 if not survived and not badedit else 1)
