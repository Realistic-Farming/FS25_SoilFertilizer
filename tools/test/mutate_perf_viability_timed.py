# Mutation battery for the ViabilityMask timed daily pass (perf: wall-clock budget, columnar regions,
# integer keys, box prefilter, commit in units). Rows live in
# tools/test/lua/SF-perf-viability_timed_pass_test.lua (plus the older ViabilityMask benches).
# Each mutant runs the tests that can reach src/ViabilityMask.lua (run-tests.mjs --loads). The edit is proved to
# land (exact occurrence count) and the restore is proved by a hash. KILLED* = killed only by a Lua error.
#
# NOT COVERED OFFLINE: the one-line driver call in src/SoilFertilityManager.lua (the manager is not loadable in
# the bench); the in-game A/B covers it.
#
# Usage (repo root):  python3 tools/test/mutate_perf_viability_timed.py <id> | --check | --baseline | --list
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
VM = os.path.join(ROOT, "src/ViabilityMask.lua")

MUTATIONS = [
 ("M01-box-exclusive-no-pad", [("x >= box[1] and x <= box[2] and z >= box[3] and z <= box[4]", "x > box[1] and x < box[2] and z > box[3] and z < box[4]", 1),
   ("return { minX - 1e-5, maxX + 1e-5, minZ - 1e-5, maxZ + 1e-5 }", "return { minX, maxX, minZ, maxZ }", 1)],
  "the prefilter drops squares whose centre lies exactly on the box edge (P3)"),
 ("M02-box-no-degenerate-guard", [("if dx * dx + dz * dz < 1e-6 then return false end", "if dx * dx + dz * dz < 0 then return false end", 1)],
  "a polygon with a repeated vertex is boxed, so it no longer accepts every point (P1)"),
 ("M03-excellent-before-blocked", [("if bn == B_BLOCKED or bc == B_BLOCKED then code = 1\n                elseif bn == B_EXCELLENT or bc == B_EXCELLENT then code = 3",
   "if bn == B_EXCELLENT or bc == B_EXCELLENT then code = 3\n                elseif bn == B_BLOCKED or bc == B_BLOCKED then code = 1", 1)], "excellent wins over blocked (G)"),
 ("M04-highest-owner", [("if prior == nil or st.farmlandId < prior then owners[key] = st.farmlandId end", "if prior == nil or st.farmlandId > prior then owners[key] = st.farmlandId end", 1)],
  "the highest farmland id owns a shared square (G)"),
 ("M05-key-decode-offset", [("local gz = ((k + 524288) % 1048576) - 524288", "local gz = k % 1048576", 1)], "the integer key decodes to the wrong square (K1, G)"),
 ("M06-no-sort", [("        table.sort(job.keys)\n", "", 1)], "the plan keys stay unsorted (G)"),
 ("M07-writable-inverted", [("local writable = (ownerFarmlandId == farmlandId)\n        local fp = tostring(fpList", "local writable = (ownerFarmlandId ~= farmlandId)\n        local fp = tostring(fpList", 1)], "the plan hash mixes the wrong writable flag (G)"),
 ("M08-area-rounding", [("local areaMilli = math.floor((data.area or 0) * 1000 + 0.5)", "local areaMilli = math.floor((data.area or 0) * 1000)", 1)], "the area mixed into the hash is truncated (G grain 0.7)"),
 ("M09-no-deadline", [("    until not running or now() >= deadline", "    until not running", 1)], "the timed call never stops for the clock: one call runs the whole pass (W1, W3)"),
 ("M10-commit-in-one-unit", [("ViabilityMask.PASS_UNIT_KEYS       = 256", "ViabilityMask.PASS_UNIT_KEYS       = math.huge", 1)], "the commit is one unit again (W2)"),
 ("M11-no-cancel", [("if data.token ~= nil and (data.token.farmlandRevision ~= token.farmlandRevision\n        or data.token.unscopedRevision ~= token.unscopedRevision) then\n        return nil\n    end",
   "if false then\n        return nil\n    end", 1)], "a write during the pass no longer cancels the commit (C1)"),
 ("M12-unknown-as-normal", [("        else                                    unknown   = unknown   + a end\n    end\n    if total <= 0 then return nil end\n    return {\n        blockedFrac = blocked / total",
   "        else                                    normal    = normal    + a end\n    end\n    if total <= 0 then return nil end\n    return {\n        blockedFrac = blocked / total", 1)], "unknown area is counted as normal (G)"),
 ("M13-nil-needs-both", [("if bn ~= nil or bc ~= nil then", "if bn ~= nil and bc ~= nil then", 1)], "a square with one unreadable layer becomes unknown (G)"),
 ("M14-key-base", [("local key = gx * 1048576 + gz        -- squareKey, inlined", "local key = gx * 1048575 + gz", 1)], "the owner map uses a different key than the plan lookup (G)"),
 ("M15-poly-index", [("gxs[n], gzs[n], polys[n], bands[n] = gx, gz, fpIndex[srcFp], code", "gxs[n], gzs[n], polys[n], bands[n] = gx, gz, 1, code", 1)], "every square names the first polygon (G)"),
 ("M17-no-recheck-at-publish", [("    if live == nil or live.farmlandRevision ~= token.farmlandRevision\n        or live.unscopedRevision ~= token.unscopedRevision then\n        return false\n    end\n    if job.data.fingerprint",
   "    if job.data.fingerprint", 1)], "a write during the commit job no longer cancels the publish (C2)"),
 ("M18-no-unit-cap", [("units >= ViabilityMask.PASS_MAX_UNITS_PER_CALL", "false", 1)], "a stopped clock runs the whole pass in one call (W5)"),
 ("M16-owner-unit-zero", [("ViabilityMask.PASS_UNIT_OWNERS     = 512", "ViabilityMask.PASS_UNIT_OWNERS     = 0", 1)], "the ownership digest never advances: the pass hangs (all G)"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", "src/ViabilityMask.lua"], cwd=ROOT, capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    return r.returncode, out

def apply(src, edits):
    for old, new, n in edits:
        if src.count(old) != n: return None, old
        src = src.replace(old, new)
    return src, None

def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else "--list"
    orig = open(VM, "rb").read(); text = orig.decode()
    if arg == "--list":
        for m in MUTATIONS: print(m[0], "-", m[2]); return 0
    if arg == "--check":
        bad = 0
        for m in MUTATIONS:
            _, miss = apply(text, m[1])
            if miss is not None: print("ANCHOR MISS", m[0], repr(miss[:50])); bad += 1
        print("anchors ok" if not bad else "anchors BAD"); return 1 if bad else 0
    if arg == "--baseline":
        rc, out = run(); print(out[-400:]); return rc
    ms = [m for m in MUTATIONS if m[0].startswith(arg)]
    if len(ms) != 1: print("need exactly one match"); return 2
    m = ms[0]
    mutated, miss = apply(text, m[1])
    if mutated is None: print("ANCHOR MISS", repr(miss)); return 2
    try:
        open(VM, "w").write(mutated)
        try: rc, out = run()
        except subprocess.TimeoutExpired: rc, out = 1, "TIMEOUT (hang)"
    finally:
        open(VM, "wb").write(orig)
    assert sha(open(VM, "rb").read()) == sha(orig), "restore failed"
    fails = [l.strip() for l in out.splitlines() if "FAIL" in l or "TIMEOUT" in l]
    errs = [l for l in out.splitlines() if "Lua error" in l]
    status = "SURVIVED" if rc == 0 else ("KILLED*" if errs and not any(l.startswith("FAIL") for l in fails) else "KILLED")
    print(m[0], status, "-", m[2]); [print("   ", f[:150]) for f in fails[:3]]
    return 0
sys.exit(main())
