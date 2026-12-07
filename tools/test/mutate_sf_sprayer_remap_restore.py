#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The sprayer end-of-work remap restores its globals: does the bar catch the wrong fixes?

Twelve mutants, each a plausible way to get the restore wrong, and each must send
SF-sprayer_remap_restore_test.lua RED:

  M1  the rethrow dropped                       an error in the original is hidden.
  M2  the error logged and swallowed            the caller never sees the error.
  M3  the rethrow at level 1                    the message gets a second position prefix.
  M4  SprayType not restored                    the SprayType copy stays for the session.
  M5  FillType not restored                     the FillType copy stays for the session.
  M6  the rethrow before the restore            an error leaves both globals swapped.
  M7  FillType swapped before the lookup        a failed spray-type lookup leaves it swapped.
  M8  pcall without the varargs                 the original loses dt and hasProcessed.
  M9  the original called directly (no pcall)   the old code: an error skips the restore.
  M10 the rethrow as error(tostring(err), 0)    a table error object becomes a string.
  M11 the rethrow at level 2                    a Lua caller's position is added.
  M12 FillType swapped before the SprayType copy  a failed copy leaves FillType swapped.

Selection: the bar is run with --loads src/hooks/HookManager.lua, the file every mutant
edits. A stale .bak next to the source means an earlier run was killed mid-mutant; the
script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor.

Run from tools/test:  py mutate_sf_sprayer_remap_restore.py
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
HM = os.path.join(ROOT, "src", "hooks", "HookManager.lua")
BAR = "SF-sprayer_remap_restore_test.lua"
SELECT = ["--loads", "src/hooks/HookManager.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

PCALL = "            local ok, err = pcall(origOnEnd, self, ...)\n"
RETHROW = "            if not ok then error(err, 0) end\n"
RESTORE_FT = "            globalEnv.FillType = origFT\n"
RESTORE_ST = "            if newST then globalEnv.SprayType = origST end\n"
COPY_FT = "            newFT[vName] = sprayFT\n"
NEWST = "            local newST     = nil\n"

MUTATIONS = [
    ("M1 the rethrow dropped", HM, [(RETHROW, "", 1)]),
    ("M2 the error logged and swallowed", HM,
     [(RETHROW, "            if not ok then SoilLogger.warning(\"sprayer remap: %s\", tostring(err)) end\n", 1)]),
    ("M3 the rethrow at level 1", HM, [(RETHROW, "            if not ok then error(err) end\n", 1)]),
    ("M4 SprayType not restored", HM, [(RESTORE_ST, "", 1)]),
    ("M5 FillType not restored", HM, [(RESTORE_FT, "", 1)]),
    ("M6 the rethrow before the restore", HM,
     [(PCALL, PCALL + RETHROW, 1), (RESTORE_ST + RETHROW, RESTORE_ST, 1)]),
    ("M7 FillType swapped before the lookup", HM,
     [(COPY_FT, COPY_FT + "            globalEnv.FillType = newFT\n", 1)]),
    ("M8 pcall without the varargs", HM,
     [(PCALL, "            local ok, err = pcall(origOnEnd, self)\n", 1)]),
    ("M9 the original called directly", HM,
     [(PCALL, "            local ok, err = true, origOnEnd(self, ...)\n", 1)]),
    ("M10 the rethrow as error(tostring(err), 0)", HM,
     [(RETHROW, "            if not ok then error(tostring(err), 0) end\n", 1)]),
    ("M11 the rethrow at level 2", HM, [(RETHROW, "            if not ok then error(err, 2) end\n", 1)]),
    ("M12 FillType swapped before the SprayType copy", HM,
     [(NEWST, "            globalEnv.FillType = newFT\n" + NEWST, 1)]),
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
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = (proc.stdout or "") + (proc.stderr or "")
    m = BAR_RE.search(out)
    if not m:
        return None, None, out.strip()[-600:]
    return int(m.group(1)), int(m.group(2)), ""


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
    files = [HM]
    stale = [f + ".bak" for f in files if os.path.exists(f + ".bak")]
    if stale:
        print("ABORT: a stale backup exists (an earlier run was killed mid-mutant): %s\n"
              "Restore the source from it (or from git) and delete it first." % ", ".join(stale))
        return 1
    base = {f: digest(f) for f in files}
    p, f, tail = run_bar()
    if p is None or f != 0 or p == 0:
        print("ABORT: the bar is not green before mutating.\n" + tail)
        return 1
    print("baseline        : %d passed, %d failed\n" % (p, f))

    killed, survived, unapplied = 0, [], []
    for name, path, edits in MUTATIONS:
        base_src = read(path)
        mutated, why = apply(base_src, edits)
        if mutated is None or mutated == base_src:
            unapplied.append(name)
            print("  %-48s MUTATION DID NOT APPLY (%s)" % (name, why))
            continue
        shutil.copyfile(path, path + ".bak")
        try:
            write(path, mutated)
            mp, mf, mtail = run_bar()
        finally:
            shutil.copyfile(path + ".bak", path)
            os.remove(path + ".bak")
        if mf is None:
            print("  %-48s DID NOT RUN\n%s" % (name, mtail))
            survived.append(name)
        elif mf > 0:
            killed += 1
            print("  %-48s KILLED (%d red)" % (name, mf))
        else:
            survived.append(name)
            print("  %-48s SURVIVED" % name)

    if any(digest(f) != base[f] for f in files):
        print("\nRESULT: restore FAILED, a file is not byte-identical.")
        return 1
    p2, f2, _ = run_bar()
    print("\nafter restore   : %d passed, %d failed (sources byte-identical)" % (p2, f2))
    if f2 != 0 or p2 != p:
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
