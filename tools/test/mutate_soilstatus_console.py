# soilStatus console command battery. Bar: tools/test/lua/sf_soilstatus_console_test.lua
# (plus sf1177_frozen_ground_test.lua, which runs soilStatus from main.lua's text).
# Each mutation: anchor must occur exactly once, run the tests that load the file,
# record KILLED/SURVIVED, restore byte-for-byte and prove it with a hash.
# RUN IT ALONE: it edits production files in place.
# Usage: python3 tools/test/mutate_soilstatus_console.py
import hashlib, os, subprocess, sys
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
MAIN, GUI = "src/main.lua", "src/settings/SoilSettingsGUI.lua"
REG = 'addConsoleCommand("soilStatus", "Show mod status (mode, role, enabled, settings, ground)", "consoleCommandStatus", self)'
M = [
 ("M1 registration removed", GUI, "    " + REG + "\n", ""),
 ("M2 registered under the wrong name", GUI, REG, REG.replace('"soilStatus"', '"SoilStatus"', 1)),
 ("M3 registered to the wrong method", GUI, REG, REG.replace('"consoleCommandStatus"', '"consoleCommandShowSettings"')),
 ("M4 command prints but returns nothing", GUI, "    if text == nil then return \"Soil & Fertilizer Mod not initialized\" end\n    return text\n", "    if text == nil then return \"Soil & Fertilizer Mod not initialized\" end\n    print(text)\n"),
 ("M5 uninitialised answer lost", GUI, 'if text == nil then return "Soil & Fertilizer Mod not initialized" end', 'if text == nil then return "" end'),
 ("M6 command is server-only", GUI, "    local text = soilStatusText and soilStatusText()\n", "    if g_server == nil then return \"Only on the server\" end\n    local text = soilStatusText and soilStatusText()\n"),
 ("M7 command writes a setting (not read-only)", GUI, "    local text = soilStatusText and soilStatusText()\n", "    if g_SoilFertilityManager and g_SoilFertilityManager.settings then g_SoilFertilityManager.settings.debugMode = true end\n    local text = soilStatusText and soilStatusText()\n"),
 ("M8 ground line dropped from the report", MAIN, '"Ground: %s\\n" ..\n', ""),
 ("M9 role forced to Server", MAIN, 'isServer and "Server" or (isClient and "Client" or "Unknown")', '"Server"'),
 ("M10 soilStatus() no longer prints the shared text", MAIN, 'print(soilStatusText() or "Soil & Fertilizer Mod not initialized")', 'print("Soil & Fertilizer Mod not initialized")'),
 ("M11 enabled flag hardcoded", MAIN, "tostring(s.enabled),\n            pfStatus", "tostring(true),\n            pfStatus"),
 ("M12 help text omits soilStatus", GUI, '    print("soilStatus - Show mod status (mode, role, enabled, settings, ground)")\n', ""),
 ("M13 text builder raises when manager has no soil system", MAIN, 'local groundStatus = fgState ~= nil and fgState:statusText(isServer) or "unknown"', 'local groundStatus = g_SoilFertilityManager.soilSystem.frozenGround:statusText(isServer)'),
]
def h(path): return hashlib.sha256(open(os.path.join(ROOT, path), "rb").read()).hexdigest()
def run():
    r = subprocess.run(["node", "tools/test/run-tests.mjs", "--loads", MAIN, "--loads", GUI], cwd=ROOT, capture_output=True, text=True)
    return r.returncode, [l.strip() for l in r.stdout.splitlines() if l.strip().startswith("✗")]
rc, _ = run()
print("baseline rc", rc)
if rc != 0: sys.exit("baseline not green")
bad = 0
for name, path, a, b in M:
    full = os.path.join(ROOT, path)
    raw = open(full, "rb").read(); before = hashlib.sha256(raw).hexdigest()
    txt = raw.decode("utf-8")
    if txt.count(a) != 1:
        print(f"{name}: ANCHOR count {txt.count(a)} (must be 1)"); bad += 1; continue
    open(full, "wb").write(txt.replace(a, b, 1).encode("utf-8"))
    try: rc, fails = run()
    finally: open(full, "wb").write(raw)
    assert h(path) == before, "restore failed"
    ok = rc != 0
    bad += 0 if ok else 1
    print(f"{name}: {'KILLED' if ok else 'SURVIVED'} by {', '.join(fails)[:120]}")
print(f"{len(M)-bad}/{len(M)} killed")
sys.exit(1 if bad else 0)
