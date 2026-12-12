#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1196 the crop target table: seven soil targets: does the bar catch the wrong fixes?

14 mutants, each a plausible wrong version, and each must send SF-1196-crop_target_table_test.lua RED:

  M1  potato K opt back to 80                                    R1, A1, G1, F1, H1
  M2  sugar beet N opt back to 65                                R2, A2, G5, F3
  M3  sugar beet P opt back to 55                                R3, A3, G6, F3
  M4  sugar beet K opt back to 85                                R4, A4, G7, F3
  M5  soybean K opt back to 55                                   R5, A5, G2, F2
  M6  peas K opt back to 50                                      R6, A6, G3
  M7  beans K opt back to 50                                     R7, A7, G4
  M8  potato K min back to 60 (above its opt)                    R1.min
  M9  sugar beet N min back to 45                                R2.min
  M10  soybean K min back to 35                                  R5.min
  M11  wheat K opt moved to 45 (a row this PR must not change)   R8, A8
  M12  default K opt moved to 50 (the bare-ground build window)  R8, R9
  M13  the pea alias removed                                     A6, G3 (PEA reads no row)
  M14  the green bean alias points at peas                       A7, G4 (GREENBEAN reads the peas row)

M1 to M7 put one changed target back to its value on development; M8 to M10 put back a
min; M11 and M12 change a row this PR must not change; M13 and M14 break the pea and
green bean alias, so the bar proves that it reads the rows through the real crop-key
resolver. The selection runs every test that loads Constants.lua.

Selection: run-tests.mjs --loads src/config/Constants.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1196_crop_target_table.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1196-crop_target_table_test.lua'
SELECT = ['--loads', 'src/config/Constants.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'potato K opt back to 80', 'CONST',
     [('    potato     = { N = { min = 45, opt = 65 }, P = { min = 35, opt = 55 }, K = { min = 35, opt = 50 } },\n', '    potato     = { N = { min = 45, opt = 65 }, P = { min = 35, opt = 55 }, K = { min = 35, opt = 80 } },\n', 1)]),
    ('M2', 'sugar beet N opt back to 65', 'CONST',
     [('    sugarbeet  = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },\n', '    sugarbeet  = { N = { min = 35, opt = 65 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },\n', 1)]),
    ('M3', 'sugar beet P opt back to 55', 'CONST',
     [('    sugarbeet  = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },\n', '    sugarbeet  = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 55 }, K = { min = 25, opt = 40 } },\n', 1)]),
    ('M4', 'sugar beet K opt back to 85', 'CONST',
     [('    sugarbeet  = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },\n', '    sugarbeet  = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 85 } },\n', 1)]),
    ('M5', 'soybean K opt back to 55', 'CONST',
     [('    soybean    = { N = { min = 15, opt = 30 }, P = { min = 30, opt = 50 }, K = { min = 25, opt = 40 } },\n', '    soybean    = { N = { min = 15, opt = 30 }, P = { min = 30, opt = 50 }, K = { min = 25, opt = 55 } },\n', 1)]),
    ('M6', 'peas K opt back to 50', 'CONST',
     [('    peas       = { N = { min = 15, opt = 30 }, P = { min = 25, opt = 45 }, K = { min = 25, opt = 40 } },\n', '    peas       = { N = { min = 15, opt = 30 }, P = { min = 25, opt = 45 }, K = { min = 25, opt = 50 } },\n', 1)]),
    ('M7', 'beans K opt back to 50', 'CONST',
     [('    beans      = { N = { min = 15, opt = 30 }, P = { min = 25, opt = 45 }, K = { min = 25, opt = 40 } },\n', '    beans      = { N = { min = 15, opt = 30 }, P = { min = 25, opt = 45 }, K = { min = 25, opt = 50 } },\n', 1)]),
    ('M8', 'potato K min back to 60 (above its opt)', 'CONST',
     [('    potato     = { N = { min = 45, opt = 65 }, P = { min = 35, opt = 55 }, K = { min = 35, opt = 50 } },\n', '    potato     = { N = { min = 45, opt = 65 }, P = { min = 35, opt = 55 }, K = { min = 60, opt = 50 } },\n', 1)]),
    ('M9', 'sugar beet N min back to 45', 'CONST',
     [('    sugarbeet  = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },\n', '    sugarbeet  = { N = { min = 45, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },\n', 1)]),
    ('M10', 'soybean K min back to 35', 'CONST',
     [('    soybean    = { N = { min = 15, opt = 30 }, P = { min = 30, opt = 50 }, K = { min = 25, opt = 40 } },\n', '    soybean    = { N = { min = 15, opt = 30 }, P = { min = 30, opt = 50 }, K = { min = 35, opt = 40 } },\n', 1)]),
    ('M11', 'wheat K opt moved to 45 (a row this PR must not change)', 'CONST',
     [('    wheat      = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 40 } },\n', '    wheat      = { N = { min = 35, opt = 55 }, P = { min = 25, opt = 40 }, K = { min = 25, opt = 45 } },\n', 1)]),
    ('M12', 'default K opt moved to 50 (the bare-ground build window)', 'CONST',
     [('    default    = { N = { min = 30, opt = 50 }, P = { min = 25, opt = 40 }, K = { min = 20, opt = 40 } },\n', '    default    = { N = { min = 30, opt = 50 }, P = { min = 25, opt = 40 }, K = { min = 20, opt = 50 } },\n', 1)]),
    ('M13', 'the pea alias removed', 'CONST',
     [('    pea         = "peas",\n', '', 1)]),
    ('M14', 'the green bean alias points at peas', 'CONST',
     [('    greenbean   = "beans",\n', '    greenbean   = "peas",\n', 1)]),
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
