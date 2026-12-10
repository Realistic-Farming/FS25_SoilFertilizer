#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The monthly capture (#1206): does the bar catch the wrong fixes?

Nineteen mutants, each a plausible way to get the capture, the wait or the limit wrong, and
each must send SF-1206-monthly_capture_entry_test.lua RED (names below).

Selection: the bar is run with --loads src/ZoneYield.lua, which keeps each run short. A stale .bak next to a source means an earlier run
was killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor.

Run from tools/test:  py mutate_sf_reroll_other_farms.py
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
ZY = os.path.join(ROOT, "src", "ZoneYield.lua")
HK = os.path.join(ROOT, "src", "hooks", "HookManager.lua")
BAR = "SF-1206-monthly_capture_entry_test.lua"
SELECT = ["--loads", "src/ZoneYield.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"[^\n(]*\((\d+) passed, (\d+) failed")

STALE_COND = "if not queued and (why == ZoneYield.WHY_NO_PLAN or why == ZoneYield.WHY_STALE) then\n"
LIM = "math.max(ZoneYield.BAND_FLOOR, math.min(ZoneYield.BAND_CEILING, raw))"
NOCAP = "    if not self:hasCapture(fieldId, fruitTypeIndex) then return raw end\n"

MUTATIONS = [
    ("M1 the step does not serve the wait", ZY,
     [("    end\n    self:_serveWanted()\nend\n", "    end\nend\n", 1)]),
    ("M2 a stale plan is not waited for", ZY,
     [(STALE_COND, "if not queued and (why == ZoneYield.WHY_NO_PLAN) then\n", 1)]),
    ("M3 a missing plan is not waited for", ZY,
     [(STALE_COND, "if not queued and (why == ZoneYield.WHY_STALE) then\n", 1)]),
    ("M4 the update pump does not serve the wait", ZY,
     [("    self:_serveWanted()\n\n    local used = 0\n", "    local used = 0\n", 1)]),
    ("M5 the plan pass is never asked to start", ZY,
     [("    local ok, res = pcall(viability.startPass, viability)\n", "    local ok, res = true, false\n", 1)]),
    ("M6 a drifted job is not wanted again", ZY,
     [("        if job.growthStep == self._growthStep and not newer and self._wanted[fid] == nil\n", "        if false and self._wanted[fid] == nil\n", 1)]),
    ("M7 the floor is lower than 0.70", ZY,
     [(LIM, "math.max(0.5, math.min(ZoneYield.BAND_CEILING, raw))", 1)]),
    ("M8 the ceiling is dropped", ZY,
     [(LIM, "math.max(ZoneYield.BAND_FLOOR, raw)", 1)]),
    ("M9 the limit applies without a capture", ZY, [(NOCAP, "", 1)]),
    ("M10 the capture test ignores the fruit", ZY,
     [("        if r.farmlandId == fieldId and r.fruitTypeIndex == fruitTypeIndex\n", "        if r.farmlandId == fieldId\n", 1)]),
    ("M11 the capture test ignores the farmland", ZY,
     [("        if r.farmlandId == fieldId and r.fruitTypeIndex == fruitTypeIndex\n", "        if r.fruitTypeIndex == fruitTypeIndex\n", 1)]),
    ("M12 a served farmland stays waiting", ZY,
     [("            self._wanted[farmlandId] = nil\n        else\n            needPass = true\n", "        else\n            needPass = true\n", 1)]),
    ("M13 the wait has no bound on pass starts", ZY,
     [("                if w.starts > ZoneYield.PLAN_WAIT_MAX_STARTS then\n", "                if false then\n", 1)]),
    ("M14 ground with no crop is waited for", ZY,
     [("    if #regions == 0 then return false, ZoneYield.WHY_NO_CROP end\n", "    if #regions == 0 then return false, ZoneYield.WHY_STALE end\n", 1)]),
    ("M15 the cutter fallback is not limited", HK,
     [("                                scalar = zoneYield:limitedScalar(context.fieldId, context.fruitTypeIndex, scalar)\n", "", 1)]),
    ("M17 the drift retry has no bound", ZY,
     [("            and n <= ZoneYield.PLAN_WAIT_MAX_STARTS then\n", "            and true then\n", 1)]),
    ("M18 a drifted job of an older step is wanted again", ZY,
     [("        if job.growthStep == self._growthStep and not newer", "        if not newer", 1)]),
    ("M19 a drifted job is wanted although a newer job is queued", ZY,
     [("        if job.growthStep == self._growthStep and not newer and self._wanted[fid] == nil\n", "        if job.growthStep == self._growthStep and self._wanted[fid] == nil\n", 1)]),
    ("M16 the forecast is not limited", SFS,
     [("            mod = zy:limitedScalar(fieldId, liveFruitTypeIndex, mod)\n", "", 1)]),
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
    files = [SFS, ZY, HK]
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
