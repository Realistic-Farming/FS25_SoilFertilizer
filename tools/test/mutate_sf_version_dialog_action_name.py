#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Version dialog names the Read the Dirt action, not Shift+G: does the bar catch the wrong fixes?

13 mutants, each a plausible wrong version, and each must send SF-version_dialog_action_name_test.lua RED:

  M1  the old text                               chord and no action name
  M2  the true default baked in                  still a chord
  M3  action name plus the old chord             a chord
  M4  punctuation key chord                      a chord
  M5  chord with spaces                          a chord
  M6  localised modifier                         a chord
  M7  another name for the action                not the Controls name
  M8  a bare key                                 not the action
  M9  empty description                          no action name
  M10  a chord moved to the Soil Map line        a chord in the column
  M11  the description line removed              the label has no description
  M12  the description put on the label profile  the label has no description line
  M13  SF_HANDFUL default moved to Shift+G       the bug premise row

M1 to M10 are wrong texts for the Read the Dirt line or a chord moved to another Explore
line; M11 and M12 break the structure the bar reads; M13 makes the old text right by
changing the default.

Selection: run-tests.mjs --loads xml/gui/SoilVersionDialog.xml. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_version_dialog_action_name.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-version_dialog_action_name_test.lua'
SELECT = ['--loads', 'xml/gui/SoilVersionDialog.xml']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "XML": os.path.join(ROOT, *['xml', 'gui', 'SoilVersionDialog.xml']),
    "MOD": os.path.join(ROOT, *['modDesc.xml']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the old text', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and press Shift+G to read a spot"', 1)]),
    ('M2', 'the true default baked in', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and press Right Shift+Comma"', 1)]),
    ('M3', 'action name plus the old chord', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and use the Read the Dirt key (Shift+G)"', 1)]),
    ('M4', 'punctuation key chord', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and use the Read the Dirt key (RShift+,)"', 1)]),
    ('M5', 'chord with spaces', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and press Shift + G"', 1)]),
    ('M6', 'localised modifier', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and press Umschalt+G"', 1)]),
    ('M7', 'another name for the action', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and use the Handful key"', 1)]),
    ('M8', 'a bare key', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text="Kneel and press G to read a spot"', 1)]),
    ('M9', 'empty description', 'XML',
     [('text="Kneel and use the Read the Dirt key"', 'text=""', 1)]),
    ('M10', 'a chord moved to the Soil Map line', 'XML',
     [('text="Every value, per field"', 'text="Every value, per field (Shift+M)"', 1)]),
    ('M11', 'the description line removed', 'XML',
     [('        <Text profile="sfVer_exDesc"  text="Kneel and use the Read the Dirt key"     position="180px -74px"/>\n', '', 1)]),
    ('M12', 'the description put on the label profile', 'XML',
     [('<Text profile="sfVer_exDesc"  text="Kneel and use the Read the Dirt key"', '<Text profile="sfVer_exLabel"  text="Kneel and use the Read the Dirt key"', 1)]),
    ('M13', 'SF_HANDFUL default moved to Shift+G', 'MOD',
     [('input="KEY_rshift KEY_comma"', 'input="KEY_lshift KEY_g"', 1)]),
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
