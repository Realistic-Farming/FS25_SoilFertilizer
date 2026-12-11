# Battery for SF-d8-own_file_sidecars_test.lua: the own-file fallback of the walked mask, the
# compost batches and the Water Record. For each mutation: assert the anchor applies exactly once,
# run the tests that reach the files, record KILLED/SURVIVED, restore byte for byte and prove it
# with a hash. RUN IT ALONE: it edits production files in place.
# Usage: python3 tools/test/mutate_d8_own_file_sidecars.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CM = "src/CompostManager.lua"
BR = "src/integrations/SoilMaterialDownBridge.lua"
CO = "src/integrations/MaterialDownCodec.lua"
SM = "src/SoilFertilityManager.lua"

CSAVE = "function CompostManager:saveFallback()\n    if CompostManager.ledgerActive or not self:_isServer() then return false end"
CLOAD = "function CompostManager:loadFallback()\n    if CompostManager.ledgerActive or not self:_isServer() then return false end"
WSAVE = "function SoilMaterialDownBridge.saveWaterFallback(materialWetness)\n    if materialWetness == nil or SoilMaterialDownBridge.waterLedgerActive or g_server == nil then return false end"
WLOAD = "function SoilMaterialDownBridge.loadWaterFallback(materialWetness)\n    if materialWetness == nil or SoilMaterialDownBridge.waterLedgerActive or g_server == nil then return false end"

M = [
 ("M1-save-scouting-uncalled", SM, [("        SoilScoutingBridge.saveFallback(self.soilSystem.spatialScouting)\n", "", 1)], "the career save never writes the mask"),
 ("M2-save-water-uncalled", SM, [("        SoilMaterialDownBridge.saveWaterFallback(self.soilSystem.materialWetness)\n", "", 1)], "the career save never writes the water book"),
 ("M3-save-compost-uncalled", SM, [("        g_CompostManager:saveFallback()\n", "", 1)], "the career save never writes the compost"),
 ("M4-compost-save-ignores-ledger", CM, [(CSAVE, CSAVE.replace("CompostManager.ledgerActive or ", ""), 1)], "compost writes with the ledger active"),
 ("M5-compost-load-ignores-ledger", CM, [(CLOAD, CLOAD.replace("CompostManager.ledgerActive or ", ""), 1)], "compost reads with the ledger active"),
 ("M6-compost-save-client", CM, [(CSAVE, CSAVE.replace(" or not self:_isServer()", ""), 1)], "a client writes the compost file"),
 ("M7-compost-load-client", CM, [(CLOAD, CLOAD.replace(" or not self:_isServer()", ""), 1)], "a client reads the compost file"),
 ("M8-compost-wrong-file", CM, [('return mi.savegameDirectory .. "/" .. CompostManager.SAVE_FILE', 'return mi.savegameDirectory .. "/compost.xml"', 1)], "compost file under another name"),
 ("M9-compost-load-drops-data", CM, [("    self:deserialize(data)\n    return true\n", "    return true\n", 1)], "compost load drops the data"),
 ("M10-compost-missing-warns", CM, [('if why ~= "MISSING" then SoilLogger.warning("[Compost] own-file load failed', 'if true then SoilLogger.warning("[Compost] own-file load failed', 1)], "a new save warns about a missing compost file"),
 ("M11-compost-bad-silent", CM, [('        if why ~= "MISSING" then SoilLogger.warning("[Compost] own-file load failed: %s", tostring(why)) end\n', "", 1)], "a bad compost file is silent"),
 ("M12-water-save-ignores-ledger", BR, [(WSAVE, WSAVE.replace("SoilMaterialDownBridge.waterLedgerActive or ", ""), 1)], "water book writes with the ledger active"),
 ("M13-water-load-ignores-ledger", BR, [(WLOAD, WLOAD.replace("SoilMaterialDownBridge.waterLedgerActive or ", ""), 1)], "water book reads with the ledger active"),
 ("M14-water-save-client", BR, [(WSAVE, WSAVE.replace(" or g_server == nil", ""), 1)], "a client writes the water book"),
 ("M15-water-load-client", BR, [(WLOAD, WLOAD.replace(" or g_server == nil", ""), 1)], "a client reads the water book"),
 ("M16-water-wrong-root", BR, [('MaterialDownCodec.saveFile(path, "waterBook"', 'MaterialDownCodec.saveFile(path, "waterbook"', 1)], "save and load disagree on the root"),
 ("M17-water-load-drops-data", BR, [("    return materialWetness:deserialize(data)\nend\n", "    return true\nend\n", 1)], "water load drops the data"),
 ("M18-codec-save-zero-handle", CO, [('    if handle == nil or handle == 0 then return false, "CREATE_FAILED" end', '    if handle == nil then return false, "CREATE_FAILED" end', 1)], "a failed create (0) is not refused"),
 ("M19-codec-load-zero-handle", CO, [('    if handle == nil or handle == 0 then return nil, "LOAD_FAILED" end', '    if handle == nil then return nil, "LOAD_FAILED" end', 1)], "a failed load (0) is not refused"),
 ("M20-codec-no-save", CO, [("        saveXMLFile(handle)\n        return true", "        return true", 1)], "the file is never saved"),
 ("M21-codec-missing-file-opens", CO, [('    if not fileExists(path) then return nil, "MISSING" end\n', "", 1)], "a missing file is opened"),
 ("M22-codec-no-schema", CO, [('        setXMLInt(handle, root .. "#schema", 1)\n', "", 1)], "no schema attribute"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", "src/CompostManager.lua"], cwd=ROOT, capture_output=True, text=True)
    out = r.stdout + r.stderr
    return r.returncode, [l.strip() for l in out.splitlines() if "FAIL" in l and "assertions" not in l][:3]

want = sys.argv[1:]
killed = total = 0
rc, _ = run()
assert rc == 0, "baseline is not green"
for mid, F, edits, why in M:
    if want and not any(mid.startswith(w) for w in want): continue
    path = os.path.join(ROOT, F)
    orig = open(path, "rb").read()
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
