#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The rain leach runs about once a second: does the bar catch the wrong versions?

Each mutant is a plausible wrong version and must send a bar in BARS RED.
Selection: run-tests.mjs --loads src/SoilFertilitySystem.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.
Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor.

Run from tools/test:  python3 mutate_sf_perf_rain_leach_batch.py   (--list prints the ids; --only M1,M3 runs some)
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
BARS = ['sf_perf_rain_leach_batch_test.lua', 'sf_leach_game_time_test.lua']
SELECT = ['--loads', 'src/SoilFertilitySystem.lua']
FILES = {
    'SFS': os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    'CONST': os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'window never fires on time', 'SFS',
     [('self._rainLeachAccumMs >= rainCfg.RAIN_LEACH_INTERVAL_MS', 'self._rainLeachAccumMs >= 1e12', 1)]),
    ('M2', 'pass every frame again', 'SFS',
     [('self._rainLeachAccumMs >= rainCfg.RAIN_LEACH_INTERVAL_MS', 'self._rainLeachAccumMs >= 0', 1)]),
    ('M3', 'no pass when the rain ends', 'SFS',
     [('if not raining and (self._rainLeachAccumMs or 0) > 0 then self:_flushRainLeach() end', '', 1)]),
    ('M4', 'mean rain scale lost (always 1)', 'SFS',
     [('self:applyRainEffects(leachMs, scaled / leachMs)', 'self:applyRainEffects(leachMs, 1)', 1)]),
    ('M5', 'mean weighted by real ms, not leach time', 'SFS',
     [('(self._rainLeachAccumScaled or 0) + leachMs * rainScale', '(self._rainLeachAccumScaled or 0) + dt * rainScale', 1)]),
    ('M6', 'flush leaves the leach sum (double count)', 'SFS',
     [('    self._rainLeachAccumLeachMs = 0\n    self._rainLeachAccumScaled = 0\n', '    self._rainLeachAccumScaled = 0\n', 1)]),
    ('M7', 'leach sum counts real ms', 'SFS',
     [('(self._rainLeachAccumLeachMs or 0) + leachMs', '(self._rainLeachAccumLeachMs or 0) + dt', 1)]),
    ('M8', 'no game-hour pass (sleep)', 'SFS',
     [('\n               or self._rainLeachAccumGameMs >= rainCfg.IRRIGATION_LEACH_MAX_GAME_MS then', '\n               then', 1)]),
    ('M9', 'game-hour sum counts leach ms', 'SFS',
     [('(self._rainLeachAccumGameMs or 0) + dt * (ts or 0)', '(self._rainLeachAccumGameMs or 0) + leachMs', 1)]),
    ('M10', 'flush never applies', 'SFS',
     [('    if leachMs > 0 then\n        local current', '    if false then\n        local current', 1)]),
    ('M11', 'flush leaves the real-ms window open', 'SFS',
     [('function SoilFertilitySystem:_flushRainLeach()\n    local leachMs = self._rainLeachAccumLeachMs or 0\n    local scaled = self._rainLeachAccumScaled or 0\n    self._rainLeachAccumMs = 0\n', 'function SoilFertilitySystem:_flushRainLeach()\n    local leachMs = self._rainLeachAccumLeachMs or 0\n    local scaled = self._rainLeachAccumScaled or 0\n', 1)]),
    ('M12', 'window fires one frame late (> not >=)', 'SFS',
     [('self._rainLeachAccumMs >= rainCfg.RAIN_LEACH_INTERVAL_MS', 'self._rainLeachAccumMs > rainCfg.RAIN_LEACH_INTERVAL_MS', 1)]),
    ('M13', 'interval 5 s', 'CONST',
     [('RAIN_LEACH_INTERVAL_MS = 1000,', 'RAIN_LEACH_INTERVAL_MS = 5000,', 1)]),
    ('M14', 'rain ends: stale window kept (flush only when raining)', 'SFS',
     [('if not raining and (self._rainLeachAccumMs or 0) > 0 then', 'if false and (self._rainLeachAccumMs or 0) > 0 then', 1)]),
    ('M15', 'no flush before the daily pass', 'SFS',
     [('        if (self._rainLeachAccumMs or 0) > 0 then self:_flushRainLeach() end\n        self:updateDailySoil(elapsed)', '        self:updateDailySoil(elapsed)', 1)]),
    ('M16', 'a rule change does not close the window', 'SFS',
     [('and self._rainLeachAccumFilled ~= (self._rainWasFilled == true) then', 'and false then', 1)]),
    ('M17', 'rainEffects off keeps the window', 'SFS',
     [('        self._rainLeachAccumMs = 0\n        self._rainLeachAccumLeachMs = 0\n        self._rainLeachAccumScaled = 0\n        self._rainLeachAccumGameMs = 0\n        self._rainLeachAccumFilled = nil\n    end\nend', '    end\nend', 1)]),
    ('M18', 'the window is applied under the current rule', 'SFS',
     [('if filled ~= nil then self._rainWasFilled = filled end', '', 1)]),
    ('M19', 'the rule flag is not restored', 'SFS',
     [('        self._rainWasFilled = current\n', '', 1)]),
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
    proc = subprocess.run(["node", os.environ.get("MUTATE_RUNNER", "run-tests.mjs")] + ([] if os.environ.get("MUTATE_RUNNER") else SELECT), cwd=HERE, capture_output=True, text=True)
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
