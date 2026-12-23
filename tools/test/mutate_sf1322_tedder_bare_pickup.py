# SF #1322 mutation battery: the observer's empty-pickup probe (GroundNativeObserver.pickupFindsNothing and
# pickupProbeArea). Does the bar (SF-1322-tedder_bare_pickup_spec_test.lua) catch the wrong versions?
#
# Each mutation changes one clause and must be KILLED by a named row of the bar. For each: assert the edit LANDED
# (exact occurrence count), run, record KILLED/SURVIVED with the rows, restore byte for byte and PROVE the restore
# with a hash. "DID NOT APPLY" never counts as a kill.
#
# Not run, and why:
# - The empty record's table shapes ({} for cells, typeIndices, windrowSet) against nil or a nil record: with no
#   cells every handler reads "no cell changed" either way, and the only difference is the primitives counter that
#   feeds the once-per-session FIRST PASS log line. Equivalent for the data, not a behaviour a player sees.
#
# Usage (from the repo root): python3 tools/test/mutate_sf1322_tedder_bare_pickup.py [id-prefix ...]
#   Default scope is the bar's file only (--loads on the observer selects the ground family's files; the rows
#   named are the bar's). Pass --full to run the whole suite for each mutation.
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

OBS = "src/ground/GroundNativeObserver.lua"
MUTATIONS = [
 ("M1-probe-never-empty", OBS,
  [("    return ok and finite(litres) and litres == 0\n", "    return false\n", 1)],
  "the fix is gone: every pickup reads every cell"),
 ("M2-probe-reads-another-type", OBS,
  [("local ok, litres = pcall(read, fillTypeIndex, x0, z0, x1, z1, x2, z2)", "local ok, litres = pcall(read, 0, x0, z0, x1, z1, x2, z2)", 1)],
  "the probe asks about a type nobody lays down: always empty, the condition stops moving"),
 ("M3-empty-when-material-present", OBS,
  [("    return ok and finite(litres) and litres == 0\n", "    return ok and finite(litres) and litres >= 0\n", 1)],
  "any readable answer counts as empty"),
 ("M4-rectangle-without-the-cell-reach", OBS,
  [("local ext = reach + grain * 2.4144", "local ext = reach", 1)],
  "the rectangle misses the outer cells' far corners"),
 ("M5-rectangle-without-the-pickup-reach", OBS,
  [("local ext = reach + grain * 2.4144", "local ext = grain * 2.4144", 1)],
  "the rectangle ignores the pickup's own reach"),
 ("M6-rectangle-ignores-the-line-direction", OBS,
  [("    if len > 1e-9 then ux, uz = dx / len, dz / len end\n", "", 1)],
  "every line is treated as running east"),
 ("M7-rectangle-without-the-line-length", OBS,
  [("local sideN, sideU = 2 * ext, len + 2 * ext", "local sideN, sideU = 2 * ext, 2 * ext", 1)],
  "the rectangle covers only the start of the line"),
 ("M8-probe-also-on-drops", OBS,
  [("local probedEmpty = rec.pickup and O.pickupFindsNothing(", "local probedEmpty = O.pickupFindsNothing(", 1)],
  "a drop of a type that is not lying there yet is skipped as if empty"),
 ("M9-unreadable-probe-counts-as-empty", OBS,
  [("    return ok and finite(litres) and litres == 0\n", "    return (not ok) or (finite(litres) and litres == 0)\n", 1)],
  "a probe that raises skips the cells"),
 ("M10-degenerate-probe-area", OBS,
  [("    return x0, z0, x0 + nx * sideN, z0 + nz * sideN, x0 + ux * sideU, z0 + uz * sideU\n", "    return x0, z0, x0, z0, x0, z0\n", 1)],
  "the area read has no extent"),
 ("M11-negative-reach-accepted", OBS,
  [("if not (finite(grain) and finite(sx) and finite(sz) and finite(ex) and finite(ez) and finite(reach)) or reach < 0 then",
    "if not (finite(grain) and finite(sx) and finite(sz) and finite(ex) and finite(ez) and finite(reach)) then", 1)],
  "a negative reach shrinks the rectangle"),
 ("M12-nonfinite-line-accepted", OBS,
  [("if not (finite(grain) and finite(sx) and finite(sz) and finite(ex) and finite(ez) and finite(reach)) or reach < 0 then\n        return nil",
    "if false then\n        return nil", 1)],
  "a non-finite line is read as an area"),
 ("M13-empty-skips-the-envelope-check", OBS,
  [(" and type(O.envelopeCells(frame.geometry, sx, sz, ex, ez, reach, O.MAX_CELLS, true)) == \"number\" then", " then", 1)],
  "an envelope over the cap or off the map is skipped as empty instead of marked unavailable"),
 ("M14-envelope-check-without-the-cap", OBS,
  [("O.envelopeCells(frame.geometry, sx, sz, ex, ez, reach, O.MAX_CELLS, true)", "O.envelopeCells(frame.geometry, sx, sz, ex, ez, reach, nil, true)", 1)],
  "the check lets an envelope over the cap through"),
 ("M15-cap-boundary-off-by-one", OBS,
  [("                if count >= limit then return nil, \"ENVELOPE_UNBOUNDED\" end\n                count = count + 1", "                if count > limit then return nil, \"ENVELOPE_UNBOUNDED\" end\n                count = count + 1", 1)],
  "an envelope one cell over the cap is counted as readable"),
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
