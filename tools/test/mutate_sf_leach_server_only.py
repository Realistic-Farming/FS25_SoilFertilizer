#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Rain and irrigation leaching on the server only: does the bar catch the wrong fixes?

Each mutant is a plausible wrong version of the g_server guard and must send the bar red.
--list prints the ids; --only M1,M3 runs some.

Selection: run-tests.mjs --loads tools/test/lua/sf_leach_server_only_test.lua (only that bar names its own path).
Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A stale .bak next to the source means an earlier run was killed mid-mutant; the script refuses to start.

Run from tools/test:  python3 mutate_sf_leach_server_only.py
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
BARS = ['sf_leach_server_only_test.lua']
SELECT = ['--loads', 'tools/test/lua/sf_leach_server_only_test.lua']
FILES = {
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
GUARD = '    -- leach would change the copy between syncs and drift from the server.\n    if g_server == nil then return end\n'
MUTATIONS = [
    ('M1', 'no guard', 'SFS', [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n', 1)]),
    ('M2', 'guard inverted (returns on the server)', 'SFS', [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_server ~= nil then return end\n', 1)]),
    ('M3', 'guard after the loop (too late)', 'SFS',
     [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n', 1),
      ('    SoilLogger.debug("[PERF-P1] Leach: %d field(s)', '    if g_server == nil then return end\n    SoilLogger.debug("[PERF-P1] Leach: %d field(s)', 1)]),
    ('M4', 'guard only when raining (the irrigation pass leaks)', 'SFS',
     [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_server == nil and (rainScale or 0) > 0 then return end\n', 1)]),
    ('M5', 'guard only when not raining (rain leaks)', 'SFS',
     [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_server == nil and (rainScale or 0) == 0 then return end\n', 1)]),
    ('M6', 'host test by isMultiplayer (single player counted as client)', 'SFS',
     [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_server == nil or not (g_currentMission and g_currentMission.missionDynamicInfo and g_currentMission.missionDynamicInfo.isMultiplayer) then return end\n', 1)]),
    ('M7', 'dedicated server only', 'SFS', [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_dedicatedServer == nil then return end\n', 1)]),
    ('M8', 'guard on the wrong value (false)', 'SFS', [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_server == false then return end\n', 1)]),
    ('M9', 'guard never fires', 'SFS', [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_server == nil and false then return end\n', 1)]),
    ('M10', 'rain scale zeroed on a client (irrigation still leaks)', 'SFS',
     [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if g_server == nil then rainScale = 0 end\n', 1)]),
    ('M11', 'guard stops N only', 'SFS',
     [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n', 1),
      ('field.nitrogen   = math.max(limits.MIN, field.nitrogen   - nLeach)', 'if g_server ~= nil then field.nitrogen = math.max(limits.MIN, field.nitrogen - nLeach) end', 1)]),
    ('M12', 'guard moved to onEnvironmentUpdate rain branch only', 'SFS',
     [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n', 1),
      ('            self:applyRainEffects(leachMs, rainScale)\n', '            if g_server ~= nil then self:applyRainEffects(leachMs, rainScale) end\n', 1)]),
    ('M13', 'guard keyed on the settings table', 'SFS', [(GUARD, '    -- leach would change the copy between syncs and drift from the server.\n    if self.settings.isServer ~= true then return end\n', 1)]),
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
