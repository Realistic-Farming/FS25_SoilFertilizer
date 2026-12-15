#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Active Map Layer option: 13 labels for 13 values: does the bar catch the wrong fixes?

14 mutants, each a plausible wrong version, and each must send SF-map_layer_labels_test.lua RED:

  M1  the old 12-key list                        11 shows Organic Status, 12 shows Off
  M2  the list starts at 1 (Off left out)        every value shows the next layer
  M3  the list stops one short                   12 has no label
  M4  ipairs-style build (index 0 skipped)       Off missing, all shift
  M5  each entry appended twice                  labels doubled
  M6  no SoilMapOverlay table: empty list        every label empty
  M7  lookup without the min offset              each value shows the next layer
  M8  lookup off by one the other way            each value shows the layer before
  M9  lookup always the first label              every value shows Off
  M10  the map loses its Yield key               the option list breaks at 11
  M11  the list built from the description keys  the option shows descriptions, Off missing
  M12  the label drawn with no fit width         a long translation runs out of the box
  M13  fit width is the whole control (MULTI_W)  the label may run over the arrows
  M14  fit width is a fixed 1                    never shrinks

M1 to M6 break the label list builder; M7 to M9 break the value to label lookup; M10 and
M11 change the map's key table or the table read; M12 to M14 drop or change the fit
width.

Selection: run-tests.mjs --loads src/ui/SoilSettingsPanel.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_map_layer_labels.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-map_layer_labels_test.lua'
SELECT = ['--loads', 'src/ui/SoilSettingsPanel.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "PANEL": os.path.join(ROOT, *['src', 'ui', 'SoilSettingsPanel.lua']),
    "MAP": os.path.join(ROOT, *['src', 'ui', 'SoilMapOverlay.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the old 12-key list', 'PANEL',
     [('    activeMapLayer    = mapLayerLabelKeys(),\n', '    activeMapLayer    = {"sf_layer_1", "sf_layer_2", "sf_layer_3", "sf_layer_4",\n                         "sf_layer_5", "sf_layer_6", "sf_layer_7", "sf_layer_8",\n                         "sf_layer_9", "sf_layer_10", "sf_layer_11", "sf_layer_12"},\n', 1)]),
    ('M2', 'the list starts at 1 (Off left out)', 'PANEL',
     [('    local i = 0\n    while keys[i] ~= nil do\n', '    local i = 1\n    while keys[i] ~= nil do\n', 1)]),
    ('M3', 'the list stops one short', 'PANEL',
     [('    local i = 0\n    while keys[i] ~= nil do\n', '    local i = 0\n    while keys[i + 1] ~= nil do\n', 1)]),
    ('M4', 'ipairs-style build (index 0 skipped)', 'PANEL',
     [('    local i = 0\n    while keys[i] ~= nil do\n        list[#list + 1] = keys[i]\n        i = i + 1\n', '    for _, k in ipairs(keys) do\n        list[#list + 1] = k\n', 1)]),
    ('M5', 'each entry appended twice', 'PANEL',
     [('        list[#list + 1] = keys[i]\n', '        list[#list + 1] = keys[i]\n        list[#list + 1] = keys[i]\n', 1)]),
    ('M6', 'no SoilMapOverlay table: empty list', 'PANEL',
     [('    if type(keys) ~= "table" then return list end\n', '    do return list end\n', 1)]),
    ('M7', 'lookup without the min offset', 'PANEL',
     [('    local currentKey = opts[val - minVal + 1] or opts[1] or ""\n', '    local currentKey = opts[val] or opts[1] or ""\n', 1)]),
    ('M8', 'lookup off by one the other way', 'PANEL',
     [('    local currentKey = opts[val - minVal + 1] or opts[1] or ""\n', '    local currentKey = opts[val - minVal] or opts[1] or ""\n', 1)]),
    ('M9', 'lookup always the first label', 'PANEL',
     [('    local currentKey = opts[val - minVal + 1] or opts[1] or ""\n', '    local currentKey = opts[1] or ""\n', 1)]),
    ('M10', 'the map loses its Yield key', 'MAP',
     [('    [11] = "sf_map_layer_yield",\n', '', 1)]),
    ('M11', 'the list built from the description keys', 'PANEL',
     [('SoilMapOverlay.LAYER_KEYS or nil', 'SoilMapOverlay.LAYER_DESC_KEYS or nil', 1)]),
    ('M12', 'the label drawn with no fit width', 'PANEL',
     [('        current, C.white, RenderText.ALIGN_CENTER, false, labelW)\n', '        current, C.white, RenderText.ALIGN_CENTER, false)\n', 1)]),
    ('M13', 'fit width is the whole control (MULTI_W)', 'PANEL',
     [('        current, C.white, RenderText.ALIGN_CENTER, false, labelW)\n', '        current, C.white, RenderText.ALIGN_CENTER, false, MULTI_W)\n', 1)]),
    ('M14', 'fit width is a fixed 1', 'PANEL',
     [('        current, C.white, RenderText.ALIGN_CENTER, false, labelW)\n', '        current, C.white, RenderText.ALIGN_CENTER, false, 1)\n', 1)]),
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
