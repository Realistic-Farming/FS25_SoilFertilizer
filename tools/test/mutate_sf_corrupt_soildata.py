#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""A corrupt soilData.xml is unreadable: does the bar catch the wrong fixes?

loadXMLFile returns 0 when it cannot load a file, and 0 is true in Lua. Eighteen mutants,
each a plausible way to get the handle check wrong, and each must send
SF-corrupt_soildata_handle_test.lua RED:

  M1  loadSoilData keeps the old `if xmlFile then`     handle 0 loads as a good file.
  M2  loadSoilData rejects only nil                    handle 0 loads as a good file.
  M3  loadSoilData rejects only 0                      a nil handle loads as a good file.
  M4  loadSoilData uses `or` in place of `and`         both bad handles load.
  M5  loadSoilData uses `xmlFile > 0`                  a nil handle raises.
  M6  the marker read keeps the old `if not xmlFile`   handle 0 is read and deleted.
  M7  the marker read rejects only 0                   a nil handle is read and deleted.
  M8  persistLastSeenVersion rejects only nil          handle 0 is written and saved.
  M9  persistLastSeenVersion rejects only 0            a nil handle is written and saved.
  M10 the UNREADABLE note to CD15 dropped              CD15 starts a first activation.
  M11 the loader keeps the old `if not xmlFile`        handle 0 erases fieldData.
  M12 the loader rejects only 0                        a nil handle is read.
  M13 a missing file goes down the load path           a new save reads as UNREADABLE.
  M14 the UNREADABLE branch loads FieldSentry          handle 0 reaches FieldSentry.
  M15 the UNREADABLE branch loads the three metadata   handle 0 reaches growth credit,
      loaders                                          growth block and zone yield.
  M16 saveSoilData keeps `if xmlFile then`             a failed create logs "saved".
  M17 saveSoilData rejects only nil                    a failed create logs "saved".
  M18 saveSoilData rejects only 0                      a nil create is written to.

Selection: the bar is run with --loads src/SoilFertilityManager.lua, which keeps each
run short. A stale .bak next to a source means an earlier run was killed mid-mutant;
the script refuses to start until it is restored by hand.

A crash of the bar file counts as red: it never passes the baseline, and it kills a
mutant. Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor.

Run from tools/test:  py mutate_sf_corrupt_soildata.py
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
MGR = os.path.join(ROOT, "src", "SoilFertilityManager.lua")
SFS = os.path.join(ROOT, "src", "SoilFertilitySystem.lua")
BAR = "SF-corrupt_soildata_handle_test.lua"
SELECT = ["--loads", "src/SoilFertilityManager.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

LOAD = "        if xmlFile ~= nil and xmlFile ~= 0 then\n"
MARK = "    if xmlFile == nil or xmlFile == 0 then return false end\n    local marked"
LOADER = "    if xmlFile == nil or xmlFile == 0 then return end\n\n    local defaults = SoilConstants.FIELD_DEFAULTS\n"
MISSING = "    if fileExists(xmlPath) then\n        local xmlFile = loadXMLFile(\"soilData\", xmlPath)\n"
UNREAD = "            SoilLogger.error(\"loadSoilData: loadXMLFile could not load: %s\", xmlPath)\n"
SAVE = "    if xmlFile ~= nil and xmlFile ~= 0 then\n        self.soilSystem:saveToXMLFile(xmlFile, \"soilData\")\n"
PERSIST = ("    if xmlFile == nil or xmlFile == 0 then return false end\n"
           "    setXMLString(xmlFile, \"soilData#lastSeenVersion\"")

MUTATIONS = [
    ("M1 loadSoilData keeps `if xmlFile then`", MGR,
     [(LOAD, "        if xmlFile then\n", 1)]),
    ("M2 loadSoilData rejects only nil", MGR,
     [(LOAD, "        if xmlFile ~= nil then\n", 1)]),
    ("M3 loadSoilData rejects only 0", MGR,
     [(LOAD, "        if xmlFile ~= 0 then\n", 1)]),
    ("M4 loadSoilData `or` in place of `and`", MGR,
     [(LOAD, "        if xmlFile ~= nil or xmlFile ~= 0 then\n", 1)]),
    ("M5 loadSoilData `xmlFile > 0` (nil raises)", MGR,
     [(LOAD, "        if xmlFile > 0 then\n", 1)]),
    ("M6 marker read keeps `if not xmlFile`", MGR,
     [(MARK, "    if not xmlFile then return false end\n    local marked", 1)]),
    ("M7 marker read rejects only 0", MGR,
     [(MARK, "    if xmlFile == 0 then return false end\n    local marked", 1)]),
    ("M8 persistLastSeenVersion rejects only nil", MGR,
     [(PERSIST, PERSIST.replace("xmlFile == nil or xmlFile == 0", "xmlFile == nil"), 1)]),
    ("M9 persistLastSeenVersion rejects only 0", MGR,
     [(PERSIST, PERSIST.replace("xmlFile == nil or xmlFile == 0", "xmlFile == 0"), 1)]),
    ("M10 the UNREADABLE note to CD15 dropped", MGR,
     [("            if CD15Save ~= nil then CD15Save.noteLoadedHeader({ schema = -1, status = \"UNREADABLE\" }, \"XML\") end\n",
       "", 1)]),
    ("M11 loader keeps `if not xmlFile`", SFS,
     [(LOADER, LOADER.replace("xmlFile == nil or xmlFile == 0", "not xmlFile"), 1)]),
    ("M12 loader rejects only 0", SFS,
     [(LOADER, LOADER.replace("xmlFile == nil or xmlFile == 0", "xmlFile == 0"), 1)]),
    ("M13 a missing file goes down the load path", MGR,
     [(MISSING, MISSING.replace("if fileExists(xmlPath) then", "if true then"), 1)]),
    ("M14 UNREADABLE branch loads FieldSentry", MGR,
     [(UNREAD, UNREAD + "            if FieldSentry_API then FieldSentry_API.loadFromXMLFile(xmlFile, \"soilData.fieldSentry\") end\n", 1)]),
    ("M15 UNREADABLE branch loads the metadata", MGR,
     [(UNREAD, UNREAD
       + "            if self.growthCredit then self.growthCredit:loadFromXMLFile(xmlFile, \"soilData.growthCredit\") end\n"
       + "            if self.growthBlock then self.growthBlock:loadFromXMLFile(xmlFile, \"soilData.growthBlock\") end\n"
       + "            if self.zoneYield then self.zoneYield:loadFromXMLFile(xmlFile, \"soilData.zoneYield\") end\n", 1)]),
    ("M16 saveSoilData keeps `if xmlFile then`", MGR,
     [(SAVE, SAVE.replace("if xmlFile ~= nil and xmlFile ~= 0 then", "if xmlFile then"), 1)]),
    ("M17 saveSoilData rejects only nil", MGR,
     [(SAVE, SAVE.replace("if xmlFile ~= nil and xmlFile ~= 0 then", "if xmlFile ~= nil then"), 1)]),
    ("M18 saveSoilData rejects only 0", MGR,
     [(SAVE, SAVE.replace("if xmlFile ~= nil and xmlFile ~= 0 then", "if xmlFile ~= 0 then"), 1)]),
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
    passed, failed = int(m.group(1)), int(m.group(2))
    # The runner reports a crashed file as "Lua error while loading/running (N passed, M
    # failed before the error)", which BAR_RE also matches. A crash is never green.
    line = out[m.start():out.find("\n", m.start())]
    if "Lua error" in line:
        failed += 1
    return passed, failed, ""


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
    files = [MGR, SFS]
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
