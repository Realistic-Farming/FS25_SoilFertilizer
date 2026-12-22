# SoilFertilizer #1263 mutation battery: the eight mineral phosphorus coefficients are 0.27 of their old
# value (src/config/Constants.lua, FERTILIZER_PROFILES). Rows live in SF-1263-phosphorus_scale_spec_test.lua
# and SF-1263-phosphorus_auto_rate_spec_test.lua.
#
# Each mutant runs `node run-tests.mjs --loads src/target/TargetNutrientCore.lua --loads src/NExempt.lua`
# (28 files: both new bars, the target core and entry benches, the legume tools bar). A mutant counts as
# KILLED only when a row of a SF-1263 file fails; a kill by another file alone is reported as KILLED-OTHER
# and is not enough. KILLED* means a Lua error only: a weak kill.
#
# NOT RUN, and why: comments; the value of PPM_DISPLAY.P and the rates (not changed by #1263).
#
# Anchors are written with "\n"; in a CRLF file they are matched as "\r\n".
#
# Usage: python3 tools/test/mutate_sf1263_phosphorus_scale.py <id>   one mutant (a unique prefix)
#        python3 tools/test/mutate_sf1263_phosphorus_scale.py --check    every anchor matches its count; runs nothing
#        python3 tools/test/mutate_sf1263_phosphorus_scale.py --baseline the selected benches, unmutated
#        python3 tools/test/mutate_sf1263_phosphorus_scale.py --list
#        python3 tools/test/mutate_sf1263_phosphorus_scale.py --all      every mutant in turn
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

K = "src/config/Constants.lua"
SELECT = ["--loads", "src/target/TargetNutrientCore.lua", "--loads", "src/NExempt.lua"]
NEW = ("SF-1263-phosphorus_scale_spec_test.lua", "SF-1263-phosphorus_auto_rate_spec_test.lua")

# (id, [(old, new, count)], why)
M = []
def m(mid, old, new, why, count=1):
    M.append((mid, K, [(old, new, count)], why))

m("M01-map-old", "MAP               = { N=11.1, P=111.0, K=0.00 }", "MAP               = { N=11.1, P=411.5, K=0.00 }", "MAP keeps its old P")
m("M02-liquid-map-old", "LIQUID_MAP        = { N=11.1, P=111.0, K=0.00 }", "LIQUID_MAP        = { N=11.1, P=411.5, K=0.00 }", "LIQUID_MAP keeps its old P")
m("M03-dap-old", "DAP               = { N=16.4, P=89.0,  K=0.00 }", "DAP               = { N=16.4, P=329.2, K=0.00 }", "DAP keeps its old P")
m("M04-liquid-dap-old", "LIQUID_DAP        = { N=16.4, P=89.0,  K=0.00 }", "LIQUID_DAP        = { N=16.4, P=329.2, K=0.00 }", "LIQUID_DAP keeps its old P")
m("M05-polifoska-old", "POLIFOSKA         = { N=5.4, P=38.6,  K=50.0 }", "POLIFOSKA         = { N=5.4, P=143.0, K=50.0 }", "POLIFOSKA keeps its old P")
m("M06-fertilizer-old", "FERTILIZER        = { N=41.1, P=44.4,  K=24.7 }", "FERTILIZER        = { N=41.1, P=164.6, K=24.7 }", "FERTILIZER keeps its old P")
m("M07-liquidfert-old", "LIQUIDFERTILIZER  = { N=79.2, P=53.5,  K=44.5 }", "LIQUIDFERTILIZER  = { N=79.2, P=198.0, K=44.5 }", "LIQUIDFERTILIZER keeps its old P")
m("M08-starter-old", "STARTER           = { N=63.5, P=161.0, K=0.00 }", "STARTER           = { N=63.5, P=595.0, K=0.00 }", "STARTER keeps its old P")
m("M09-map-real", "MAP               = { N=11.1, P=111.0, K=0.00 }", "MAP               = { N=11.1, P=41.2,  K=0.00 }", "MAP at the real size (factor 0.10), not the compressed one")
m("M10-map-slightly-high", "MAP               = { N=11.1, P=111.0, K=0.00 }", "MAP               = { N=11.1, P=140.0, K=0.00 }", "MAP at 0.34 of the old")
m("M11-map-n-scaled", "MAP               = { N=11.1, P=111.0, K=0.00 }", "MAP               = { N=3.0, P=111.0, K=0.00 }", "N of MAP scaled with P")
m("M12-polifoska-k-scaled", "POLIFOSKA         = { N=5.4, P=38.6,  K=50.0 }", "POLIFOSKA         = { N=5.4, P=38.6,  K=13.5 }", "K of POLIFOSKA scaled with P")
m("M13-fertilizer-k-scaled", "FERTILIZER        = { N=41.1, P=44.4,  K=24.7 }", "FERTILIZER        = { N=41.1, P=44.4,  K=6.7 }", "K of FERTILIZER scaled with P")
m("M14-manure-p-scaled", "MANURE            = { N=0.53, P=0.25,  K=0.45, OM=0.000809 }", "MANURE            = { N=0.53, P=0.07,  K=0.45, OM=0.000809 }", "organic P scaled too")
m("M15-compost-p-scaled", "COMPOST           = { N=0.74, P=0.55, K=0.55, OM=0.00208 }", "COMPOST           = { N=0.74, P=0.15, K=0.55, OM=0.00208 }", "organic P scaled too (compost)")
m("M16-wheat-removal-scaled", "wheat      = { N=2.00, P=0.80, K=1.50 }", "wheat      = { N=2.00, P=0.22, K=1.50 }", "harvest removal scaled with the fertilizer")
m("M17-potash-k-scaled", "POTASH            = { N=0.00, P=0.00, K=100.0 }", "POTASH            = { N=0.00, P=0.00, K=27.0 }", "potassium scaled (its own proposal)")
m("M18-starter-n-scaled", "STARTER           = { N=63.5, P=161.0, K=0.00 }", "STARTER           = { N=17.1, P=161.0, K=0.00 }", "N of STARTER scaled with P")
m("M19-fertilizer-p-zero", "FERTILIZER        = { N=41.1, P=44.4,  K=24.7 }", "FERTILIZER        = { N=41.1, P=0.0,  K=24.7 }", "FERTILIZER carries no P")
M.append(("M20-panel-trace-8pct", "src/ui/SoilSprayerInfoPanel.lua", [("maxProfileVal * 0.2", "maxProfileVal * 0.08", 1)],
          "the panel keeps the 8 % trace rule: MAP, DAP and POLIFOSKA gain an N row"))

def sha(b): return hashlib.sha256(b).hexdigest()
def read(rel):
    with open(p(rel), "rb") as f: return f.read()

def anchors(rel, edits):
    data = read(rel)
    crlf = b"\r\n" in data
    out = []
    for old, new, want in edits:
        o, n = old.encode("utf-8"), new.encode("utf-8")
        if crlf:
            o = o.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
            n = n.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
        out.append((o, n, want, data.count(o)))
    return data, out

strip = lambda l: re.sub(r"\x1b\[[0-9;]*m", "", l).strip().encode("ascii", "replace").decode("ascii")

def run_bench():
    r = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    lines = [strip(l) for l in out.splitlines()]
    failing_files = [l.split(" (")[0][2:] for l in lines if l.startswith("x ") or l.startswith("✗ ") or l.startswith("? ")]
    failing_files += [l.split(" (")[0][2:] for l in lines if l[:1] in ("?",) and False]
    fails = [l for l in lines if l.startswith("FAIL ") or "Lua error" in l]
    return r.returncode, fails, lines

def one(mid, rel, edits, why):
    data, found = anchors(rel, edits)
    for i, (_, _, want, got) in enumerate(found):
        if got != want:
            print(f"{mid}: ANCHOR edit {i + 1} want {want}, found {got}; nothing changed"); return 2
    before = sha(data)
    mutated = data
    for o, n, _, _ in found: mutated = mutated.replace(o, n)
    if mutated == data:
        print(f"{mid}: the edit changed nothing; not run"); return 2
    try:
        with open(p(rel), "wb") as f: f.write(mutated)
        rc, fails, lines = run_bench()
    finally:
        with open(p(rel), "wb") as f: f.write(data)
    if sha(read(rel)) != before:
        print(f"{mid}: RESTORE FAILED"); return 3
    bad = [l for l in lines if re.match(r"^\S?\s*(SF-\S+_test\.lua) \(\d+ passed, [1-9]\d* failed\)", l)]
    hit_new = any(n in l for l in bad for n in NEW)
    assertionFails = [f for f in fails if "Lua error" not in f]
    if rc == 0: verdict = "SURVIVED"
    elif hit_new: verdict = "KILLED" if assertionFails else "KILLED*"
    else: verdict = "KILLED-OTHER"
    print(f"{mid}: {verdict}  ({why}); restored {before[:12]}")
    for f in fails[:2]: print("    " + f[:180])
    return 0 if verdict == "KILLED" else 1

def main(argv):
    if not argv or argv[0] == "--list":
        for mid, rel, _, why in M: print(f"{mid:28s} {rel}  {why}")
        return 0
    if argv[0] == "--check":
        bad = 0
        for mid, rel, edits, _ in M:
            _, found = anchors(rel, edits)
            for i, (_, _, want, got) in enumerate(found):
                if got != want:
                    bad += 1; print(f"ANCHOR {mid} edit {i + 1}: want {want}, found {got}")
        print(f"{len(M)} mutants, {bad} bad anchor(s)")
        return 1 if bad else 0
    if argv[0] == "--baseline":
        rc, _, lines = run_bench()
        print(lines[-1] if lines else "(no output)")
        return rc
    if argv[0] == "--all":
        rcs = [one(*mm) for mm in M if mm[2][0][2] > 0]
        print(f"{sum(1 for r in rcs if r == 0)} killed of {len(rcs)}")
        return 0 if all(r == 0 for r in rcs) else 1
    picked = [mm for mm in M if mm[0].startswith(argv[0])]
    if len(picked) != 1:
        print(f"'{argv[0]}' matches {len(picked)} mutants; name exactly one"); return 2
    return one(*picked[0])

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
