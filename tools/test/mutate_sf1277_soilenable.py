#!/usr/bin/env python3
"""SoilEnable no-op (#1277): does SF-1277_soilenable_noop_test.lua catch each plausible wrong fix?

Each mutant is one wrong version of consoleCommandSoilEnable. Each anchor must apply exactly
once (a no-op edit aborts instead of reporting a survivor), the bar must go red, and the file
must come back byte-identical. Run from tools/test:  python3 mutate_sf1277_soilenable.py
"""
import hashlib, io, os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.abspath(os.path.join(HERE, "..", "..", "src", "settings", "SoilSettingsGUI.lua"))
BAR = "SF-1277_soilenable_noop_test.lua"
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

GUARD = 'if mgr.settings.enabled == true and running then'
RUNNING = 'local running = mgr.soilSystem ~= nil and mgr.soilSystem.isInitialized == true\n            and mgr._soilActivated == true'
SHORT = '''        if running then
            return "Soil & Fertilizer Mod enabled"
        end
'''
REQ = '''        requestSettingChange("enabled", true)
        -- SoilDisable only flips'''
MSG = 'return "Soil & Fertilizer Mod is already enabled; nothing reloaded (live soil data kept)"'

FLAG = '        self._soilActivated = true'
MGR = os.path.abspath(os.path.join(HERE, "..", "..", "src", "SoilFertilityManager.lua"))

MUTANTS = [
    ("M1 guard never fires (old behaviour)", GUARD, 'if false then'),
    ("M2 guard ignores whether the system runs", GUARD, 'if mgr.settings.enabled == true then'),
    ("M3 guard ignores the enabled setting", GUARD, 'if running then'),
    ("M4 running ignores isInitialized", RUNNING, 'local running = mgr.soilSystem ~= nil'),
    ("M5 running drops the nil check", RUNNING, 'local running = mgr.soilSystem.isInitialized == true'),
    ("M14 running ignores the activated flag", RUNNING,
     'local running = mgr.soilSystem ~= nil and mgr.soilSystem.isInitialized == true'),
    ("M6 running treats nil isInitialized as running", RUNNING,
     'local running = mgr.soilSystem ~= nil and mgr.soilSystem.isInitialized ~= false\n            and mgr._soilActivated == true'),
    ("M7 disabled-but-initialised path activates again", SHORT, ''),
    ("M8 disabled-but-initialised path never switches on", REQ, '        -- SoilDisable only flips'),
    ("M9 no-op answer is the plain enable message", MSG, 'return "Soil & Fertilizer Mod enabled"'),
    ("M10 no-op still sends the setting change", GUARD + '\n            return', GUARD + '\n            requestSettingChange("enabled", true)\n            return'),
    ("M11 no-op still activates", GUARD + '\n            return',
     GUARD + '\n            mgr:activateSoilSystem()\n            return'),
    ("M12 disabled path always activates", SHORT, SHORT.replace('if running then', 'if running and false then')),
    ("M13 guard reads the wrong setting", GUARD, 'if mgr.settings.debugMode == true and running then'),
    ("M15 activateSoilSystem never records activation", FLAG, '        local _unused = true'),
]


def read(p):
    with io.open(p, "r", encoding="utf-8", newline="") as fh:
        return fh.read()


def write(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as fh:
        fh.write(s)


def run_bar():
    proc = subprocess.run(["node", "run-tests.mjs", "--loads", "src/settings/SoilSettingsGUI.lua", "--loads", "src/SoilFertilityManager.lua"],
                          cwd=HERE, capture_output=True, text=True)
    m = BAR_RE.search((proc.stdout or "") + (proc.stderr or ""))
    return (int(m.group(1)), int(m.group(2))) if m else None


def main():
    orig = read(SRC)
    origm = read(MGR)
    h0 = hashlib.sha256(orig.encode()).hexdigest()
    h1 = hashlib.sha256(origm.encode()).hexdigest()
    base = run_bar()
    print("clean:", base)
    if base is None or base[1] != 0:
        sys.exit("bar is not green on the clean file")
    survivors = 0
    try:
        for name, old, new in MUTANTS:
            path, text = (MGR, origm) if old == FLAG else (SRC, orig)
            if text.count(old) != 1:
                sys.exit("anchor for %s applies %d times" % (name, text.count(old)))
            write(path, text.replace(old, new))
            r = run_bar()
            killed = r is None or r[1] > 0
            print("%-55s %s %s" % (name, "KILLED  " if killed else "SURVIVED", r))
            survivors += 0 if killed else 1
    finally:
        write(SRC, orig)
        write(MGR, origm)
    assert hashlib.sha256(read(SRC).encode()).hexdigest() == h0
    assert hashlib.sha256(read(MGR).encode()).hexdigest() == h1
    print("killed %d/%d" % (len(MUTANTS) - survivors, len(MUTANTS)))
    sys.exit(1 if survivors else 0)


main()
