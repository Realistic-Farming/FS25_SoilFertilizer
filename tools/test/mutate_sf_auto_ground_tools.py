#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""AUTO does not take a planter or a cultivator (Courseplay stopped them as empty): does the bar catch the wrong fixes?

6 mutants, each a plausible wrong version, and each must send SF-73-target_entry_point_test.lua RED:

  M1  the build before: AUTO takes and refuses them  E15.1 to E15.5
  M2  cultivators forgotten                          E15 cultivator rows
  M3  planters forgotten                             E15 planter rows
  M4  refusal kept, level left above 0 (free paint)  E15.2
  M5  the root vehicle read instead of the tool      E15.1
  M6  excluded only under Courseplay                 E15 helper rows

M1 is the build before. M4 is the wrong fix: keep the AUTO refusal and only stop zeroing
the level.

Selection: run-tests.mjs --loads src/target/TargetApplication.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_auto_ground_tools.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-73-target_entry_point_test.lua'
SELECT = ['--loads', 'src/target/TargetApplication.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "TA": os.path.join(ROOT, *['src', 'target', 'TargetApplication.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the build before: AUTO takes and refuses them', 'TA',
     [('not sprayer.isServer or TA.isGroundTool(sprayer) then return false end\n', 'not sprayer.isServer then return false end\n', 1), ('    if hasHoseContract(sprayer) then', '    if sprayer.spec_cultivator ~= nil then return C.REASON.CULTIVATION_NO_TARGET, C.STATE.INACTIVE end\n    if sprayer.spec_sowingMachine ~= nil then return C.REASON.SOWABILITY_UNKNOWN, C.STATE.UNDETERMINED end\n    if hasHoseContract(sprayer) then', 1)]),
    ('M2', 'cultivators forgotten', 'TA',
     [('    return sprayer.spec_sowingMachine ~= nil or sprayer.spec_cultivator ~= nil\n', '    return sprayer.spec_sowingMachine ~= nil\n', 1)]),
    ('M3', 'planters forgotten', 'TA',
     [('    return sprayer.spec_sowingMachine ~= nil or sprayer.spec_cultivator ~= nil\n', '    return sprayer.spec_cultivator ~= nil\n', 1)]),
    ('M4', 'refusal kept, level left above 0 (free paint)', 'TA',
     [('not sprayer.isServer or TA.isGroundTool(sprayer) then return false end\n', 'not sprayer.isServer then return false end\n', 1), ('    if hasHoseContract(sprayer) then', '    if sprayer.spec_cultivator ~= nil then return C.REASON.CULTIVATION_NO_TARGET, C.STATE.INACTIVE end\n    if sprayer.spec_sowingMachine ~= nil then return C.REASON.SOWABILITY_UNKNOWN, C.STATE.UNDETERMINED end\n    if hasHoseContract(sprayer) then', 1), ('        wap.usagePerMin = 0\n        wap.sprayFillLevel = 0\n    end\n    return true\n', '        wap.usagePerMin = 0\n        if not TA.isGroundTool(sprayer) then wap.sprayFillLevel = 0 end\n    end\n    return true\n', 1)]),
    ('M5', 'the root vehicle read instead of the tool', 'TA',
     [('not sprayer.isServer or TA.isGroundTool(sprayer) then return false end\n', 'not sprayer.isServer or TA.isGroundTool(sprayer.rootVehicle or sprayer) then return false end\n', 1)]),
    ('M6', 'excluded only under Courseplay', 'TA',
     [('not sprayer.isServer or TA.isGroundTool(sprayer) then return false end\n', 'not sprayer.isServer or (TA.isGroundTool(sprayer) and sprayer.rootVehicle.getIsCpActive ~= nil and sprayer.rootVehicle:getIsCpActive()) then return false end\n', 1)]),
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
