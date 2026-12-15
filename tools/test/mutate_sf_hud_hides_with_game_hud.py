#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Soil Monitor, rate panel, work trails and minimap fallback dots hide with the game HUD: does the bar catch the wrong fixes?

17 mutants, each a plausible wrong version, and each must send SF-hud_hides_with_game_hud_test.lua RED:

  M1  monitor guard removed                             monitor and rate panel stay with the HUD hidden
  M2  monitor guard inverted                            draws only with the HUD hidden
  M3  monitor guard reads hud.visible (no such field)   always hidden
  M4  monitor guard reads hud.isHidden (no such field)  never hides
  M5  monitor guard also in edit mode                   edit mode hides with the HUD
  M6  monitor guard hides only the rate panel           the monitor stays
  M7  monitor guard hides only the monitor              the rate panel stays
  M8  monitor guard without the nil check               early load with no hud table errors
  M9  minimap guard removed                             dots drawn on the hidden minimap
  M10  minimap guard inverted                           dots only with the HUD hidden
  M11  minimap guard reads the gui instead of the HUD   the HUD state is not read
  M12  minimap guard reads hud.visible                  nil: dots never drawn
  M13  rate strip guard removed in drawCabTools         the strip stays with the HUD hidden
  M14  rate strip guard loses the edit mode exception   edit mode cannot place the strip
  M15  rate strip guard inverted                        the strip only with the HUD hidden
  M16  spray trail drawn above the guard                trail dots stay with the HUD hidden
  M17  all trails drawn above the guard                 trail dots stay with the HUD hidden

M1 to M8 break the monitor guard; M9 to M12 break the minimap guard; M13 to M15 break
the rate strip guard of drawCabTools (MasterHUD hide-all); M16 and M17 draw the work
trails before the guard.

Selection: run-tests.mjs --loads src/ui/SoilMapOverlay.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_hud_hides_with_game_hud.py   (--list prints the ids; --only M1,M3 runs some)
"""
import hashlib
import io
import os
import re
import shutil
import subprocess
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
BAR = 'SF-hud_hides_with_game_hud_test.lua'
SELECT = ['--loads', 'src/ui/SoilMapOverlay.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "HUD": os.path.join(ROOT, *['src', 'ui', 'SoilHUD.lua']),
    "MAP": os.path.join(ROOT, *['src', 'ui', 'SoilMapOverlay.lua']),
    "BRIDGE": os.path.join(ROOT, *['src', 'integrations', 'SoilMasterHUDBridge.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'monitor guard removed', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '', 1)]),
    ('M2', 'monitor guard inverted', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and g_currentMission.hud:getIsVisible() then return end\n', 1)]),
    ('M3', 'monitor guard reads hud.visible (no such field)', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '        if g_currentMission.hud and not g_currentMission.hud.visible then return end\n', 1)]),
    ('M4', 'monitor guard reads hud.isHidden (no such field)', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '        if g_currentMission.hud and g_currentMission.hud.isHidden then return end\n', 1)]),
    ('M5', 'monitor guard also in edit mode', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '', 1), ('    if not self.visible and not self.editMode then return end\n', '    if not self.visible and not self.editMode then return end\n    if g_currentMission and g_currentMission.hud and not g_currentMission.hud:getIsVisible() then return end\n', 1)]),
    ('M6', 'monitor guard hides only the rate panel', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '', 1), ('    self:drawPanel()\n\n    self:drawSprayerRatePanel()\n', '    self:drawPanel()\n\n    if g_currentMission.hud:getIsVisible() then self:drawSprayerRatePanel() end\n', 1)]),
    ('M7', 'monitor guard hides only the monitor', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '', 1), ('    self:drawPanel()\n\n    self:drawSprayerRatePanel()\n', '    if g_currentMission.hud:getIsVisible() then self:drawPanel() end\n\n    self:drawSprayerRatePanel()\n', 1)]),
    ('M8', 'monitor guard without the nil check', 'HUD',
     [('        if g_currentMission.hud and type(g_currentMission.hud.getIsVisible) == "function"\n            and not g_currentMission.hud:getIsVisible() then return end\n', '        if not g_currentMission.hud:getIsVisible() then return end\n', 1)]),
    ('M9', 'minimap guard removed', 'MAP',
     [('    if hud ~= nil and type(hud.getIsVisible) == "function" and not hud:getIsVisible() then return end\n', '', 1)]),
    ('M10', 'minimap guard inverted', 'MAP',
     [('    if hud ~= nil and type(hud.getIsVisible) == "function" and not hud:getIsVisible() then return end\n', '    if hud ~= nil and type(hud.getIsVisible) == "function" and hud:getIsVisible() then return end\n', 1)]),
    ('M11', 'minimap guard reads the gui instead of the HUD', 'MAP',
     [('    if hud ~= nil and type(hud.getIsVisible) == "function" and not hud:getIsVisible() then return end\n', '    if hud ~= nil and g_gui:getIsDialogVisible() then return end\n', 1)]),
    ('M12', 'minimap guard reads hud.visible', 'MAP',
     [('    if hud ~= nil and type(hud.getIsVisible) == "function" and not hud:getIsVisible() then return end\n', '    if hud ~= nil and not hud.visible then return end\n', 1)]),
    ('M13', 'rate strip guard removed in drawCabTools', 'BRIDGE',
     [('        and (not gameHudHidden or sfm.soilHUD.editMode) then\n', '        then\n', 1)]),
    ('M14', 'rate strip guard loses the edit mode exception', 'BRIDGE',
     [('        and (not gameHudHidden or sfm.soilHUD.editMode) then\n', '        and not gameHudHidden then\n', 1)]),
    ('M15', 'rate strip guard inverted', 'BRIDGE',
     [('        and (not gameHudHidden or sfm.soilHUD.editMode) then\n', '        and (gameHudHidden or sfm.soilHUD.editMode) then\n', 1)]),
    ('M16', 'spray trail drawn above the guard', 'HUD',
     [('    if not self.editMode then\n        -- The monitor, its rate panel and the work trails follow the base-game HUD', '    if self.settings.showWorkTrail then self:drawSprayTrail() end\n    if not self.editMode then\n        -- The monitor, its rate panel and the work trails follow the base-game HUD', 1)]),
    ('M17', 'all trails drawn above the guard', 'HUD',
     [('    if not self.editMode then\n        -- The monitor, its rate panel and the work trails follow the base-game HUD', '    if self.settings.showWorkTrail then\n        self:drawSprayTrail()\n        self:drawHarvestTrail()\n        self:drawTillageTrail()\n    end\n    if not self.editMode then\n        -- The monitor, its rate panel and the work trails follow the base-game HUD', 1)]),
]


def read(path):
    with io.open(path, "r", encoding="utf-8", newline="") as fh:
        return fh.read()


def write(path, s):
    with io.open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(s)


def digest(path):
    return hashlib.sha256(read(path).encode("utf-8")).hexdigest()[:12]


def run_bar():
    """(passed, failed, crashed, tail). A Lua error on the bar line is a crash."""
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = re.sub(r"\x1b\[[0-9;]*m", "", (proc.stdout or "") + (proc.stderr or ""))
    m = BAR_RE.search(out)
    if not m:
        return None, None, False, out.strip()[-600:]
    crashed = "error" in m.group(1).lower()
    return int(m.group(2)), int(m.group(3)), crashed, m.group(0)


def apply(src, edits):
    for needle, repl, count in edits:
        n = src.count(needle)
        if n != count:
            crlf = needle.replace("\n", "\r\n")
            if src.count(crlf) != count:
                return None, "needle found %d time(s), expected %d: %r" % (n, count, needle[:60])
            needle, repl = crlf, repl.replace("\n", "\r\n")
        src = src.replace(needle, repl, count)
    return src, ""


def main(argv):
    if "--list" in argv:
        print(" ".join(m[0] for m in MUTATIONS))
        return 0
    only = None
    if "--only" in argv:
        only = set(argv[argv.index("--only") + 1].split(","))
        unknown = only - {m[0] for m in MUTATIONS}
        if unknown:
            print("ABORT: unknown mutant id(s): %s" % ", ".join(sorted(unknown)))
            return 1
    files = sorted(set(FILES.values()))
    stale = [f + ".bak" for f in files if os.path.exists(f + ".bak")]
    if stale:
        print("ABORT: a stale backup exists (an earlier run was killed mid-mutant): %s\n"
              "Restore the source from it (or from git) and delete it first." % ", ".join(stale))
        return 1
    base = {f: digest(f) for f in files}
    p, f, crashed, tail = run_bar()
    if p is None or crashed or f != 0 or p == 0:
        print("ABORT: the bar is not green before mutating.\n" + tail)
        return 1
    print("baseline        : %d passed, %d failed\n" % (p, f))

    killed, survived, unapplied = 0, [], []
    for mid, name, key, edits in MUTATIONS:
        if only is not None and mid not in only:
            continue
        label = "%s %s" % (mid, name)
        path = FILES[key]
        base_src = read(path)
        mutated, why = apply(base_src, edits)
        if mutated is None or mutated == base_src:
            unapplied.append(label)
            print("  %-48s MUTATION DID NOT APPLY (%s)" % (label, why or "no change"))
            continue
        shutil.copyfile(path, path + ".bak")
        try:
            write(path, mutated)
            mp, mf, mcrash, mtail = run_bar()
        finally:
            shutil.copyfile(path + ".bak", path)
            os.remove(path + ".bak")
        if mf is None:
            print("  %-48s DID NOT RUN\n%s" % (label, mtail))
            survived.append(label)
        elif mcrash:
            killed += 1
            print("  %-48s KILLED (the bar crashed: %s)" % (label, mtail))
        elif mf > 0:
            killed += 1
            print("  %-48s KILLED (%d red)" % (label, mf))
        else:
            survived.append(label)
            print("  %-48s SURVIVED" % label)

    if any(digest(f) != base[f] for f in files):
        print("\nRESULT: restore FAILED, a file is not byte-identical.")
        return 1
    p2, f2, c2, _ = run_bar()
    print("\nafter restore   : %d passed, %d failed (sources byte-identical)" % (p2, f2))
    if c2 or f2 != 0 or p2 != p:
        print("RESULT: the bar is not green again after restore.")
        return 1
    if unapplied or survived:
        print("RESULT: %d killed, %d SURVIVED, %d unapplied.%s%s" % (
            killed, len(survived), len(unapplied),
            (" Survived: " + "; ".join(survived) + ".") if survived else "",
            (" Not applied (a red result would be unattributable): " + "; ".join(unapplied) + ".") if unapplied else ""))
        return 1
    print("RESULT: %d killed, 0 survived, 0 unapplied." % killed)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
