# Mutation battery for the waterlogging trip point on SeasonalCropStress's millimetre scale
# (src/EstablishmentFailure.lua: _scsFieldCapacity, _mmThreshold, _waterlogged and the two
# call sites). Rows live in establishment_scs_scale_entry_test.lua; the battery runs every bar
# that reaches the file (run-tests.mjs --loads src/EstablishmentFailure.lua). The whole suite is
# run separately on the unmutated code.
#
# Each mutation bends one clause and must be KILLED by a named row. For each: assert the edit
# LANDED (exact occurrence count), run the bars, record KILLED/SURVIVED with the named rows,
# restore byte-for-byte and PROVE the restore with a hash. "DID NOT APPLY" never counts as a
# kill. KILLED* means killed only by a Lua error: a weak kill, a failure.
#
# Usage (from the repo root): python3 tools/test/mutate_sf_establishment_scs_scale.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

EF = "src/EstablishmentFailure.lua"

MUTATIONS = [
 ("M01-trip-point-not-from-fc", EF,
  [("    return fc + (1 - fc) * EstablishmentFailure.MM_TRIP_SHARE * keep\n",
    "    return base * keep\n", 1)],
  "the old absolute numbers on the mm scale (0.65 and below sit under field capacity)"),
 ("M02-floor-ratio-dropped", EF,
  [("    if keep < floorKeep then keep = floorKeep end\n", "", 1)],
  "no floor on the margin: a low seedbed weight shrinks it to nothing"),
 ("M03-floor-is-the-old-absolute", EF,
  [("    local floorKeep = EstablishmentFailure.THRESHOLD_FLOOR / base\n",
    "    local floorKeep = EstablishmentFailure.THRESHOLD_FLOOR\n", 1)],
  "the floor 0.5 used as a share of the margin instead of 0.5 / 0.85"),
 ("M04-compaction-not-clamped-high", EF,
  [("    if c < 0 then c = 0 elseif c > 100 then c = 100 end\n    local base",
    "    if c < 0 then c = 0 end\n    local base", 1)],
  "compaction above 100 shrinks the margin below zero"),
 ("M05-compaction-not-clamped-low", EF,
  [("    if c < 0 then c = 0 elseif c > 100 then c = 100 end\n    local base",
    "    if c > 100 then c = 100 end\n    local base", 1)],
  "negative compaction raises the trip point above the plain one"),
 ("M06-seedbed-weight-ignored", EF,
  [("    keep = keep * (field and field.seedbedWeight or 1.0)\n", "", 1)],
  "direct drilling into stubble trips no easier"),
 ("M07-compaction-ignored", EF,
  [("    local keep = 1 - (EstablishmentFailure.COMPACTION_THRESHOLD_KNOCK / base) * (c / 100)\n",
    "    local keep = 1\n", 1)],
  "a compacted seedbed trips no easier"),
 ("M08-scale-marker-inverted", EF,
  [('if type(cs) ~= "table" or type(cs.getFieldWater) ~= "function" then return nil end',
    'if type(cs) ~= "table" or type(cs.getFieldWater) == "function" then return nil end', 1)],
  "the mm scale read as the old one and the old one as mm"),
 ("M09-failed-read-falls-to-old-scale", EF,
  [("    return EstablishmentFailure.MM_FIELD_CAPACITY_DEFAULT\nend\n", "    return nil\nend\n", 1)],
  "a getFieldWater that raises or answers nothing falls back to the old thresholds"),
 ("M10-field-capacity-unvalidated", EF,
  [("if type(f) == \"number\" and f > 0 and f < 1 then return f end",
    "if f ~= nil then return f end", 1)],
  "a bad published field capacity (0, 1, 1.5, NaN, a string) is used as is"),
 ("M11-field-capacity-upper-bound-open", EF,
  [("if type(f) == \"number\" and f > 0 and f < 1 then return f end",
    "if type(f) == \"number\" and f > 0 and f <= 1 then return f end", 1)],
  "a published field capacity of 1 is accepted: no water space above it"),
 ("M12-default-field-capacity-wrong", EF,
  [("EstablishmentFailure.MM_FIELD_CAPACITY_DEFAULT = 0.8\n", "EstablishmentFailure.MM_FIELD_CAPACITY_DEFAULT = 0.5\n", 1)],
  "the fallback field capacity is not SCS's 0.8"),
 ("M13-severity-on-the-whole-value", EF,
  [("    return fc + excess * self:severity() >= threshold\n",
    "    return moisture * self:severity() >= threshold\n", 1)],
  "the severity dial multiplies the whole value, so a dial above 1 trips a seedbed at field capacity"),
 ("M14-field-path-old-threshold", EF,
  [("        local threshold = self:effectiveThreshold(field, nil, fc)\n",
    "        local threshold = self:effectiveThreshold(field)\n", 1)],
  "the field path keeps the old trip point"),
 ("M15-cell-path-old-threshold", EF,
  [("                local threshold = self:effectiveThreshold(field, comp, fc)\n",
    "                local threshold = self:effectiveThreshold(field, comp)\n", 1)],
  "the per-cell path keeps the old trip point"),
 ("M16-cell-path-old-comparison", EF,
  [("                if self:_waterlogged(moisture, threshold, fc) then\n",
    "                if moisture * self:severity() >= threshold then\n", 1)],
  "the per-cell path compares with the old rule"),
 ("M17-trip-share-doubled", EF,
  [("EstablishmentFailure.MM_TRIP_SHARE = 0.25\n", "EstablishmentFailure.MM_TRIP_SHARE = 0.5\n", 1)],
  "a plain seedbed trips at 0.90, not today's 0.85"),
 ("M18-trip-share-zero", EF,
  [("EstablishmentFailure.MM_TRIP_SHARE = 0.25\n", "EstablishmentFailure.MM_TRIP_SHARE = 0\n", 1)],
  "the trip point is field capacity itself"),
 ("M19-published-fc-ignored", EF,
  [("        if type(f) == \"number\" and f > 0 and f < 1 then return f end\n",
    "        if type(f) == \"number\" and f > 0 and f < 1 then return 0.8 end\n", 1)],
  "SCS's published field capacity is not read"),
 ("M20-comparison-offset-early", EF,
  [("    return fc + excess * self:severity() >= threshold\n",
    "    return fc + excess * self:severity() >= threshold - 0.05\n", 1)],
  "the mm comparison trips 0.05 early"),
 ("M21-dispatch-ignores-fc", EF,
  [("    if fc ~= nil then return self:_mmThreshold(field, compaction, fc) end\n", "", 1)],
  "effectiveThreshold never takes the mm path"),
 ("M22-fc-lower-bound-open", EF,
  [("if type(f) == \"number\" and f > 0 and f < 1 then return f end",
    "if type(f) == \"number\" and f >= 0 and f < 1 then return f end", 1)],
  "a published field capacity of 0 is accepted"),
 ("M23-no-manager-type-guard", EF,
  [('if type(cs) ~= "table" or type(cs.getFieldWater) ~= "function" then return nil end',
    'if type(cs.getFieldWater) ~= "function" then return nil end', 1)],
  "a non-table moisture source raises instead of reading as no scale"),
 ("M24-no-pcall-on-getfieldwater", EF,
  [("    local ok, w = pcall(cs.getFieldWater, cs, fieldId)\n", "    local ok, w = true, cs.getFieldWater(cs, fieldId)\n", 1)],
  "a raising getFieldWater breaks the daily check"),
 ("M25-severity-below-one-whole-value", EF,
  [("    local excess = moisture - fc\n    if excess < 0 then excess = 0 end\n    return fc + excess * self:severity() >= threshold\n",
    "    return moisture * self:severity() >= threshold\n", 1)],
  "the dial multiplies the whole value on the mm scale (also hits severity 0.5 rows)"),
]

def sha(b): return hashlib.sha256(b).hexdigest()


def run_suite():
    r = subprocess.run(["node", "run-tests.mjs", "--loads", "src/EstablishmentFailure.lua"], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: (re.sub(r"\x1b\[[0-9;]*m", "", l).strip()
                       .encode("ascii", "replace").decode("ascii"))
    fails = [strip(l) for l in out.splitlines() if "FAIL" in l and "assertions passed" not in l]
    crashes = [strip(l) for l in out.splitlines() if "Lua error while loading/running" in l]
    return r.returncode, fails, crashes


only = sys.argv[1:]
rc, fails, crashes = run_suite()
if rc != 0:
    print("BASELINE IS NOT GREEN; fix that before trusting any mutation result.")
    for l in fails[:10]:
        print("   " + l)
    sys.exit(2)
print("baseline green")

killed, crashkills, survived, badedit = [], [], [], []

for mid, rel, edits, why in MUTATIONS:
    if only and not any(mid.startswith(o) for o in only):
        continue
    path = p(rel)
    with open(path, "rb") as f:
        original = f.read()
    crlf = b"\r\n" in original
    enc = lambda s: (s.replace("\n", "\r\n") if crlf else s).encode("utf-8")

    ok, mutated = True, original
    for old, new, want in edits:
        ob, nb = enc(old), enc(new)
        n = mutated.count(ob)
        if n != want:
            badedit.append((mid, "anchor matched %dx, expected %d" % (n, want)))
            print("  !! %s: ANCHOR MISMATCH (%d != %d), mutation NOT applied" % (mid, n, want))
            ok = False
            break
        mutated = mutated.replace(ob, nb, want)
    if not ok:
        continue

    with open(path, "wb") as f:
        f.write(mutated)
    with open(path, "rb") as f:
        landed = f.read()
    if landed == original or landed != mutated:
        with open(path, "wb") as f:
            f.write(original)
        badedit.append((mid, "edit did not land"))
        print("  !! %s: EDIT DID NOT LAND" % mid)
        continue

    try:
        rc, fails, crashes = run_suite()
    finally:
        with open(path, "wb") as f:
            f.write(original)
    with open(path, "rb") as f:
        if sha(f.read()) != sha(original):
            print("  !! %s: RESTORE FAILED, stopping" % mid)
            sys.exit(3)

    named = [l for l in fails if l.startswith("FAIL ")]
    if rc != 0:
        killed.append(mid)
        tag = "KILLED  "
        if crashes and not named:
            crashkills.append(mid)
            tag = "KILLED* "
    else:
        survived.append((mid, why))
        tag = "SURVIVED"
    print("  %s %s  [%s]" % (tag, mid, rel))
    print("        (%s)" % why)
    for l in named[:4]:
        print("        " + l[:170])
    for l in crashes[:2]:
        print("        CRASH " + l[:170])

print("\n==== MUTATION RESULT ====")
print("killed   %d (of which %d only by a Lua error, marked KILLED*)" % (len(killed), len(crashkills)))
print("survived %d" % len(survived))
for mid, why in survived:
    print("   SURVIVED %s: %s" % (mid, why))
print("bad edit %d" % len(badedit))
for mid, why in badedit:
    print("   BAD EDIT %s: %s" % (mid, why))
print("all files restored byte-identical (hash-checked per mutation)")
sys.exit(1 if (survived or badedit or crashkills) else 0)
