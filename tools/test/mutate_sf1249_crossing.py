# SF #1249 rule 4 (neighbour crossing threshold on the mm scale) mutation battery.
# Rows live in tools/test/lua/SF-1249-crossing_mm_scale_test.lua. Each anchor must match exactly once;
# the restore is proved by a hash. KILLED* = killed only by a Lua error (weak).
# Usage (repo root): python3 tools/test/mutate_sf1249_crossing.py --check | --baseline | --list | <id>
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = "src/NeighbourCrossing.lua"
GATE = "    if mmScale then return m >= NeighbourCrossing.CONDUCIVE_THRESHOLD_MM end\n"
DETECT = 'local mmScale = type(csMgr) == "table" and type(csMgr.getFieldWater) == "function"\n'

MUTATIONS = [
 ("M01-no-mm-branch", [(GATE, "", 1)], "the fix removed: 0.6 everywhere"),
 ("M02-const-0.6", [("NeighbourCrossing.CONDUCIVE_THRESHOLD_MM = 0.7", "NeighbourCrossing.CONDUCIVE_THRESHOLD_MM = 0.6", 1)], "mm value left at 0.6"),
 ("M03-const-0.65", [("NeighbourCrossing.CONDUCIVE_THRESHOLD_MM = 0.7", "NeighbourCrossing.CONDUCIVE_THRESHOLD_MM = 0.65", 1)], "wrong value"),
 ("M04-const-0.75", [("NeighbourCrossing.CONDUCIVE_THRESHOLD_MM = 0.7", "NeighbourCrossing.CONDUCIVE_THRESHOLD_MM = 0.75", 1)], "disease value instead"),
 ("M05-strict-gt", [("return m >= NeighbourCrossing.CONDUCIVE_THRESHOLD_MM", "return m > NeighbourCrossing.CONDUCIVE_THRESHOLD_MM", 1)], "boundary excluded"),
 ("M06-old-scale-0.7", [("    return m >= NeighbourCrossing.CONDUCIVE_THRESHOLD\n", "    return m >= NeighbourCrossing.CONDUCIVE_THRESHOLD_MM\n", 1)], "old scale moved to 0.7"),
 ("M07-old-const-0.7", [("NeighbourCrossing.CONDUCIVE_THRESHOLD   = 0.6", "NeighbourCrossing.CONDUCIVE_THRESHOLD   = 0.7", 1)], "old constant changed"),
 ("M08-detect-by-read", [(DETECT, 'local mmScale = type(csMgr) == "table" and type(csMgr.getFieldWater) == "function" and select(2, pcall(csMgr.getFieldWater, csMgr, fieldId)) ~= nil\n', 1)], "scale decided by a successful read"),
 ("M09-always-mm", [(DETECT, "local mmScale = true\n", 1)], "no old-scale path"),
 ("M10-never-mm", [(DETECT, "local mmScale = false\n", 1)], "mm path never taken"),
 ("M11-detect-truthy", [('type(csMgr.getFieldWater) == "function"', 'csMgr.getFieldWater ~= nil', 1)], "any non-nil getFieldWater counts"),
 ("M12-nil-is-crossing", [("    if m == nil then return false end", "    if m == nil then return true end", 1)], "no read crosses"),
 ("M13-disease-gate-dropped", [("    if not arc or (arc.disease or 0) <= 0 then return false end", "    if not arc then return false end", 1)], "crossing without infected neighbour"),
 ("M14-inverted", [(GATE, "    if mmScale then return m < NeighbourCrossing.CONDUCIVE_THRESHOLD_MM end\n", 1)], "mm gate inverted"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def path(rel): return os.path.join(ROOT, rel)
def read(rel):
    with open(path(rel), "rb") as f: return f.read()

def anchors(edits):
    data = read(SRC)
    crlf = b"\r\n" in data
    out = []
    for old, new, want in edits:
        o, n = old.encode(), new.encode()
        if crlf:
            o = o.replace(b"\n", b"\r\n"); n = n.replace(b"\n", b"\r\n")
        out.append((o, n, want, data.count(o)))
    return data, out

def run_suite():
    r = subprocess.run(["node", "run-tests.mjs", "--loads", SRC], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    lines = [re.sub(r"\x1b\[[0-9;]*m", "", l).strip() for l in out.splitlines()]
    return r.returncode, [l for l in lines if l.startswith("FAIL ") or "Lua error" in l or "crashed" in l], out

def main(a):
    if not a or a[0] == "--list":
        for m in MUTATIONS: print(f"{m[0]:28s} {m[2]}")
        return 0
    if a[0] == "--check":
        bad = 0
        for mid, edits, why in [(m[0], m[1], m[2]) for m in MUTATIONS]:
            _, f = anchors(edits)
            for i, (_, _, want, got) in enumerate(f):
                if got != want: bad += 1; print(f"ANCHOR {mid} edit {i+1}: want {want}, found {got}")
        print(f"{len(MUTATIONS)} mutants, {bad} bad anchor(s)"); return 1 if bad else 0
    if a[0] == "--baseline":
        rc, _, out = run_suite(); print([l for l in out.strip().splitlines() if l.strip()][-1]); return rc
    picked = [m for m in MUTATIONS if m[0].startswith(a[0])]
    if len(picked) != 1: print(f"'{a[0]}' matches {len(picked)}"); return 2
    mid, edits, why = picked[0]
    data, found = anchors(edits)
    if any(g != w for _, _, w, g in found): print(f"{mid}: ANCHOR mismatch"); return 2
    before = sha(data); mutated = data
    for o, n, _, _ in found: mutated = mutated.replace(o, n)
    if mutated == data: print(f"{mid}: no change"); return 2
    try:
        open(path(SRC), "wb").write(mutated); rc, fails, _ = run_suite()
    finally:
        open(path(SRC), "wb").write(data)
    if sha(read(SRC)) != before: print(f"{mid}: RESTORE FAILED"); return 3
    assertion = [f for f in fails if "Lua error" not in f and "crashed" not in f and not f.startswith("FAIL -")]
    print(f"{mid}: {'SURVIVED' if rc == 0 else ('KILLED' if assertion else 'KILLED*')}  ({why})")
    for f in assertion[:2]: print("    " + f[:160])
    return 0

if __name__ == "__main__": sys.exit(main(sys.argv[1:]))
