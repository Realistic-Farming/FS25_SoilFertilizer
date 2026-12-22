# Soil #1249 rule 5 battery: the drilling advice "risky ground" threshold on SCS's millimetre
# scale. The bar is lua/SF-1249-drilling_advice_mm_scale_test.lua (the old-scale rows also live in
# lua/drilling_advisory_test.lua and MAINT-200-drilling_row_wording_test.lua).
#
# For each mutation: assert the edit LANDED (exact occurrence count), run the bar alone, record
# KILLED/SURVIVED with the rows that failed, restore the file byte-for-byte and PROVE the restore
# with a hash. The bar is run through a temporary copy of run-tests.mjs that selects one test file;
# the copy is deleted at the end. RUN IT ALONE: it edits production files in place.
#
# Usage: python3 tools/test/mutate_sf1249_drilling_mm.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

SYS = "src/SoilFertilitySystem.lua"
CON = "src/config/Constants.lua"
DET = 'if type(cs.getFieldWater) == "function" then wetAt = d.WET_GROUND_MOISTURE_MM end'

MUTATIONS = [
 ("M1-mm-never-detected", SYS, [(DET, 'if false then wetAt = d.WET_GROUND_MOISTURE_MM end', 1)],
  "the mm scale is never recognised: the old 0.5 applies everywhere"),
 ("M2-mm-always", SYS, [(DET, 'if true then wetAt = d.WET_GROUND_MOISTURE_MM end', 1)],
  "the old scale gets the mm number too"),
 ("M3-detect-not-nil", SYS, [(DET, 'if cs.getFieldWater ~= nil then wetAt = d.WET_GROUND_MOISTURE_MM end', 1)],
  "any non-nil getFieldWater counts as the mm scale"),
 ("M4-detect-needs-good-read", SYS,
  [(DET, 'if type(cs.getFieldWater) == "function" and pcall(cs.getFieldWater, cs, fieldId) then wetAt = d.WET_GROUND_MOISTURE_MM end', 1)],
  "a failing getFieldWater falls back to the old number"),
 ("M5-strict-greater", SYS, [("moist >= wetAt", "moist > wetAt", 1)],
  "the trip point itself is not risky"),
 ("M6-const-0.7", CON, [("WET_GROUND_MOISTURE_MM     = 0.75", "WET_GROUND_MOISTURE_MM     = 0.7", 1)],
  "mm threshold 0.7"),
 ("M7-const-0.8", CON, [("WET_GROUND_MOISTURE_MM     = 0.75", "WET_GROUND_MOISTURE_MM     = 0.8", 1)],
  "mm threshold at field capacity (the rejected free-water style test)"),
 ("M8-const-0.76", CON, [("WET_GROUND_MOISTURE_MM     = 0.75", "WET_GROUND_MOISTURE_MM     = 0.76", 1)],
  "mm threshold a hair high"),
 ("M9-old-const-moved", CON, [("WET_GROUND_MOISTURE        = 0.5,", "WET_GROUND_MOISTURE        = 0.6,", 1)],
  "the old-scale number changed"),
 ("M10-likelihood-gate-le", SYS, [("out.likelihood < d.RISKY_LIKELIHOOD", "out.likelihood <= d.RISKY_LIKELIHOOD", 1)],
  "rain exactly at the likelihood limit reads as good"),
 ("M11-ignore-moisture-flag", SYS, [("if hasMoisture and moist >= wetAt then", "if moist >= wetAt then", 1)],
  "an unreadable moisture counts as the default 0.5 on the old scale"),
 ("M12-min-of-both", SYS, [(DET, 'if type(cs.getFieldWater) == "function" then wetAt = math.min(d.WET_GROUND_MOISTURE, d.WET_GROUND_MOISTURE_MM) end', 1)],
  "the mm scale keeps the lower of the two numbers"),
 ("M13-advice-writes", SYS, [('        return "sf_notify_drill_risky"\n', '        cs.lastAdvice = 1\n        return "sf_notify_drill_risky"\n', 1)],
  "the advice writes to the SCS manager"),
 ("M14-mm-risky-when-rain-unlikely", SYS, [('        return "sf_notify_drill_good"\n', '        if type(cs.getFieldWater) == "function" and hasMoisture and moist >= d.WET_GROUND_MOISTURE_MM then return "sf_notify_drill_risky" end\n        return "sf_notify_drill_good"\n', 1)],
  "wet mm ground is risky even when rain is not likely"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
RUNNER = os.path.join(ROOT, "tools", "test", "_run-one-tmp.mjs")
def make_runner():
    s = open(os.path.join(ROOT, "tools", "test", "run-tests.mjs"), encoding="utf-8").read()
    a = "let testFiles = allTestFiles;"
    assert s.count(a) == 1
    open(RUNNER, "w", encoding="utf-8").write(s.replace(a, 'let testFiles = allTestFiles.filter((f) => f.includes("SF-1249-drilling_advice_mm_scale"));'))
def run():
    r = subprocess.run(["node", RUNNER], cwd=os.path.join(ROOT, "tools", "test"), capture_output=True, text=True,
                       encoding="utf-8", errors="replace")
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    return r.returncode, out.splitlines()

only = sys.argv[1:]
todo = [m for m in MUTATIONS if not only or any(m[0].startswith(o) for o in only)]
make_runner()
killed, survived, bad = [], [], []
try:
    rc, lines = run()
    if rc != 0 or not any("PASS" in l for l in lines):
        print("BASELINE IS NOT GREEN; fix that before trusting the battery.")
        sys.exit(2)
    print("baseline green")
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
            rc, lines = run()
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
finally:
    if os.path.exists(RUNNER): os.remove(RUNNER)

print("\n==== MUTATION RESULT ====")
print("killed   %d of %d" % (len(killed), len(todo)))
print("survived %d %s" % (len(survived), " ".join(survived)))
print("bad edit %d %s" % (len(bad), " ".join(bad)))
print("all files restored byte-identical (hash-checked)")
sys.exit(0 if not survived and not bad else 1)
