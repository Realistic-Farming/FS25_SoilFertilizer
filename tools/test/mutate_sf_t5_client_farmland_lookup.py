# SF-T5 mutation battery: a pure client finds the engine Field by FARMLAND id, not by array index.
# Rows live in tools/test/lua/SF-T5-client_farmland_field_lookup_spec_test.lua.
# Each mutant is proved to LAND (exact occurrence count), run on the tests that reach the mutated file,
# and the file is restored and proved by a hash. KILLED* means killed only by a Lua error.
# Usage (repo root):  py tools/test/mutate_sf_t5_client_farmland_lookup.py [--check | --baseline | --list | <id>]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

UTILS = "src/utils/SoilUtils.lua"
NET = "src/network/NetworkEvents.lua"
BRIDGE = "src/integrations/SoilNetworkSyncBridge.lua"

BATCH_OLD = "local fsField = SoilUtils.getFieldByFarmlandId(fieldId)\n                    layerSys"
UPD_OLD = "local fsField = SoilUtils.getFieldByFarmlandId(self.fieldId)"
BR_OLD = "local fsField = SoilUtils.getFieldByFarmlandId(fieldId)"

MUTATIONS = [
 ("M01-compare-not-equal", UTILS, [("f.farmland.id == farmlandId", "f.farmland.id ~= farmlandId", 1)], "finds every other Field"),
 ("M02-array-index", UTILS, [("    for _, f in pairs(fields) do\n        if f and f.farmland and f.farmland.id == farmlandId then", "    do local f = fields[farmlandId]\n        if f then", 1)], "the old array index lookup"),
 ("M03-ipairs", UTILS, [("for _, f in pairs(fields) do", "for _, f in ipairs(fields) do", 1)], "stops at the first gap in the table"),
 ("M04-index-fallback", UTILS, [("    return nil\nend\n\n--- The vehicle", "    return fields[farmlandId]\nend\n\n--- The vehicle", 1)], "falls back to the array index"),
 ("M05-no-farmland-guard", UTILS, [("if f and f.farmland and f.farmland.id", "if f and f.farmland.id", 1)], "a Field with no farmland raises"),
 ("M06-wrong-key", UTILS, [("f.farmland.id == farmlandId", "f.id == farmlandId", 1)], "reads a key a Field does not have"),
 ("M07-off-by-one", UTILS, [("f.farmland.id == farmlandId", "f.farmland.id == farmlandId + 1", 1)], "the next farmland"),
 ("M08-no-fields-guard", UTILS, [("    if not fields then return nil end\n", "", 1)], "no fields table raises"),
 ("M09-batch-index", NET, [(BATCH_OLD, "local fsField = g_fieldManager and g_fieldManager.fields and g_fieldManager.fields[fieldId]\n                    layerSys", 1)], "the batch sync reverts to the array index"),
 ("M10-update-index", NET, [(UPD_OLD, "local fsField = g_fieldManager and g_fieldManager.fields and g_fieldManager.fields[self.fieldId]", 1)], "the field update reverts to the array index"),
 ("M11-bridge-index", BRIDGE, [(BR_OLD, "local fsField = g_fieldManager and g_fieldManager.fields and g_fieldManager.fields[fieldId]", 1)], "the bridge reverts to the array index"),
 ("M12-update-wrong-id", NET, [(UPD_OLD, "local fsField = SoilUtils.getFieldByFarmlandId(self.fieldId + 1)", 1)], "the update looks up the next farmland"),
 ("M13-bridge-first-field", BRIDGE, [(BR_OLD, "local fsField = g_fieldManager and g_fieldManager.fields and g_fieldManager.fields[1]", 1)], "the bridge always paints the first Field"),
 ("M14-batch-no-field", NET, [(BATCH_OLD, "local fsField = nil\n                    layerSys", 1)], "the batch passes no Field"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def read(rel):
    with open(p(rel), "rb") as f: return f.read()

def run_suite(rel):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    lines = [re.sub(r"\x1b\[[0-9;]*m", "", l).strip() for l in out.splitlines()]
    fails = [l for l in lines if l.startswith("FAIL ") or "Lua error" in l or "crashed" in l]
    return r.returncode, fails

def land(rel, edits):
    data = read(rel); text = data.decode("utf-8")
    for old, new, want in edits:
        if text.count(old) != want: return None, data
        text = text.replace(old, new)
    return text.encode("utf-8"), data

def one(m):
    mid, rel, edits, why = m
    new, orig = land(rel, edits)
    if new is None:
        print(mid, "ANCHOR DID NOT LAND"); return False
    h = sha(orig)
    try:
        with open(p(rel), "wb") as f: f.write(new)
        rc, fails = run_suite(rel)
    finally:
        with open(p(rel), "wb") as f: f.write(orig)
    assert sha(read(rel)) == h, "restore failed"
    strong = [l for l in fails if "Lua error" not in l and "crashed" not in l]
    kind = "SURVIVED" if rc == 0 else ("KILLED" if strong else "KILLED*")
    print("%-24s %-9s %s (%d failing lines)" % (mid, kind, why, len(fails)))
    return rc != 0

def main():
    a = sys.argv[1:]
    if a == ["--list"]:
        for m in MUTATIONS: print(m[0], m[1], m[3])
    elif a == ["--check"]:
        bad = 0
        for mid, rel, edits, why in MUTATIONS:
            new, _ = land(rel, edits)
            print(mid, "ok" if new is not None else "ANCHOR MISSING"); bad += new is None
        sys.exit(1 if bad else 0)
    elif a == ["--baseline"]:
        for rel in (UTILS, NET, BRIDGE):
            rc, fails = run_suite(rel); print(rel, "rc", rc, fails)
    else:
        sel = [m for m in MUTATIONS if not a or m[0].startswith(a[0])]
        res = [one(m) for m in sel]
        print("killed %d/%d" % (sum(res), len(res)))
        sys.exit(0 if all(res) else 1)
main()
