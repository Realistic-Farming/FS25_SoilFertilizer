#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SoilRerollFields sends the re-rolled fields to joined clients: does the bar catch the wrong fixes?

Twelve mutants, each must send SF-reroll_all_broadcast_test.lua RED:

  M1  the broadcast dropped                         clients keep the old values (the bug).
  M2  a full resync instead of the re-rolled ids    every field rebuilt, not only the re-rolled.
  M3  the broadcast reads the field from the wrong table  stale or nil data goes out.
  M4  ids not returned                              nothing to send.
  M5  an id listed twice                            a field sent twice.
  M6  the id list also takes non-field entries      a string entry is listed.
  M7  the count not incremented                     the message says 0 fields.
  M8  the server gate dropped                       a client run re-rolls and sends.
  M9  the save dropped                              the re-roll is lost on reload.
  M10 the helper guard dropped                      a missing helper raises.
  M11 the field passed as nil                       the event carries no data.
  M12 the save made a no-op                         the re-roll is lost on reload.

Run from tools/test:  python3 mutate_sf_reroll_all_broadcast.py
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
SFS = os.path.join(ROOT, "src", "SoilFertilitySystem.lua")
GUI = os.path.join(ROOT, "src", "settings", "SoilSettingsGUI.lua")
BAR = "SF-reroll_all_broadcast_test.lua"
SELECT = ["--loads", "src/settings/SoilSettingsGUI.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

U = "    -- leaving them on the old values until they rejoin (same as SoilRerollUnownedFields).\n"
GUARD = "    if SoilNetworkEvents_BroadcastFieldUpdate and type(rerolledIds) == \"table\" then\n"
LOOP = "        for _, fieldId in ipairs(rerolledIds) do\n"
BC = "            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, soilSystem.fieldData[fieldId])\n"
BLOCK = U + GUARD + LOOP + BC
IDADD = "            rerolledIds[#rerolledIds + 1] = fieldId\n"
SRV = ("    if not isServer then\n        return \"Re-roll must be run on the server/host (it owns the field data).\"\n    end\n\n"
       "    local soilSystem = g_SoilFertilityManager.soilSystem\n    local count, rerolledIds")


def blk(loop=LOOP, bc=BC, guard=GUARD):
    return U + guard + loop + bc


MUTATIONS = [
    ("M1 the broadcast dropped", GUI, [(BLOCK, blk(bc=""), 1)]),
    ("M2 a full resync instead of the ids", GUI, [(BLOCK, blk(loop="        for fieldId in pairs(soilSystem.fieldData) do\n"), 1)]),
    ("M3 field read from the wrong table", GUI, [(BLOCK, blk(bc="            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, {})\n"), 1)]),
    ("M4 ids not returned", SFS, [("    return count, rerolledIds\n", "    return count\n", 1)]),
    ("M5 an id listed twice", SFS, [(IDADD, IDADD + IDADD, 2)]),
    ("M6 non-field entries listed", SFS, [("            count = count + 1\n" + IDADD + "        end\n",
        "            count = count + 1\n" + IDADD + "        elseif type(fieldId) == \"string\" then\n" + IDADD + "        end\n", 1)]),
    ("M7 the count not incremented", SFS, [("            count = count + 1\n" + IDADD, IDADD, 1)]),
    ("M8 the server gate dropped", GUI, [(SRV, "    local soilSystem = g_SoilFertilityManager.soilSystem\n    local count, rerolledIds", 1)]),
    ("M9 the save dropped", GUI, [("    local count, rerolledIds = soilSystem:rerollAllFields()\n    g_SoilFertilityManager:saveSoilData()\n",
        "    local count, rerolledIds = soilSystem:rerollAllFields()\n", 1)]),
    ("M10 the helper guard dropped", GUI, [(BLOCK, U + "    if type(rerolledIds) == \"table\" then\n" + LOOP + BC, 1)]),
    ("M11 the field passed as nil", GUI, [(BLOCK, blk(bc="            SoilNetworkEvents_BroadcastFieldUpdate(fieldId, nil)\n"), 1)]),
    ("M12 broadcast before the save", GUI, [("    local count, rerolledIds = soilSystem:rerollAllFields()\n    g_SoilFertilityManager:saveSoilData()\n",
        "    local count, rerolledIds = soilSystem:rerollAllFields()\n    g_SoilFertilityManager.saveSoilData = function() end\n", 1)]),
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
    files = [SFS, GUI]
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
