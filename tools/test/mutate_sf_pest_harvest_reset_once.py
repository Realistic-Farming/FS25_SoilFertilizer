#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The pest harvest reset runs one time for each harvest, not for each cut: does the bar catch the wrong fixes?

14 mutants, each a plausible wrong version, and each must send SF-pest_harvest_reset_once_test.lua RED:

  M1  the guard is removed (the old code)                       300 cuts take 30 to 0, not 18
  M2  the flag is never set                                     every cut resets again
  M3  sowing does not clear the flag                            the next harvest does not reset
  M4  the reset fraction is not applied                         30 stays 30
  M5  the gate on the pest setting is removed                   setting off: 30 -> 18 and the flag set
  M6  the insecticide counter is cleared on the first cut only  a later cut keeps the counter
  M7  the flag is not saved to soilData.xml                     a load in a harvest resets again
  M8  the flag is saved under another key                       the load finds no value
  M9  every field writes the flag                               a clear flag writes an attribute
  M10  the flag is not loaded from soilData.xml                 a load in a harvest resets again
  M11  an absent attribute loads as true                        an old save never resets
  M12  the ledger table does not carry the flag                 a ledger restore in a harvest resets again
  M13  the ledger restore drops the flag                        a ledger restore in a harvest resets again
  M14  the ledger restore has no type check                     a value that is not true restores

Each mutant is a plausible way to get the once-per-harvest guard, its clear at sowing,
its save or its load wrong, and each must send the bar RED. Every mutant edits
src/SoilFertilitySystem.lua, so the bar runs with --loads src/SoilFertilitySystem.lua.

Selection: run-tests.mjs --loads src/SoilFertilitySystem.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_pest_harvest_reset_once.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-pest_harvest_reset_once_test.lua'
SELECT = ['--loads', 'src/SoilFertilitySystem.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the guard is removed (the old code)', 'SFS',
     [('            if field.pestHarvestResetDone ~= true then\n', '            if true then\n', 1)]),
    ('M2', 'the flag is never set', 'SFS',
     [('                field.pestHarvestResetDone = true\n', '', 1)]),
    ('M3', 'sowing does not clear the flag', 'SFS',
     [('    field.pestHarvestResetDone = nil\n', '', 1)]),
    ('M4', 'the reset fraction is not applied', 'SFS',
     [('                field.pestPressure = (field.pestPressure or 0) * pp.HARVEST_RESET_FRACTION\n', '                field.pestPressure = (field.pestPressure or 0)\n', 1)]),
    ('M5', 'the gate on the pest setting is removed', 'SFS',
     [('    -- is keyed by crop too, so a harvest of another crop gets a new freeze.)\n    if self.settings.pestPressure and SoilConstants.PEST_PRESSURE then\n', '    -- is keyed by crop too, so a harvest of another crop gets a new freeze.)\n    if SoilConstants.PEST_PRESSURE then\n', 1)]),
    ('M6', 'the insecticide counter is cleared on the first cut only', 'SFS',
     [('                field.pestHarvestResetDone = true\n', '                field.pestHarvestResetDone = true\n                field.insecticideDaysLeft = 0\n', 1), ('            field.insecticideDaysLeft = 0\n        end\n    end\n\n    -- Clear weed/disease', '        end\n    end\n\n    -- Clear weed/disease', 1)]),
    ('M7', 'the flag is not saved to soilData.xml', 'SFS',
     [('                setXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone", true)\n', '', 1)]),
    ('M8', 'the flag is saved under another key', 'SFS',
     [('                setXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone", true)\n', '                setXMLBool(xmlFile, fieldKey .. "#pestResetDone", true)\n', 1)]),
    ('M9', 'every field writes the flag', 'SFS',
     [('            if field.pestHarvestResetDone == true then\n                setXMLBool(', '            if true then\n                setXMLBool(', 1)]),
    ('M10', 'the flag is not loaded from soilData.xml', 'SFS',
     [('            pestHarvestResetDone = (getXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone") == true) or nil,\n', '', 1)]),
    ('M11', 'an absent attribute loads as true', 'SFS',
     [('            pestHarvestResetDone = (getXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone") == true) or nil,\n', '            pestHarvestResetDone = (getXMLBool(xmlFile, fieldKey .. "#pestHarvestResetDone") ~= false) or nil,\n', 1)]),
    ('M12', 'the ledger table does not carry the flag', 'SFS',
     [('                e.pestHarvestResetDone = true\n', '                e.pestHarvestResetDone = nil\n', 1)]),
    ('M13', 'the ledger restore drops the flag', 'SFS',
     [('                pestHarvestResetDone  = e.pestHarvestResetDone == true and true or nil,\n', '                pestHarvestResetDone  = nil,\n', 1)]),
    ('M14', 'the ledger restore has no type check', 'SFS',
     [('                pestHarvestResetDone  = e.pestHarvestResetDone == true and true or nil,\n', '                pestHarvestResetDone  = e.pestHarvestResetDone,\n', 1)]),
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
