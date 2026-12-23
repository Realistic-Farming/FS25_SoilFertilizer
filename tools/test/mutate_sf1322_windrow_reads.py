# SF #1322 (part 2) mutation battery: the observer's per-type presence probe and the cell reads that use it
# (GroundNativeObserver.typesPresent, readCell's `present` argument, prepare and complete). Does the bar
# (SF-1322-windrow_reads_spec_test.lua, with the earlier SF-1322-tedder_bare_pickup bar and the carrier bars that
# reach the observer) catch the wrong versions? Tier 2 (the record feeds the saved ground condition): 15 mutations.
#
# Each mutation changes one clause and must be KILLED by a named row. For each: assert the edit LANDED (exact
# occurrence count), run, record KILLED/SURVIVED with the rows, restore byte for byte and PROVE the restore with a
# hash. "DID NOT APPLY" never counts as a kill.
#
# Usage (from the repo root): python3 tools/test/mutate_sf1322_windrow_reads.py [id-prefix ...]   (--full: whole suite)
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

OBS = "src/ground/GroundNativeObserver.lua"
MUTATIONS = [
 ("W1-probe-answers-nothing", OBS,
  [("    if type(read) ~= \"function\" or type(geometry) ~= \"table\" or type(typeIndices) ~= \"table\" then return nil end\n",
    "    if true then return nil end\n", 1)],
  "the type probe is gone: every type is read on every cell again"),
 ("W2-every-type-counts-as-present", OBS,
  [("            if litres > 0 then present[ft] = true end\n", "            present[ft] = true\n", 1)],
  "a type with no litres in reach is read anyway"),
 ("W3-no-type-counts-as-present", OBS,
  [("            if litres > 0 then present[ft] = true end\n", "", 1)],
  "another type lying in reach is taken for absent and recorded as zero"),
 ("W4-present-test-inverted-in-readCell", OBS,
  [("        if present ~= nil and not present[ft] then\n", "        if present ~= nil and present[ft] then\n", 1)],
  "the types that are there are skipped and the others read"),
 ("W5-absent-type-left-out-of-the-record", OBS,
  [("            levels[ft] = 0\n        else\n            O.stats.occupancyReads", "        else\n            O.stats.occupancyReads", 1)],
  "an absent type has no entry in the cell record"),
 ("W6-empty-cells-skipped-after-a-drop-too", OBS,
  [("            if rec.pickup and present ~= nil and cell.before ~= nil and cell.beforeAny == false then", "            if present ~= nil and cell.before ~= nil and cell.beforeAny == false then", 1)],
  "a drop onto an empty cell is recorded as nothing landed"),
 ("W7-dropped-type-not-read-after-a-drop", OBS,
  [("                if type(fillTypeIndex) == \"number\" then rec.presentAfter[fillTypeIndex] = true end\n", "", 1)],
  "after a drop of a type that was not there, that type is not read"),
 ("W8-any-material-threshold-raised", OBS,
  [("for _, litres in pairs(cell.before) do if litres > 0 then any = true; break end end", "for _, litres in pairs(cell.before) do if litres > 1e9 then any = true; break end end", 1)],
  "a cell holding material is taken for empty after the pickup"),
 ("W9-empty-cell-whole-sum-wrong", OBS,
  [("                cell.after, cell.afterWhole = levels, 0\n", "                cell.after, cell.afterWhole = levels, 1\n", 1)],
  "an emptied cell's whole sum is not zero"),
 ("W10-drop-does-not-probe", OBS,
  [("    if probedNonEmpty or not rec.pickup then\n", "    if probedNonEmpty then\n", 1)],
  "a drop reads every type on every cell, as before"),
 ("W11-failed-type-probe-counts-as-absent", OBS,
  [("            if not ok or not finite(litres) or litres < 0 then return nil end\n            if litres > 0 then present[ft] = true end", "            if ok and finite(litres) and litres > 0 then present[ft] = true end", 1)],
  "a type probe that raises is taken for 'nothing there'"),
 ("W12-probe-area-is-the-line-start-only", OBS,
  [("    local x0, z0, x1, z1, x2, z2 = O.pickupProbeArea(geometry.grainMetres, sx, sz, ex, ez, reach)\n    if x0 == nil then return nil end\n    local present = {}",
    "    local x0, z0, x1, z1, x2, z2 = O.pickupProbeArea(geometry.grainMetres, sx, sz, sx, sz, 0)\n    if x0 == nil then return nil end\n    local present = {}", 1)],
  "the type probe looks at the start of the line only"),
 ("W13-only-the-picked-type-is-ever-present", OBS,
  [("            if litres > 0 then present[ft] = true end\n", "            if litres > 0 and ft == knownPresent then present[ft] = true end\n", 1)],
  "a drop never finds the other types, a pickup never finds a neighbouring type"),
 ("W14-after-uses-before-set-for-a-drop", OBS,
  [("        local present = rec.presentAfter\n", "        local present = rec.present\n", 1)],
  "after a drop the dropped type is read only if it was already there"),
 ("W15-before-any-flag-never-set", OBS,
  [("            cell.beforeAny = any\n", "            cell.beforeAny = false\n", 1)],
  "every cell is taken for empty after the pickup"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
FULL = "--full" in sys.argv
only = [a for a in sys.argv[1:] if not a.startswith("--")]

def run_suite():
    cmd = ["node", "run-tests.mjs"] + ([] if FULL else ["--loads", "src/ground/GroundNativeObserver.lua"])
    r = subprocess.run(cmd, cwd=os.path.join(ROOT, "tools", "test"), capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: re.sub(r"\x1b\[[0-9;]*m", "", l).strip().encode("ascii", "replace").decode("ascii")
    lines = [strip(l) for l in out.splitlines()]
    fails = [l for l in lines if l.startswith("FAIL ") or ("FAIL" in l and "assertions passed" not in l)]
    return r.returncode, fails, lines

rc, fails, lines = run_suite()
# the four files that cannot load under --loads are red on the base too (too many local variables); compare by rows
baseline_fail = set(l for l in fails)
print("baseline: %d failing line(s) before any mutation" % len(baseline_fail))
killed, survived, badedit = [], [], []
for mid, rel, edits, why in MUTATIONS:
    if only and not any(mid.startswith(o) for o in only):
        continue
    path = p(rel)
    original = open(path, "rb").read()
    # The anchors are written with LF; a CRLF checkout needs the same bytes it holds.
    crlf = b"\r\n" in original
    enc = lambda s: (s.replace("\n", "\r\n") if crlf else s).encode("utf-8")
    ok, mutated = True, original
    for old, new, want in edits:
        n = mutated.count(enc(old))
        if n != want:
            badedit.append((mid, "anchor matched %dx, expected %d" % (n, want))); print("  !! %s: ANCHOR MISMATCH (%d != %d)" % (mid, n, want)); ok = False; break
        mutated = mutated.replace(enc(old), enc(new), want)
    if not ok: continue
    open(path, "wb").write(mutated)
    if open(path, "rb").read() != mutated or mutated == original:
        open(path, "wb").write(original); badedit.append((mid, "edit did not land")); print("  !! %s: EDIT DID NOT LAND" % mid); continue
    try:
        rc2, fails2, lines2 = run_suite()
    finally:
        open(path, "wb").write(original)
    if sha(open(path, "rb").read()) != sha(original):
        print("  !! %s: RESTORE FAILED" % mid); sys.exit(3)
    new_fails = [l for l in fails2 if l not in baseline_fail]
    if new_fails:
        killed.append(mid); tag = "KILLED  "
    else:
        survived.append((mid, why)); tag = "SURVIVED"
    print("  %s %s" % (tag, mid)); print("        (%s)" % why)
    for l in new_fails[:4]: print("        " + l[:170])
print("\n==== MUTATION RESULT ====")
print("killed   %d\nsurvived %d\nbad edit %d" % (len(killed), len(survived), len(badedit)))
for mid, why in survived: print("--- SURVIVED %s: %s" % (mid, why))
for mid, msg in badedit: print("--- BAD EDIT %s: %s" % (mid, msg))
print("all files restored byte-identical (hash-checked per mutation)")
sys.exit(1 if (survived or badedit) else 0)
