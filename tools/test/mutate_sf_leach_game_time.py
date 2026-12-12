#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Rain and irrigation leaching on game time: does the bar catch the wrong fixes?

Each mutant is a plausible wrong version and must send a bar in BARS RED.
The list with ids is below; --list prints them.

Each mutant breaks one line of the change. The bar drives the real onEnvironmentUpdate.
No mutant drops a NaN check: NaN fails every comparison, so the range checks refuse it.

Selection: run-tests.mjs --loads src/SoilFertilitySystem.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_leach_game_time.py   (--list prints the ids; --only M1,M3 runs some)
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
BARS = ['sf_leach_game_time_test.lua', 'sf_leach_month_length_test.lua']
SELECT = ['--loads', 'src/SoilFertilitySystem.lua']
FILES = {
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'rain gets the raw dt again', 'SFS',
     [('self:applyRainEffects(leachMs, rainScale)', 'self:applyRainEffects(dt, rainScale)', 1)]),
    ('M2', 'factor multiplies by the reference', 'SFS',
     [('speed = ts / SoilConstants.RAIN.LEACH_REFERENCE_SPEED', 'speed = ts * SoilConstants.RAIN.LEACH_REFERENCE_SPEED', 1)]),
    ('M3', 'unknown scale gives 0', 'SFS',
     [('local speed = 1.0\n', 'local speed = 0\n', 1)]),
    ('M9', 'irrigation amount from real ms', 'SFS',
     [('self._irrigLeachAccumLeachMs = (self._irrigLeachAccumLeachMs or 0) + leachMs', 'self._irrigLeachAccumLeachMs = (self._irrigLeachAccumLeachMs or 0) + dt', 1)]),
    ('M10', 'no game-hour trigger', 'SFS',
     [('or self._irrigLeachAccumGameMs >= rain.IRRIGATION_LEACH_MAX_GAME_MS', '', 1)]),
    ('M11', 'game-hour trigger counts leach ms', 'SFS',
     [('+ dt * (ts or 0)', '+ leachMs', 1)]),
    ('M12', 'nil scale in the irrigation game-hour sum', 'SFS',
     [('dt * (ts or 0)', 'dt * ts', 1)]),
    ('M13', 'no 30-real-second limit', 'SFS',
     [('if self._irrigLeachAccumMs >= rain.IRRIGATION_LEACH_INTERVAL_MS\n', 'if false\n', 1)]),
    ('M14', 'rain does not reset the leach window', 'SFS',
     [('            self._irrigLeachAccumMs = 0\n            self._irrigLeachAccumLeachMs = 0\n            self._irrigLeachAccumGameMs = 0\n        elseif', '            self._irrigLeachAccumMs = 0\n        elseif', 1)]),
    ('M15', 'no missionInfo fallback', 'SFS',
     [('        ts = mission.missionInfo.timeScale\n', '        ts = nil\n', 1)]),
    ('M16', 'missionInfo wins over the effective scale', 'SFS',
     [('    if not (type(ts) == "number" and ts >= 0 and ts < math.huge)\n       and mission.missionInfo ~= nil then', '    if mission.missionInfo ~= nil and mission.missionInfo.timeScale ~= nil then', 1)]),
    ('M17', 'reference speed 15', 'CONST',
     [('LEACH_REFERENCE_SPEED      = 30,', 'LEACH_REFERENCE_SPEED      = 15,', 1)]),
    ('M19', 'infinite scale accepted', 'SFS',
     [('if type(ts) == "number" and ts >= 0 and ts < math.huge then return ts end', 'if type(ts) == "number" and ts >= 0 then return ts end', 1)]),
    ('M20', 'negative scale accepted', 'SFS',
     [('if type(ts) == "number" and ts >= 0 and ts < math.huge then return ts end', 'if type(ts) == "number" and ts < math.huge then return ts end', 1)]),
    ('M21', 'throwing getEffectiveTimeScale not caught', 'SFS',
     [('local ok, v = pcall(mission.getEffectiveTimeScale, mission)', 'local ok, v = true, mission:getEffectiveTimeScale()', 1)]),
    ('M22', 'no pause guard', 'SFS',
     [('    if mission.paused == true then return 0 end\n', '', 1)]),
    ('M4', 'month factor dropped', 'SFS',
     [('return speed * self:_leachMonthFactor(), ts', 'return speed, ts', 1)]),
    ('M5', 'month factor on short months too', 'SFS',
     [('and dpm > full and dpm < math.huge', 'and dpm > 0 and dpm < math.huge', 1)]),
    ('M6', 'month factor inverted', 'SFS',
     [('return full / dpm', 'return dpm / full', 1)]),
    ('M7', 'infinite month length accepted', 'SFS',
     [('and dpm > full and dpm < math.huge', 'and dpm > full', 1)]),
    ('M8', 'month length not type checked', 'SFS',
     [('type(dpm) == "number" and dpm > full', 'dpm ~= nil and dpm > full', 1)]),
    ('M18', 'month limit 28', 'CONST',
     [('LEACH_FULL_DAYS_PER_MONTH  = 15,', 'LEACH_FULL_DAYS_PER_MONTH  = 28,', 1)]),
    ('M23', 'game-hour trigger counts game time with the month factor', 'SFS',
     [('+ dt * (ts or 0)', '+ leachMs * 30', 1)]),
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
    """(passed, failed, crashed, tail) over all bars. A Lua error on a bar line is a crash."""
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = re.sub(r"\x1b\[[0-9;]*m", "", (proc.stdout or "") + (proc.stderr or ""))
    passed, failed, crashed, lines = 0, 0, False, []
    for bar in BARS:
        m = re.search(re.escape(bar) + r"([^\n(]*)\((\d+) passed, (\d+) failed", out)
        if not m:
            return None, None, False, out.strip()[-600:]
        crashed = crashed or "error" in m.group(1).lower()
        passed += int(m.group(2))
        failed += int(m.group(3))
        lines.append(m.group(0))
    return passed, failed, crashed, "; ".join(lines)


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
