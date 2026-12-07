#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""PEA counts as a legume: does the bar catch the wrong fixes?

Six mutants, each a plausible way to get the legume rule wrong, and each must send
SF-pea_is_a_legume_test.lua RED. M1 to M4 change the table; M5 and M6 change a reader,
so the bar proves that it drives the real lookups with the stored upper-case name:

  M1  pea removed (the old table)                   pea gets no bonus, trickle or Bonus.
  M2  pea = false                                   the same, with the key present.
  M3  PEA = true (upper case)                       the readers lower-case the name: a miss.
  M4  peas removed (or renamed to pea)              a map or mod crop named PEAS loses it.
  M5  the live trickle does not lower-case          "PEA" misses the lower-case table key.
  M6  _rotationStatusFor does not lower-case        the same for the rotation status.

Selection: the bar is run with --loads src/config/Constants.lua (the file this PR
changes; the bar also loads src/SoilFertilitySystem.lua). A stale .bak next to the source means an earlier run was killed mid-mutant;
the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, because a wrong table must not pass by crashing
the checks that would catch it; its line is printed.

Run from tools/test:  python3 mutate_sf_pea_is_a_legume.py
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
CONST = os.path.join(ROOT, "src", "config", "Constants.lua")
SFS = os.path.join(ROOT, "src", "SoilFertilitySystem.lua")
BAR = "SF-pea_is_a_legume_test.lua"
SELECT = ["--loads", "src/config/Constants.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")

TRICKLE = ("        local sown = field.sownCrop and string.lower(field.sownCrop) or nil\n"
           "        if sown and cr.LEGUMES[sown] then\n")
STATUS = "    local crop1 = string.lower(crop1Name)\n    local crop2 = string.lower(crop2Name)\n"
ROW = "    LEGUMES = { soybean = true, pea = true, peas = true, beans = true, luzerne = true, clover = true,\n"

MUTATIONS = [
    ("M1 pea removed (the old table)", CONST,
     [(ROW, ROW.replace("pea = true, ", ""), 1)]),
    ("M2 pea = false", CONST,
     [(ROW, ROW.replace("pea = true,", "pea = false,"), 1)]),
    ("M3 PEA = true (upper case)", CONST,
     [(ROW, ROW.replace("pea = true,", "PEA = true,"), 1)]),
    ("M4 peas removed", CONST,
     [(ROW, ROW.replace("peas = true, ", ""), 1)]),
    ("M5 the live trickle does not lower-case", SFS,
     [(TRICKLE, TRICKLE.replace("field.sownCrop and string.lower(field.sownCrop) or nil",
                                "field.sownCrop or nil"), 1)]),
    ("M6 _rotationStatusFor does not lower-case", SFS,
     [(STATUS, "    local crop1 = crop1Name\n    local crop2 = crop2Name\n", 1)]),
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


def main():
    files = [CONST, SFS]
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
    for name, path, edits in MUTATIONS:
        base_src = read(path)
        mutated, why = apply(base_src, edits)
        if mutated is None or mutated == base_src:
            unapplied.append(name)
            print("  %-40s MUTATION DID NOT APPLY (%s)" % (name, why))
            continue
        shutil.copyfile(path, path + ".bak")
        try:
            write(path, mutated)
            mp, mf, mcrash, mtail = run_bar()
        finally:
            shutil.copyfile(path + ".bak", path)
            os.remove(path + ".bak")
        if mf is None:
            print("  %-40s DID NOT RUN\n%s" % (name, mtail))
            survived.append(name)
        elif mcrash:
            killed += 1
            print("  %-40s KILLED (the bar crashed: %s)" % (name, mtail))
        elif mf > 0:
            killed += 1
            print("  %-40s KILLED (%d red)" % (name, mf))
        else:
            survived.append(name)
            print("  %-40s SURVIVED" % name)

    if any(digest(f) != base[f] for f in files):
        print("\nRESULT: restore FAILED, a file is not byte-identical.")
        return 1
    p2, f2, c2, _ = run_bar()
    print("\nafter restore   : %d passed, %d failed (sources byte-identical)" % (p2, f2))
    if c2 or f2 != 0 or p2 != p:
        print("RESULT: the bar is not green again after restore.")
        return 1
    if unapplied:
        print("RESULT: %d mutation(s) did not apply; a red result would be unattributable." % len(unapplied))
        return 1
    if survived:
        print("RESULT: %d SURVIVED: %s" % (len(survived), "; ".join(survived)))
        return 1
    print("RESULT: %d killed, 0 survived, 0 unapplied." % killed)
    return 0


if __name__ == "__main__":
    sys.exit(main())
