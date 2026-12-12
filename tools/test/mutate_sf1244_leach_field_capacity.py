# Mutation battery for #1244: the no-rain leach starts at Seasonal Crop Stress's field capacity on the
# millimetre scale (src/SoilFertilitySystem.lua applyRainEffects, src/config/Constants.lua).
# Rows live in SF-1244-leach_field_capacity_entry_test.lua. Each mutant runs the benches selected by
# `--loads src/FrozenGround.lua` (a small set that includes the new bench). KILLED* (Lua error only) counts as a failure.
# Usage: python3 tools/test/mutate_sf1244_leach_field_capacity.py <id> | --check | --baseline | --list | --all
import os, re, subprocess, sys, hashlib
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)
SF = "src/SoilFertilitySystem.lua"
CO = "src/config/Constants.lua"
SELECT = ["--loads", "src/FrozenGround.lua"]
DET = '                    if moisture ~= nil and type(csMgr.getFieldWater) == "function" then\n'
MUTATIONS = [
 ("M01-never-mm", SF, [(DET, '                    if false then\n', 1)], "the mm scale is never detected: 0.55 everywhere"),
 ("M02-always-mm", SF, [(DET, '                    if moisture ~= nil then\n', 1)], "an older SCS is read as the mm scale (the call is guarded by pcall)"),
 ("M03-default-055", SF, [("fieldThreshold = rain.IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT", "fieldThreshold = moistThreshold", 1)], "an unusable getFieldWater keeps 0.55"),
 ("M04-default-0", CO, [("IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT = 0.8", "IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT = 0.0", 1)], "the default field capacity is 0"),
 ("M05-default-085", CO, [("IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT = 0.8", "IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT = 0.85", 1)], "the default field capacity is 0.85"),
 ("M06-ignore-published-fc", SF, [("                            fieldThreshold = w.fieldCapacity\n", "                            fieldThreshold = fieldThreshold\n", 1)], "the published fieldCapacity is ignored"),
 ("M07-fc-no-upper-bound", SF, [(" and w.fieldCapacity > 0 and w.fieldCapacity < 1 then", " and w.fieldCapacity > 0 then", 1)], "fieldCapacity of 1 or more is accepted (divide by zero)"),
 ("M08-fc-no-lower-bound", SF, [(" and w.fieldCapacity > 0 and w.fieldCapacity < 1 then", " and w.fieldCapacity < 1 then", 1)], "fieldCapacity of 0 or less is accepted"),
 ("M09-fc-no-type-check", SF, [('type(w.fieldCapacity) == "number"\n                           and ', '', 1)], "a text fieldCapacity is compared"),
 ("M10-drive-uses-old-threshold", SF, [("((moisture - fieldThreshold) / (1.0 - fieldThreshold))", "((moisture - fieldThreshold) / (1.0 - moistThreshold))", 1)], "the drive denominator keeps 0.45"),
 ("M11-gate-margin", SF, [("if moisture and moisture > fieldThreshold then", "if moisture and moisture > fieldThreshold + 0.05 then", 1)], "the gate needs 0.05 above field capacity"),
 ("M12-gate-saturation-only", SF, [("if moisture and moisture > fieldThreshold then", "if moisture and moisture >= 1.0 then", 1)], "the gate opens only at saturation"),
 ("M13-fc-offset", SF, [("fieldThreshold = w.fieldCapacity\n", "fieldThreshold = w.fieldCapacity - 0.05\n", 1)], "the start sits 0.05 below field capacity"),
 ("M14-read-on-filled-day", SF, [("                    if ok and type(m) == \"number\" then moisture = m end\n                    -- #1244", "                    if ok and type(m) == \"number\" then moisture = m end\n                    -- #1244", 1)], "placeholder replaced below"),
 ("M15-no-pcall", SF, [("local okw, w = pcall(csMgr.getFieldWater, csMgr, fieldId)", "local okw, w = true, csMgr.getFieldWater(csMgr, fieldId)", 1)], "a raising getFieldWater is not caught"),
 ("M16-rain-day-gated", SF, [("        if rainScale and rainScale > SoilConstants.RAIN.MIN_RAIN_THRESHOLD then", "        if false then", 0)], "placeholder replaced below"),
]
# drop the two placeholders (kept out of the list on purpose)
MUTATIONS = [m for m in MUTATIONS if m[0] not in ("M14-read-on-filled-day", "M16-rain-day-gated")]
MUTATIONS.append(("M14-amplifier-below-fc-dropped", SF, [("scsMoistureMult = 1.0 + moisture * rain.MOISTURE_LEACH_GAIN * omBuffer", "scsMoistureMult = 1.0 + math.max(0, moisture - fieldThreshold) * rain.MOISTURE_LEACH_GAIN * omBuffer", 1)], "the rain-day amplifier is cut below field capacity (decision D3 keeps it)"))
MUTATIONS.append(("M15b-scale-040-to-1", SF, [("* rain.IRRIGATION_LEACH_SCALE\n                    if irrigDrive > drive then drive = irrigDrive end\n                end\n            else", "\n                    if irrigDrive > drive then drive = irrigDrive end\n                end\n            else", 1)], "the 0.40 scale is dropped on the level path"))

def sha(b): return hashlib.sha256(b).hexdigest()
def read(rel):
    with open(p(rel), "rb") as f: return f.read()
def anchors(rel, edits):
    data = read(rel); crlf = b"\r\n" in data; out = []
    for old, new, want in edits:
        o, n = old.encode(), new.encode()
        if crlf:
            o = o.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n"); n = n.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
        out.append((o, n, want, data.count(o)))
    return data, out
def run_bench():
    r = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=os.path.join(ROOT, "tools", "test"), capture_output=True, text=True, errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: re.sub(r"\x1b\[[0-9;]*m", "", l).strip()
    fails = [strip(l) for l in out.splitlines() if strip(l).startswith("FAIL ") or "Lua error" in l]
    return r.returncode, fails, out
def one(mid, rel, edits, why):
    data, found = anchors(rel, edits)
    for i, (_, _, want, got) in enumerate(found):
        if got != want: print(f"{mid}: ANCHOR edit {i+1} want {want}, found {got}; nothing changed"); return "ANCHOR"
    before = sha(data); m = data
    for o, n, _, _ in found: m = m.replace(o, n)
    if m == data: print(f"{mid}: no change"); return "ANCHOR"
    try:
        open(p(rel), "wb").write(m); rc, fails, _ = run_bench()
    finally:
        open(p(rel), "wb").write(data)
    if sha(read(rel)) != before: print(f"{mid}: RESTORE FAILED"); return "RESTORE"
    af = [f for f in fails if "Lua error" not in f and not f.startswith("FAIL -")]
    v = "SURVIVED" if rc == 0 else ("KILLED" if af else "KILLED*")
    print(f"{mid}: {v}  ({why})")
    for f in fails[:3]: print("    " + f[:200])
    return v
def main(a):
    if not a or a[0] == "--list":
        for m in MUTATIONS: print(m[0], m[1], m[3]); return 0
    if a[0] == "--check":
        bad = 0
        for mid, rel, edits, _ in MUTATIONS:
            _, f = anchors(rel, edits)
            for i, (_, _, w, g) in enumerate(f):
                if g != w: bad += 1; print(f"ANCHOR {mid} edit {i+1}: want {w}, found {g}")
        print(f"{len(MUTATIONS)} mutants, {bad} bad anchor(s)"); return 1 if bad else 0
    if a[0] == "--baseline":
        rc, _, out = run_bench(); print(re.sub(r"\x1b\[[0-9;]*m", "", out.strip().splitlines()[-1])); return rc
    if a[0] == "--all":
        res = [one(*m[:3], m[3]) for m in MUTATIONS]
        print("killed", sum(1 for r in res if r == "KILLED"), "of", len(res)); return 0
    pk = [m for m in MUTATIONS if m[0].startswith(a[0])]
    if len(pk) != 1: print("name exactly one"); return 2
    one(*pk[0][:3], pk[0][3]); return 0
if __name__ == "__main__": sys.exit(main(sys.argv[1:]))
