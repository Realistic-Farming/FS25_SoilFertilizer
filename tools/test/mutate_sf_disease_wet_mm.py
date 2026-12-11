# Soil #1249 rule 3 mutation battery: the CD-15 disease "wet" threshold on SCS's millimetre scale
# (src/disease/CD15Day.lua WET_MOISTURE_MM, src/disease/CD15Model.lua wetAt). Rows live in
# tools/test/lua/CD15-wet_threshold_mm_scale_test.lua. Each mutant runs the selection
# `--loads src/disease/CD15Model.lua`. Every anchor must apply exactly once; the restore is proved by a hash.
# KILLED* means killed only by a Lua error (weak).
#
# Usage (from the repo root):  python3 tools/test/mutate_sf_disease_wet_mm.py <id> | --check | --baseline | --list | --all
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)
DAY = "src/disease/CD15Day.lua"
MODEL = "src/disease/CD15Model.lua"
SELECTION = ["--loads", MODEL]
LIM = "            local mmScale = type(cs.getFieldWater) == \"function\"\n"

MUTATIONS = [
 ("W01-mm-limit-old", DAY, [("D.WET_MOISTURE_MM = 0.7\n", "D.WET_MOISTURE_MM = 0.75\n", 1)], "the mm scale keeps 0.75"),
 ("W02-mm-limit-high", DAY, [("D.WET_MOISTURE_MM = 0.7\n", "D.WET_MOISTURE_MM = 0.71\n", 1)], "0.71: exactly 0.70 is not wet"),
 ("W03-mm-limit-low", DAY, [("D.WET_MOISTURE_MM = 0.7\n", "D.WET_MOISTURE_MM = 0.65\n", 1)], "0.65 (the traffic value) for disease"),
 ("W04-mm-limit-0.8", DAY, [("D.WET_MOISTURE_MM = 0.7\n", "D.WET_MOISTURE_MM = 0.8\n", 1)], "field capacity as the line"),
 ("W05-strict-compare", MODEL, [("            return m >= limit, \"SCS\"\n", "            return m > limit, \"SCS\"\n", 1)], ">= becomes > (exact limit not wet)"),
 ("W06-no-scale-detection", MODEL, [(LIM, "            local mmScale = false\n", 1)], "the mm scale is never detected"),
 ("W07-always-mm", MODEL, [(LIM, "            local mmScale = true\n", 1)], "the old scale gets 0.7 too"),
 ("W08-inverted-detection", MODEL, [("local mmScale = type(cs.getFieldWater) == \"function\"", "local mmScale = type(cs.getFieldWater) ~= \"function\"", 1)], "detection inverted"),
 ("W09-detect-by-call", MODEL, [(LIM, "            local okw, w = pcall(cs.getFieldWater, cs, ci.fieldId)\n            local mmScale = okw and type(w) == \"table\"\n", 1)], "a raising or empty getFieldWater counts as the old scale"),
 ("W10-old-limit-0.7", DAY, [("D.WET_MOISTURE = 0.75 ", "D.WET_MOISTURE = 0.7 ", 1)], "the old scale moves to 0.7"),
 ("W11-old-limit-0.8", DAY, [("D.WET_MOISTURE = 0.75 ", "D.WET_MOISTURE = 0.8 ", 1)], "the old scale moves to 0.8"),
 ("W12-source-weather", MODEL, [("            return m >= limit, \"SCS\"\n", "            return m >= limit, \"WEATHER\"\n", 1)], "the SCS read reports the weather source"),
 ("W13-grain-ignored", MODEL, [("            local fine = CD15Grid.isFinite(grain) and grain > 0 and grain <= self.geometry.cellSize\n", "            local fine = true\n", 1)], "the grain rule is dropped on the old scale too"),
 ("W14-weather-flag-off", MODEL, [("    return input.isWet == true, \"WEATHER\"\n", "    return false, \"WEATHER\"\n", 1)], "the weather fallback never wet"),
 ("W15-getfieldwater-called-wrong", MODEL, [(LIM, "            local mmScale = type(cs.getFieldWater) == \"function\" and cs.getFieldWater(cs, ci.fieldId) ~= nil\n", 1)], "detection calls getFieldWater unguarded (raises out of wetAt)"),
 ("W16-mm-needs-fine", MODEL, [("            if fine or mmScale then\n", "            if fine then\n", 1)], "the mm scale needs a fine grain again (the dead branch)"),
 ("W17-always-accept", MODEL, [("            if fine or mmScale then\n", "            if true then\n", 1)], "the old scale takes coarse reads too"),
 ("W18-and-not-or", MODEL, [("            if fine or mmScale then\n", "            if fine and mmScale then\n", 1)], "or becomes and"),
 ("W19-grain-nan-fine", MODEL, [("CD15Grid.isFinite(grain) and grain > 0 and grain <= self.geometry.cellSize\n", "(grain == nil or grain > 0) and grain <= self.geometry.cellSize\n", 1)], "a nil grain counts as fine"),
 ("W20-limit-by-grain", MODEL, [("local limit = mmScale and CD15Day.WET_MOISTURE_MM", "local limit = (mmScale and fine) and CD15Day.WET_MOISTURE_MM", 1)], "a coarse mm read gets the old 0.75 line"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def read(rel):
    with open(p(rel), "rb") as f: return f.read()

def run_selection():
    r = subprocess.run(["node", "run-tests.mjs"] + SELECTION, cwd=os.path.join(ROOT, "tools", "test"), capture_output=True, text=True, encoding="utf-8", errors="replace", stdin=subprocess.DEVNULL)
    out = r.stdout + r.stderr
    lines = [re.sub(r"\x1b\[[0-9;]*m", "", l).strip() for l in out.splitlines()]
    fails = [l for l in lines if l.startswith("FAIL ") or "Lua error" in l or "group raised" in l]
    return r.returncode, fails, out

def one(m):
    mid, rel, edits, why = m
    data = read(rel)
    mutated = data
    for old, new, want in edits:
        o, n = old.encode(), new.encode()
        if data.count(o) != want:
            print(f"{mid}: ANCHOR want {want}, found {data.count(o)}; nothing changed"); return 2
        mutated = mutated.replace(o, n)
    before = sha(data)
    try:
        with open(p(rel), "wb") as f: f.write(mutated)
        rc, fails, _ = run_selection()
    finally:
        with open(p(rel), "wb") as f: f.write(data)
    if sha(read(rel)) != before:
        print(f"{mid}: RESTORE FAILED"); return 3
    assertion = [f for f in fails if "Lua error" not in f and "group raised" not in f and not f.startswith("FAIL -")]
    verdict = "SURVIVED" if rc == 0 else ("KILLED" if assertion else "KILLED*")
    print(f"{mid}: {verdict}  ({why}); restored {before[:12]}")
    for f in (assertion + [f for f in fails if f not in assertion])[:3]: print("    " + f[:200])
    return 0 if verdict != "SURVIVED" else 1

def main(argv):
    if not argv or argv[0] == "--list":
        for mid, rel, _, why in MUTATIONS: print(f"{mid:34s} {rel}  {why}")
        return 0
    if argv[0] == "--check":
        bad = 0
        for mid, rel, edits, _ in MUTATIONS:
            data = read(rel)
            for old, _, want in edits:
                if data.count(old.encode()) != want: bad += 1; print(f"ANCHOR {mid}: want {want}, found {data.count(old.encode())}")
        print(f"{len(MUTATIONS)} mutants, {bad} bad anchor(s)"); return 1 if bad else 0
    if argv[0] == "--baseline":
        rc, _, out = run_selection(); print([l for l in out.strip().splitlines() if l.strip()][-1]); return rc
    if argv[0] == "--all":
        res = [one(m) for m in MUTATIONS]
        print(f"killed {res.count(0)}/{len(MUTATIONS)}, survived {res.count(1)}, errors {sum(1 for r in res if r not in (0, 1))}")
        return 0 if res.count(0) == len(MUTATIONS) else 1
    picked = [m for m in MUTATIONS if m[0].startswith(argv[0])]
    if len(picked) != 1: print(f"'{argv[0]}' matches {len(picked)}"); return 2
    return one(picked[0])

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
