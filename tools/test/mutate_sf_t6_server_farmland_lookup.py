# SF-T6 mutation battery: the server finds the engine Field by FARMLAND id in the weed-map write, the sward restore and the field object lookup.
# Rows live in tools/test/lua/SF-T6-server_farmland_field_lookup_spec_test.lua.
# Each mutant is proved to LAND (exact occurrence count), run on the tests that reach the mutated file,
# and the file is restored and proved by a hash. KILLED* means killed only by a Lua error.
# Usage (repo root):  py tools/test/mutate_sf_t6_server_farmland_lookup.py [--check | --baseline | --list | <id>]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

SYS = "src/SoilFertilitySystem.lua"
UTILS = "src/utils/SoilUtils.lua"
W = "local fsField = SoilUtils.getFieldByFarmlandId(fieldId)\n    if not fsField then\n        self:log(\"[WeedMap]"
G = "local fsField = SoilUtils.getFieldByFarmlandId(farmlandId)\n    if not fsField then return end"
F = "    return SoilUtils.getFieldByFarmlandId(fieldId)\nend"

MUTATIONS = [
 ("M01-weed-array-index", SYS, [(W, "local fsField = g_fieldManager.fields[fieldId]\n    if not fsField then\n        self:log(\"[WeedMap]", 1)], "the weed write reverts to the array index"),
 ("M02-weed-index-guarded", SYS, [(W, "local fsField = g_fieldManager.fields[fieldId]\n    if fsField and not fsField.farmland then fsField = SoilUtils.getFieldByFarmlandId(fieldId) end\n    if not fsField then\n        self:log(\"[WeedMap]", 1)], "the old rule: any farmland is accepted"),
 ("M03-weed-first-field", SYS, [(W, "local fsField = g_fieldManager.fields[1]\n    if not fsField then\n        self:log(\"[WeedMap]", 1)], "always the first Field"),
 ("M04-weed-wrong-id", SYS, [(W, "local fsField = SoilUtils.getFieldByFarmlandId(fieldId + 1)\n    if not fsField then\n        self:log(\"[WeedMap]", 1)], "the next farmland"),
 ("M05-weed-no-field", SYS, [(W, "local fsField = nil\n    if not fsField then\n        self:log(\"[WeedMap]", 1)], "never writes"),
 ("M06-sward-array-index", SYS, [(G, "local fsField = g_fieldManager.fields[farmlandId]\n    if not fsField then return end", 1)], "the sward restore reverts to the array index"),
 ("M07-sward-index-fallback", SYS, [(G, "local fsField = SoilUtils.getFieldByFarmlandId(farmlandId) or g_fieldManager.fields[farmlandId]\n    if not fsField then return end", 1)], "a farmland with no Field takes the Field at its index"),
 ("M08-sward-wrong-id", SYS, [(G, "local fsField = SoilUtils.getFieldByFarmlandId(farmlandId + 1)\n    if not fsField then return end", 1)], "the next farmland"),
 ("M09-find-index-fallback", SYS, [(F, "    return SoilUtils.getFieldByFarmlandId(fieldId) or (g_fieldManager and g_fieldManager.fields and g_fieldManager.fields[fieldId])\nend", 1)], "the lookup falls back to the array index"),
 ("M10-find-array-index", SYS, [(F, "    return g_fieldManager and g_fieldManager.fields and g_fieldManager.fields[fieldId]\nend", 1)], "the lookup is the array index"),
 ("M11-find-wrong-id", SYS, [(F, "    return SoilUtils.getFieldByFarmlandId(fieldId - 1)\nend", 1)], "the previous farmland"),
 ("M12-helper-compare", UTILS, [("f.farmland.id == farmlandId", "f.farmland.id ~= farmlandId", 1)], "the helper finds every other Field"),
 ("M13-helper-index-fallback", UTILS, [("    return nil\nend\n\n--- The vehicle", "    return fields[farmlandId]\nend\n\n--- The vehicle", 1)], "the helper falls back to the array index"),
 ("M14-weed-skip-withered-guard", SYS, [(W, "local fsField = SoilUtils.getFieldByFarmlandId(fieldId)\n    fsField = fsField and g_fieldManager.fields[1]\n    if not fsField then\n        self:log(\"[WeedMap]", 1)], "the weed write goes to Field one once a Field is found"),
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
        for rel in (UTILS, SYS):
            rc, fails = run_suite(rel); print(rel, "rc", rc, fails)
    else:
        sel = [m for m in MUTATIONS if not a or m[0].startswith(a[0])]
        res = [one(m) for m in sel]
        print("killed %d/%d" % (sum(res), len(res)))
        sys.exit(0 if all(res) else 1)
main()
