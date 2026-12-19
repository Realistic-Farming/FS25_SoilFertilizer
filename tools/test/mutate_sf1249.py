# #1249 rule 1 mutation battery: the traffic bruise gate on the millimetre scale
# (src/SoilFertilityManager.lua: _trafficWetnessThreshold). Rows live in
# tools/test/lua/SF-1249-traffic_gate_mm_scale_test.lua.
#
# TARGETED: the lines this PR changes. Each mutant runs only the
# tests that can reach the mutated file (run-tests.mjs --loads src/SoilFertilityManager.lua). Run ONE mutant
# per call, in the foreground, and check free memory by hand right before each (1 GB or more).
#
# The edit is proved to LAND (exact occurrence count) and the restore is proved by a hash. KILLED* means
# killed only by a Lua error: a weak kill, a failure.
#
# NOT RUN: comments.
#
# Usage (from the repo root):
#        py tools/test/mutate_sf1249.py <id>        one mutant (prefix match must be unique)
#        py tools/test/mutate_sf1249.py --check     every anchor matches its count; runs nothing
#        py tools/test/mutate_sf1249.py --baseline  the selected tests, unmutated
#        py tools/test/mutate_sf1249.py --list
import hashlib, os, re, subprocess, sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

MGR = "src/SoilFertilityManager.lua"

MUTATIONS = [
 ("M01-no-detection", MGR,
  [("    if ok and mm then return td.MM_WETNESS_THRESHOLD or 0.65 end\n", "    if false then return td.MM_WETNESS_THRESHOLD or 0.65 end\n", 1)],
  "the millimetre gate never applies: 0.5 everywhere (G1, G2)"),
 ("M02-always-mm", MGR,
  [("    if ok and mm then return td.MM_WETNESS_THRESHOLD or 0.65 end\n", "    if true then return td.MM_WETNESS_THRESHOLD or 0.65 end\n", 1)],
  "0.65 on the old scale too (G3)"),
 ("M03-mm-constant-0.5", "src/config/Constants.lua",
  [("MM_WETNESS_THRESHOLD = 0.65,", "MM_WETNESS_THRESHOLD = 0.5,", 1)],
  "the constant left at today's value (G1)"),
 ("M04-mm-constant-0.75", "src/config/Constants.lua",
  [("MM_WETNESS_THRESHOLD = 0.65,", "MM_WETNESS_THRESHOLD = 0.75,", 1)],
  "the constant 0.75 (G2)"),
 ("M05-mm-constant-0.6", "src/config/Constants.lua",
  [("MM_WETNESS_THRESHOLD = 0.65,", "MM_WETNESS_THRESHOLD = 0.6,", 1)],
  "the constant 0.6 (G1, G2)"),
 ("M06-strict-compare", MGR,
  [("    if wet < self:_trafficWetnessThreshold(td) then return end\n", "    if wet <= self:_trafficWetnessThreshold(td) then return end\n", 1)],
  "the gate is exclusive at the threshold (G2 0.65, G3 0.50)"),
 ("M07-detect-by-getMoisture", MGR,
  [("type(csm.getFieldWater) == \"function\"\n", "type(csm.getMoisture) == \"function\"\n", 1)],
  "the scale is read from getMoisture, so every SCS counts as mm (G3)"),
 ("M08-mission-only", MGR,
  [("(g_currentMission ~= nil and g_currentMission.cropStressManager) or g_cropStressManager\n        return type(csm) == \"table\" and type(csm.getFieldWater)",
    "(g_currentMission ~= nil and g_currentMission.cropStressManager)\n        return type(csm) == \"table\" and type(csm.getFieldWater)", 1)],
  "the bare-global SCS is not detected (G9)"),
 ("M09-global-only", MGR,
  [("(g_currentMission ~= nil and g_currentMission.cropStressManager) or g_cropStressManager\n        return type(csm) == \"table\" and type(csm.getFieldWater)",
    "g_cropStressManager\n        return type(csm) == \"table\" and type(csm.getFieldWater)", 1)],
  "the mission-carried SCS is not detected (G1)"),
 ("M10-call-getFieldWater", MGR,
  [("return type(csm) == \"table\" and type(csm.getFieldWater) == \"function\"\n", "return type(csm) == \"table\" and type(csm.getFieldWater) == \"function\" and csm:getFieldWater(5) ~= nil\n", 1)],
  "the detection calls getFieldWater, so a raise falls back to the old gate (G5)"),
 ("M11-nonfunction-counts", MGR,
  [("type(csm.getFieldWater) == \"function\"\n", "csm.getFieldWater ~= nil\n", 1)],
  "any non-nil getFieldWater counts (G7)"),
 ("M12-compaction-rescaled", MGR,
  [("SoilCompactionModel.pointsForVehicle(vehicle, wet)", "SoilCompactionModel.pointsForVehicle(vehicle, wet * 0.5)", 1)],
  "rule 2 no longer receives the raw blend (G4)"),
 ("M13-inverted-gate", MGR,
  [("    if wet < self:_trafficWetnessThreshold(td) then return end\n", "    if wet > self:_trafficWetnessThreshold(td) then return end\n", 1)],
  "the gate opens on dry ground (G0)"),
 ("M14-old-scale-lowered", MGR,
  [("    local base = td.WETNESS_THRESHOLD or 0.5\n", "    local base = 0.4\n", 1)],
  "the old scale gate moved (G0, G3)"),
 ("M15-pcall-error-means-mm-off", MGR,
  [("    if ok and mm then", "    if ok and mm and false then", 1)],
  "same as no detection through the pcall branch (G1)"),
]


def sha(b): return hashlib.sha256(b).hexdigest()


def read(rel):
    with open(p(rel), "rb") as f: return f.read()


def anchors(rel, edits):
    data = read(rel)
    crlf = b"\r\n" in data
    out = []
    for old, new, want in edits:
        o = old.encode("utf-8")
        n = new.encode("utf-8")
        if crlf:
            o = o.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
            n = n.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
        out.append((o, n, want, data.count(o)))
    return data, out


def run_suite(rel="src/SoilFertilityManager.lua"):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: (re.sub(r"\x1b\[[0-9;]*m", "", l).strip().encode("ascii", "replace").decode("ascii"))
    lines = [strip(l) for l in out.splitlines()]
    fails = [l for l in lines if l.startswith("FAIL ") or "Lua error" in l or "crashed" in l]
    return r.returncode, fails, out


def main(argv):
    if not argv or argv[0] == "--list":
        for mid, rel, _, why in MUTATIONS: print(f"{mid:34s} {rel}  {why}")
        return 0
    if argv[0] == "--check":
        bad = 0
        for mid, rel, edits, _ in MUTATIONS:
            _, found = anchors(rel, edits)
            for i, (_, _, want, got) in enumerate(found):
                if got != want:
                    bad += 1
                    print(f"ANCHOR {mid} edit {i + 1}: want {want}, found {got}")
        print(f"{len(MUTATIONS)} mutants, {bad} bad anchor(s)")
        return 1 if bad else 0
    if argv[0] == "--baseline":
        rc, fails, out = run_suite()
        tail = [l for l in out.strip().splitlines() if l.strip()]
        print(re.sub(r"\x1b\[[0-9;]*m", "", tail[-1]) if tail else "(no output)")
        return rc
    picked = [m for m in MUTATIONS if m[0].startswith(argv[0])]
    if len(picked) != 1:
        print(f"'{argv[0]}' matches {len(picked)} mutants; name exactly one")
        return 2
    mid, rel, edits, why = picked[0]
    data, found = anchors(rel, edits)
    for i, (_, _, want, got) in enumerate(found):
        if got != want:
            print(f"{mid}: ANCHOR edit {i + 1} want {want}, found {got}; nothing changed")
            return 2
    before = sha(data)
    mutated = data
    for o, n, _, _ in found: mutated = mutated.replace(o, n)
    if mutated == data:
        print(f"{mid}: the edit changed nothing; not run")
        return 2
    try:
        with open(p(rel), "wb") as f: f.write(mutated)
        rc, fails, _ = run_suite(rel)
    finally:
        with open(p(rel), "wb") as f: f.write(data)
    after = sha(read(rel))
    if after != before:
        print(f"{mid}: RESTORE FAILED ({before[:12]} -> {after[:12]})")
        return 3
    assertion = [f for f in fails if "Lua error" not in f and "crashed" not in f and not f.startswith("FAIL -")]
    verdict = "SURVIVED" if rc == 0 else ("KILLED" if assertion else "KILLED*")
    print(f"{mid}: {verdict}  ({why}); restored {before[:12]}")
    shown = assertion + [f for f in fails if f not in assertion]
    for f in shown[:4]: print("    " + f[:220])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
