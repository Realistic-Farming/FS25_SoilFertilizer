# SoilFertilizer mutation battery: the scouting fallback's XML handle calls
# (src/integrations/SoilScoutingBridge.lua saveFallback / loadFallback).
# Bench: tools/test/lua/SF-scouting_fallback_xml_handle_test.lua.
# Each mutant must be KILLED by an assertion; a Lua error alone is not a kill.
# Anchors must match exactly once (--check).
# Usage: python3 tools/test/mutate_scouting_fallback_xml.py [--check | <id prefix>]
import os, subprocess, sys
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
F = os.path.join(ROOT, "src/integrations/SoilScoutingBridge.lua")
M = [
 ("M01 cell index never advances on save", "                    i = i + 1\n                end", "                end"),
 ("M02 load stops at the first skipped row", "                masks[farmId] = farm\n            end\n        end\n        local data", "                masks[farmId] = farm\n            else break end\n        end\n        local data"),
 ("M03 farm id defaults to 1", 'local farmId  = getXMLInt(xmlFile, key .. "#farmId")', 'local farmId  = getXMLInt(xmlFile, key .. "#farmId") or 1'),
 ("M04 drop the empty-key guard", 'and type(cellKey) == "string" and cellKey ~= "" then', 'and type(cellKey) == "string" then'),
 ("M05 truth read as int", 'truth = getXMLFloat(xmlFile, key .. "#truth") or 0', 'truth = getXMLInt(xmlFile, key .. "#truth") or 0'),
 ("M06 x and z swapped on load", 'x     = getXMLFloat(xmlFile, key .. "#x") or 0,\n                    z     = getXMLFloat(xmlFile, key .. "#z") or 0,', 'x     = getXMLFloat(xmlFile, key .. "#z") or 0,\n                    z     = getXMLFloat(xmlFile, key .. "#x") or 0,'),
 ("M07 day not saved", 'setXMLInt(xmlFile, key .. "#day", e.day or 0)', 'setXMLInt(xmlFile, key .. "#day", 0)'),
 ("M08 age limit not saved", 'setXMLInt(xmlFile, "spatialScouting#ageLimitDays", state.ageLimitDays or SpatialScouting.AGE_DAYS)', 'setXMLInt(xmlFile, "spatialScouting#ageLimitDays", SpatialScouting.AGE_DAYS)'),
 ("M09 save handle leaked (no delete)", "    if xmlFile ~= nil then delete(xmlFile) end\n    if not ok then\n        SoilLogger.warning(\"[SpatialScouting] fallback save failed", "    if not ok then\n        SoilLogger.warning(\"[SpatialScouting] fallback save failed"),
 ("M10 load handle leaked (no delete)", "    if xmlFile ~= nil then delete(xmlFile) end\n    if not ok then\n        SoilLogger.warning(\"[SpatialScouting] fallback load failed", "    if not ok then\n        SoilLogger.warning(\"[SpatialScouting] fallback load failed"),
 ("M11 saveXMLFile skipped", "        saveXMLFile(xmlFile)\n", ""),
 ("M12 load handle 0 not guarded", 'xmlFile = loadXMLFile("sfSpatialScouting", path)\n        if xmlFile == nil or xmlFile == 0 then xmlFile = nil; return end', 'xmlFile = loadXMLFile("sfSpatialScouting", path)'),
 ("M13 ledger guard dropped on save", "if spatialScouting == nil or SoilScoutingBridge.ledgerActive then return end\n    if g_server == nil then return end\n    local path = xmlPath()\n    if path == nil or createXMLFile", "if spatialScouting == nil then return end\n    if g_server == nil then return end\n    local path = xmlPath()\n    if path == nil or createXMLFile"),
 ("M14 server guard dropped on load", "if g_server == nil then return end\n    local path = xmlPath()\n    if path == nil or loadXMLFile", "local path = xmlPath()\n    if path == nil or loadXMLFile"),
 ("M15 farm id key written as field id", 'setXMLInt(xmlFile, key .. "#farmId", farmId)', 'setXMLInt(xmlFile, key .. "#farmId", fieldId)'),
 ("M16 cell key not saved", 'setXMLString(xmlFile, key .. "#key", cellKey)', 'setXMLString(xmlFile, key .. "#key", "k")'),
]
def run():
    try:
        r = subprocess.run(["node", "run-tests.mjs", "--loads", "src/integrations/SoilScoutingBridge.lua"], cwd=os.path.join(ROOT, "tools/test"), capture_output=True, text=True, timeout=90)
    except subprocess.TimeoutExpired:
        return 2, "TIMEOUT"
    return r.returncode, r.stdout + r.stderr
src = open(F, encoding="utf-8").read()
arg = sys.argv[1] if len(sys.argv) > 1 else ""
if arg == "--check":
    bad = [n for n, a, b in M if src.count(a) != 1]
    print("anchors not once:", bad or "none"); sys.exit(1 if bad else 0)
killed = weak = surv = 0
for n, a, b in M:
    if arg and not n.startswith(arg): continue
    if src.count(a) != 1: print("ANCHOR", n, src.count(a)); surv += 1; continue
    open(F, "w", encoding="utf-8").write(src.replace(a, b))
    try: code, out = run()
    finally: open(F, "w", encoding="utf-8").write(src)
    fails = [l for l in out.splitlines() if "FAIL " in l and "::" in l and "raised" not in l]
    if code == 0: print("SURVIVED", n); surv += 1
    elif out == "TIMEOUT": print("KILLED* (hang)", n); weak += 1
    elif not fails: print("KILLED* (error only)", n); weak += 1
    else: print("KILLED", n, "-", fails[0].strip()[:70]); killed += 1
print(f"killed {killed} weak {weak} survived {surv}")
