# Battery for SF-scouting_zero_handle_test.lua: a handle of 0 in SoilScoutingBridge's own-file
# fallback. For each mutation: assert the anchor applies exactly once, run the tests that reach
# the file (run-tests.mjs --loads), record KILLED/SURVIVED, restore byte for byte and prove it
# with a hash. RUN IT ALONE: it edits the production file in place.
# Usage: python3 tools/test/mutate_scouting_zero_handle.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
F = "src/integrations/SoilScoutingBridge.lua"
LOADG = 'if xmlFile == nil or xmlFile == 0 then\n            SoilLogger.warning("[SpatialScouting] fallback load: %s could not be read", path)\n            return\n        end'
SAVEG = 'if xmlFile == nil or xmlFile == 0 then\n            SoilLogger.warning("[SpatialScouting] fallback save: could not create %s", path)\n            return\n        end'

M = [
 ("M1-load-zero-passes", [(LOADG, LOADG.replace(" or xmlFile == 0", ""), 1)], "load: handle 0 is read"),
 ("M2-save-zero-passes", [(SAVEG, SAVEG.replace(" or xmlFile == 0", ""), 1)], "save: handle 0 is written"),
 ("M3-load-nil-passes", [(LOADG, LOADG.replace("xmlFile == nil or ", ""), 1)], "load: nil is read"),
 ("M4-save-nil-passes", [(SAVEG, SAVEG.replace("xmlFile == nil or ", ""), 1)], "save: nil is written"),
 ("M5-load-no-return", [(LOADG, LOADG.replace("            return\n", ""), 1)], "load: warns, then reads 0 anyway"),
 ("M6-save-no-return", [(SAVEG, SAVEG.replace("            return\n", ""), 1)], "save: warns, then writes 0 anyway"),
 ("M7-load-silent", [(LOADG, LOADG.replace('            SoilLogger.warning("[SpatialScouting] fallback load: %s could not be read", path)\n', ""), 1)], "load: no warning on 0"),
 ("M8-save-silent", [(SAVEG, SAVEG.replace('            SoilLogger.warning("[SpatialScouting] fallback save: could not create %s", path)\n', ""), 1)], "save: no warning on 0"),
 ("M9-load-guard-1", [(LOADG, LOADG.replace("xmlFile == 0", "xmlFile == 1"), 1)], "load: wrong sentinel"),
 ("M10-save-guard-1", [(SAVEG, SAVEG.replace("xmlFile == 0", "xmlFile == 1"), 1)], "save: wrong sentinel"),
 ("M11-load-client-opens", [('function SoilScoutingBridge.loadFallback(spatialScouting)\n    if spatialScouting == nil or SoilScoutingBridge.ledgerActive then return end\n    if g_server == nil then return end\n',
    'function SoilScoutingBridge.loadFallback(spatialScouting)\n    if spatialScouting == nil or SoilScoutingBridge.ledgerActive then return end\n', 1)], "load: a client opens the file"),
 ("M12-save-client-creates", [('function SoilScoutingBridge.saveFallback(spatialScouting)\n    if spatialScouting == nil or SoilScoutingBridge.ledgerActive then return end\n    if g_server == nil then return end\n',
    'function SoilScoutingBridge.saveFallback(spatialScouting)\n    if spatialScouting == nil or SoilScoutingBridge.ledgerActive then return end\n', 1)], "save: a client creates the file"),
 ("M13-load-ledger-ignored", [('function SoilScoutingBridge.loadFallback(spatialScouting)\n    if spatialScouting == nil or SoilScoutingBridge.ledgerActive then return end',
    'function SoilScoutingBridge.loadFallback(spatialScouting)\n    if spatialScouting == nil then return end', 1)], "load: runs with the ledger active"),
 ("M14-save-ledger-ignored", [('function SoilScoutingBridge.saveFallback(spatialScouting)\n    if spatialScouting == nil or SoilScoutingBridge.ledgerActive then return end',
    'function SoilScoutingBridge.saveFallback(spatialScouting)\n    if spatialScouting == nil then return end', 1)], "save: runs with the ledger active"),
 ("M15-load-missing-file-opens", [('or loadXMLFile == nil or fileExists == nil or not fileExists(path) then return end',
    'or loadXMLFile == nil or fileExists == nil then return end', 1)], "load: opens a file that is not there"),
 ("M16-load-delete-skipped", [('        delete(xmlFile)\n        local data =', '        local data =', 1)], "load: a good handle is never deleted"),
 ("M17-save-delete-skipped", [('        saveXMLFile(xmlFile)\n        delete(xmlFile)', '        saveXMLFile(xmlFile)', 1)], "save: a good handle is never deleted"),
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
    print(("KILLED  " if k else "SURVIVED"), mid, "-", why, "|", "; ".join(rows)[:120])
print("%d/%d killed" % (killed, total))
sys.exit(0 if killed == total else 1)
