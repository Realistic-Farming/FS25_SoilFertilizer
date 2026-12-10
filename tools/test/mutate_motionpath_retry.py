# Battery for SF-motionpath_retry_restore_test.lua: the getSharedMotionPathEffect backup retry
# in HookManager:installEffectTypeHook. For each mutation: assert the anchor applies exactly
# once, run the tests that reach the file (run-tests.mjs --loads), record KILLED/SURVIVED,
# restore byte for byte and prove it with a hash. RUN IT ALONE: it edits the file in place.
# Usage: python3 tools/test/mutate_motionpath_retry.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
F = "src/hooks/HookManager.lua"
CUR = 'effectObj[fieldName] = customIdx\n            if not ok then error(retried, 0) end\n            return retried'

M = [
 ("M1-no-pcall", [('local ok, retried = pcall(origGetShared, mgr, effectObj)', 'local ok, retried = true, origGetShared(mgr, effectObj)', 1)], "the retry is called with no pcall"),
 ("M2-restore-only-on-success", [(CUR, 'if ok then effectObj[fieldName] = customIdx end\n            if not ok then error(retried, 0) end\n            return retried', 1)], "the field is restored only when the retry works"),
 ("M3-error-swallowed", [('if not ok then error(retried, 0) end', 'if not ok then return nil end', 1)], "the error is hidden from the caller"),
 ("M4-error-level-1", [('if not ok then error(retried, 0) end', 'if not ok then error(retried, 1) end', 1)], "the error gets a position prefix"),
 ("M5-restore-vanilla", [(CUR, 'effectObj[fieldName] = vanillaIdx\n            if not ok then error(retried, 0) end\n            return retried', 1)], "the field is left on the vanilla index"),
 ("M6-no-restore", [('            effectObj[fieldName] = customIdx\n            if not ok', '            if not ok', 1)], "the write-back is gone"),
 ("M7-result-dropped", [('            return retried\n', '            return nil\n', 1)], "the retry result is thrown away"),
 ("M8-first-hit-retried", [('            if result ~= nil then return result end\n\n            local fieldName', '            local fieldName', 1)], "a found effect is looked up again"),
 ("M9-field-dropped", [(', "currentFillType" }', ' }', 1)], "currentFillType is no longer read"),
 ("M10-any-value-swapped", [('if val ~= nil and remap[val] then', 'if val ~= nil then', 1)], "an unmapped index is swapped"),
 ("M11-wrong-field-written", [('            effectObj[fieldName] = vanillaIdx\n', '            effectObj.fillTypeIndex = vanillaIdx\n', 1)], "the retry writes fillTypeIndex whatever the field"),
 ("M12-cleanup-keeps-wrapper", [('g_motionPathEffectManager.getSharedMotionPathEffect = origGetShared', 'g_motionPathEffectManager.getSharedMotionPathEffect = g_motionPathEffectManager.getSharedMotionPathEffect', 1)], "cleanup leaves the wrapper installed"),
 ("M13-retry-not-remapped", [('local vanillaIdx = remap[customIdx]', 'local vanillaIdx = customIdx', 1)], "the retry is not remapped"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", F], cwd=ROOT, capture_output=True, text=True)
    out = r.stdout + r.stderr
    return r.returncode, [l.strip() for l in out.splitlines() if "FAIL" in l and "assertions" not in l][:3]

path = os.path.join(ROOT, F)
orig = open(path, "rb").read()
want = sys.argv[1:]
killed = total = 0
rc, _ = run()
assert rc == 0, "baseline is not green"
for mid, edits, why in M:
    if want and not any(mid.startswith(w) for w in want): continue
    text = orig.decode("utf-8")
    for a, b, n in edits:
        assert text.count(a) == n, (mid, "anchor count", text.count(a))
        text = text.replace(a, b)
    assert text != orig.decode("utf-8"), (mid, "no change")
    open(path, "wb").write(text.encode("utf-8"))
    try:
        rc, rows = run()
    finally:
        open(path, "wb").write(orig)
    assert sha(open(path, "rb").read()) == sha(orig), "restore hash"
    total += 1
    k = rc != 0
    killed += k
    print(("KILLED  " if k else "SURVIVED"), mid, "-", why, "|", "; ".join(rows)[:120], flush=True)
print("%d/%d killed" % (killed, total))
sys.exit(0 if killed == total else 1)
