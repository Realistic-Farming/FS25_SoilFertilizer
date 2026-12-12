#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SoilEnable mid-session HUD init: does the new bar catch plausible wrong versions?

Each mutant is one plausible wrong edit of src/SoilFertilityManager.lua. Each must be
applied (the anchor must occur exactly once), must send the bar red, and the file must
come back byte-identical. A mutation that does not apply aborts the run: a no-op edit and
an unpinned rule look the same from outside.

The bar alone is run through a temporary copy of run-tests.mjs that selects one file
(deleted afterwards), so the battery does not rerun the whole suite per mutant.

Run from tools/test:  python3 mutate_sf_hud_init_on_enable.py
"""
import hashlib
import io
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
MGR = os.path.join(ROOT, "src", "SoilFertilityManager.lua")
BAR = "SF-hud_init_on_enable_test.lua"
RUNNER = os.path.join(HERE, "_only_hud_init_runner.mjs")
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")


def read(p):
    with io.open(p, "r", encoding="utf-8", newline="") as fh:
        return fh.read()


def write(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as fh:
        fh.write(s)


def digest(p):
    return hashlib.sha256(read(p).encode("utf-8")).hexdigest()[:12]


def make_runner():
    src = read(os.path.join(HERE, "run-tests.mjs"))
    needle = 'const allTestFiles = readdirSync(LUA_DIR).filter((f) => f.endsWith("_test.lua")).sort();'
    assert src.count(needle) == 1, "run-tests.mjs changed: fix make_runner"
    write(RUNNER, src.replace(needle, needle[:-1] + '.filter((f) => f === "%s");' % BAR))


def run_bar():
    proc = subprocess.run(["node", os.path.basename(RUNNER)], cwd=HERE,
                          capture_output=True, text=True)
    out = (proc.stdout or "") + (proc.stderr or "")
    m = BAR_RE.search(out)
    if not m:
        return None, None, out.strip()[-600:]
    return int(m.group(1)), int(m.group(2)), ""


def sub(old, new):
    def f(src):
        if src.count(old) != 1:
            return None
        return src.replace(old, new, 1)
    return f


ACT = "    -- Idempotent, and it never raises (each part is guarded inside).\n    self:initGuiParts()\n"
MUTANTS = [
    ("M1 activateSoilSystem does not run the init pass (the bug)",
     sub(ACT, "")),
    ("M2 the once-per-manager guard is removed",
     sub("    if self._guiPartsInitialized then return end\n", "")),
    ("M3 the once flag is set false, never latches",
     sub("    self._guiPartsInitialized = true\n", "    self._guiPartsInitialized = false\n")),
    ("M4 onMissionLoaded no longer runs the init pass",
     sub("    if not self.settings.enabled then return end\n    self:initGuiParts()\n",
         "    if not self.settings.enabled then return end\n")),
    ("M5 onMissionLoaded runs the pass even with the mod off",
     sub("    if not self.settings.enabled then return end\n    self:initGuiParts()\n",
         "    self:initGuiParts()\n")),
    ("M6 activateSoilSystem runs the pass only without a server",
     sub(ACT, "    if g_server == nil then self:initGuiParts() end\n")),
    ("M7 the last panel is dropped from the init order",
     sub('"variableRatePanel", "smartSensorPanel", "sprayerInfoPanel", "harvesterPanel",',
         '"variableRatePanel", "smartSensorPanel", "sprayerInfoPanel",')),
    ("M8 the monitor is dropped from the init order",
     sub('"soilHUD", "settingsPanel",', '"settingsPanel",')),
    ("M9 a part that raises is not guarded",
     sub("local ok, err = pcall(part.initialize, part)",
         "local ok, err = true, part:initialize()")),
    ("M10 a failed non-menu panel is no longer retired",
     sub("                self:_retireGuiPart(key)\n", "")),
    ("M11 every failed part is retired, menu panels too",
     sub("            elseif not ok and SoilFertilityManager.GUI_RETRY_ON_OPEN[key] then",
         "            elseif not ok and false then")),
    ("M12 the pass runs before the sim pcall and only when the sim failed",
     sub(ACT, "    if not ok then self:initGuiParts() end\n")),
    ("M13 the flag is set only when the monitor initialized",
     sub("    self._guiPartsInitialized = true\n",
         "    self._guiPartsInitialized = self.soilHUD ~= nil and self.soilHUD.initialized == true\n")),
]


def main():
    make_runner()
    try:
        base_src, base = read(MGR), digest(MGR)
        p, f, tail = run_bar()
        if p is None or f != 0 or p == 0:
            print("ABORT: the bar is not green before mutating.\n" + tail)
            return 1
        print("baseline        : %d passed, %d failed\n" % (p, f))
        killed, survived, unapplied = 0, [], []
        for name, fn in MUTANTS:
            new = fn(base_src)
            if new is None or new == base_src:
                unapplied.append(name)
                print("  %-66s MUTATION DID NOT APPLY" % name)
                continue
            try:
                write(MGR, new)
                mp, mf, mtail = run_bar()
            finally:
                write(MGR, base_src)
            if mf is None:
                survived.append(name)
                print("  %-66s DID NOT RUN\n%s" % (name, mtail))
            elif mf > 0:
                killed += 1
                print("  %-66s KILLED (%d red)" % (name, mf))
            else:
                survived.append(name)
                print("  %-66s SURVIVED" % name)
        if base != digest(MGR):
            print("\nRESULT: restore FAILED.")
            return 1
        p2, f2, _ = run_bar()
        print("\nafter restore   : %d passed, %d failed (source byte-identical)" % (p2, f2))
        if f2 != 0 or p2 != p or unapplied or survived:
            print("RESULT: not clean. unapplied=%s survived=%s" % (unapplied, survived))
            return 1
        print("RESULT: %d killed, 0 survived, 0 unapplied." % killed)
        return 0
    finally:
        if os.path.exists(RUNNER):
            os.remove(RUNNER)


if __name__ == "__main__":
    sys.exit(main())
