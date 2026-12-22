# T9 battery: the StateLedger table round-trip carries tilledSinceHarvest and noTillActive.
# Bar: lua/SF-T9-ledger_tillage_flags_test.lua. Each mutation: assert the anchor applies exactly
# once, run the tests that reach the mutated file, record KILLED or SURVIVED, restore the file
# byte for byte and prove it with a hash. Run it alone: it edits production files in place.
# Usage: python3 tools/test/mutate_t9_ledger_tillage_flags.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

SFS = "src/SoilFertilitySystem.lua"
SAVE_T = "            e.tilledSinceHarvest = field.tilledSinceHarvest == true\n"
SAVE_N = "            e.noTillActive       = field.noTillActive == true\n"
LOAD_T = '            if type(e.tilledSinceHarvest) == "boolean" then f.tilledSinceHarvest = e.tilledSinceHarvest end\n'
LOAD_N = '            if type(e.noTillActive) == "boolean" then f.noTillActive = e.noTillActive end\n'

MUTATIONS = [
 ("S1-save-drops-tilled", SFS, [(SAVE_T, "", 1)], "the table save leaves out tilledSinceHarvest"),
 ("S2-save-drops-notill", SFS, [(SAVE_N, "", 1)], "the table save leaves out noTillActive"),
 ("S3-save-tilled-inverted", SFS, [("e.tilledSinceHarvest = field.tilledSinceHarvest == true", "e.tilledSinceHarvest = field.tilledSinceHarvest ~= true", 1)], "tilled flag saved inverted"),
 ("S4-save-notill-inverted", SFS, [("e.noTillActive       = field.noTillActive == true", "e.noTillActive       = field.noTillActive ~= true", 1)], "no-till flag saved inverted"),
 ("S5-save-notill-from-tilled", SFS, [("e.noTillActive       = field.noTillActive == true", "e.noTillActive       = field.tilledSinceHarvest == true", 1)], "no-till saved from the tilled flag"),
 ("S6-save-tilled-always-false", SFS, [("e.tilledSinceHarvest = field.tilledSinceHarvest == true", "e.tilledSinceHarvest = false", 1)], "tilled flag always saved false"),
 ("L1-load-drops-tilled", SFS, [(LOAD_T, "", 1)], "the table load ignores tilledSinceHarvest"),
 ("L2-load-drops-notill", SFS, [(LOAD_N, "", 1)], "the table load ignores noTillActive"),
 ("L3-load-notill-from-tilled", SFS, [("f.noTillActive = e.noTillActive end", "f.noTillActive = e.tilledSinceHarvest end", 1)], "no-till loaded from the tilled key"),
 ("L4-load-tilled-from-notill", SFS, [("f.tilledSinceHarvest = e.tilledSinceHarvest end", "f.tilledSinceHarvest = e.noTillActive end", 1)], "tilled loaded from the no-till key"),
 ("L5-load-notill-default-true", SFS, [('if type(e.noTillActive) == "boolean" then f.noTillActive = e.noTillActive end', "f.noTillActive = e.noTillActive ~= false", 1)], "an old block (no key) loads as no-till"),
 ("L6-load-accepts-any-type", SFS, [('if type(e.noTillActive) == "boolean" then f.noTillActive', 'if e.noTillActive ~= nil then f.noTillActive', 1)], "a non-boolean value is stored"),
 ("L7-load-notill-inverted", SFS, [("f.noTillActive = e.noTillActive end", "f.noTillActive = not e.noTillActive end", 1)], "no-till loaded inverted"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run(rel):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    return r.returncode, out.splitlines()

only = sys.argv[1:]
todo = [m for m in MUTATIONS if not only or any(m[0].startswith(o) for o in only)]
for rel in sorted(set(m[1] for m in todo)):
    rc, _ = run(rel)
    if rc != 0:
        print("BASELINE IS NOT GREEN for %s; fix that before trusting the battery." % rel)
        sys.exit(2)
print("baseline green")

killed, survived, bad = [], [], []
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
        rc, lines = run(rel)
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

print("\n==== MUTATION RESULT ====")
print("killed   %d" % len(killed))
print("survived %d %s" % (len(survived), " ".join(survived)))
print("bad edit %d %s" % (len(bad), " ".join(bad)))
print("all files restored byte-identical (hash-checked)")
sys.exit(0 if not survived and not bad else 1)
