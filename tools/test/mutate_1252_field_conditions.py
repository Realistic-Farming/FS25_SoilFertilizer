# #1252 battery: SoilFertilitySystem:getFieldConditions. Each mutation is a plausible wrong version
# of the getter; the bar is SF-1252-field_conditions_test.lua. Works in a temporary copy (the
# working tree is never edited); asserts each anchor applies exactly once and restores byte for
# byte (hash checked). Usage: python3 tools/test/mutate_1252_field_conditions.py [id-prefix ...]
import hashlib, os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BARS = ["SF-1252-field_conditions_test.lua"]
FC = "src/FieldConditions.lua"

MUTATIONS = [
 ("M01-aboveFc-passthrough-constant", FC,
  [("r.aboveFcMm = math.max(0, w.mm - w.tawMm)", "r.aboveFcMm = w.aboveFcMm", 1)],
  "pass SCS's per soil class constant through instead of deriving the excess"),
 ("M02-aboveFc-no-clamp", FC,
  [("r.aboveFcMm = math.max(0, w.mm - w.tawMm)", "r.aboveFcMm = w.mm - w.tawMm", 1)],
  "no clamp at 0: negative below field capacity"),
 ("M03-aboveFc-wrong-sign", FC,
  [("r.aboveFcMm = math.max(0, w.mm - w.tawMm)", "r.aboveFcMm = math.max(0, w.tawMm - w.mm)", 1)],
  "taw minus mm"),
 ("M04-mm-dropped", FC, [("            r.mm = w.mm\n", "            r.mm = nil\n", 1)], "mm not passed through"),
 ("M05-taw-wrong-field", FC, [("            r.tawMm = w.tawMm\n", "            r.tawMm = w.aboveFcMm\n", 1)], "tawMm taken from the class constant aboveFcMm"),
 ("M06-outside-field-default", FC,
  [("    if fieldId == nil then return nil end\n\n    local r, src", "    if fieldId == nil then fieldId = 0 end\n\n    local r, src", 1)],
  "a point outside any field still answers"),
 ("M07-creates-field", FC,
  [("local field = self:getOrCreateField(fieldId, false)", "local field = self:getOrCreateField(fieldId, true)", 1)],
  "the lookup creates a field"),
 ("M08-fraction-fallback", FC,
  [("    local cs = waterSource()\n    if cs ~= nil then", "    local cs = waterSource()\n    if cs == nil then r.mm = 0 end\n    if cs ~= nil then", 1)],
  "a default 0 mm when SCS is absent"),
 ("M09-field-before-point", FC,
  [("    local vm = self.valueMaps\n    if self:vmAvailable()", "    local vm = self.valueMaps\n    if false and self:vmAvailable()", 1)],
  "compaction ignores the point and reads only the field"),
 ("M10-zero-pixel-falls-through", FC,
  [("        if okV and isFinite(v) then\n            r.compaction = v", "        if okV and isFinite(v) and v > 0 then\n            r.compaction = v", 1)],
  "a pixel reading 0 is treated as missing"),
 ("M11-frozen-default-false", FC,
  [("    local fg = self.frozenGround\n", "    r.frozen = false\n    local fg = self.frozenGround\n", 1)],
  "frozen defaults to false with no rule"),
 ("M12-no-pcall", FC,
  [("local ok, w = pcall(cs.getFieldWater, cs, fieldId, x, z)", "local ok, w = true, cs.getFieldWater(cs, fieldId, x, z)", 1)],
  "a throwing SCS read reaches the caller"),
 ("M11b-frozen-no-reading-false", FC,
  [("if fg ~= nil and type(fg.hasReading) == \"function\" and fg:hasReading() then", "if fg ~= nil then", 1)],
  "no temperature read reported as not frozen"),
 ("M12b-vm-no-pcall", FC,
  [("local okV, v = pcall(vm.readValueAtWorld, vm, \"compaction\", x, z)", "local okV, v = true, vm:readValueAtWorld(\"compaction\", x, z)", 1)],
  "a throwing value map read reaches the caller"),
 ("M13-stale-reuse", FC,
  [("    r.aboveFcMm, r.frozen, r.compaction = nil, nil, nil\n    src.water, src.frozen, src.compaction = nil, nil, nil\n", "", 1)],
  "the reused table is not cleared"),
 ("M14-new-table-per-call", FC,
  [("    local r, src = result, result.sources", "    local r, src = { sources = {} }, nil\n    src = r.sources", 1)],
  "a new table per call"),
 ("M15-nan-accepted", FC,
  [("    return type(v) == \"number\" and v == v and math.abs(v) ~= math.huge", "    return type(v) == \"number\"", 1)],
  "NaN and infinity accepted"),
 ("M16-passes-no-position", FC,
  [("pcall(cs.getFieldWater, cs, fieldId, x, z)", "pcall(cs.getFieldWater, cs, fieldId)", 1)],
  "the point is not handed to Seasonal Crop Stress"),
 ("M17-source-wrong", FC,
  [("src.compaction = \"field value\"", "src.compaction = \"value map at the point\"", 1)],
  "the source label names the wrong resolution"),
]

def sha(b): return hashlib.sha256(b).hexdigest()

def make_copy():
    tmp = tempfile.mkdtemp(prefix="mut1252-")
    for d in ("src", "translations"):
        shutil.copytree(os.path.join(ROOT, d), os.path.join(tmp, d))
    t_src = os.path.join(ROOT, "tools", "test")
    t_dst = os.path.join(tmp, "tools", "test")
    os.makedirs(os.path.join(t_dst, "lua"))
    for f in os.listdir(t_src):
        fp = os.path.join(t_src, f)
        if os.path.isfile(fp) and f.endswith((".mjs", ".json")):
            shutil.copy2(fp, t_dst)
    os.symlink(os.path.join(t_src, "node_modules"), os.path.join(t_dst, "node_modules"))
    lsrc = os.path.join(t_src, "lua")
    for f in os.listdir(lsrc):
        if f in BARS or not f.endswith("_test.lua"):
            src = os.path.join(lsrc, f)
            (shutil.copytree if os.path.isdir(src) else shutil.copy2)(src, os.path.join(t_dst, "lua", f))
    return tmp

def run(tmp):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", "src/FieldConditions.lua"], cwd=os.path.join(tmp, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    return r.returncode, out.splitlines()

only = sys.argv[1:]
todo = [m for m in MUTATIONS if not only or any(m[0].startswith(o) for o in only)]
tmp = make_copy()
try:
    rc, lines = run(tmp)
    summary = [l for l in lines if "assertions passed" in l]
    if rc != 0:
        print("BASELINE IS NOT GREEN in the copy; fix that before trusting the battery.")
        print("\n".join(lines[-20:]))
        sys.exit(2)
    print("baseline green: " + (summary[-1].strip() if summary else "?"))
    killed, survived, bad = [], [], []
    for mid, rel, edits, why in todo:
        path = os.path.join(tmp, rel)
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
            bad.append(mid)
            continue
        open(path, "wb").write(mutated)
        try:
            assert open(path, "rb").read() == mutated and mutated != original, "edit did not land"
            rc, lines = run(tmp)
        finally:
            open(path, "wb").write(original)
        if sha(open(path, "rb").read()) != sha(original):
            print("  !! RESTORE FAILED for %s" % rel)
            sys.exit(3)
        rows = [l.strip() for l in lines if l.strip().startswith("FAIL ") and "assertions passed" not in l]
        errs = [l.strip() for l in lines if "Lua error" in l]
        if rc != 0:
            killed.append(mid)
            print("  KILLED   %s  [%s]" % (mid, rel))
        else:
            survived.append(mid)
            print("  SURVIVED %s  [%s]" % (mid, rel))
        print("        (%s)" % why)
        for l in (rows + errs)[:3]:
            print("        " + l[:170])
    print("\n==== MUTATION RESULT ====")
    print("killed   %d of %d" % (len(killed), len(todo)))
    print("survived %d %s" % (len(survived), " ".join(survived)))
    print("bad edit %d %s" % (len(bad), " ".join(bad)))
    print("the working tree was never edited; the copy was restored byte-identical after each mutation")
    sys.exit(0 if not survived and not bad else 1)
finally:
    shutil.rmtree(tmp, ignore_errors=True)
