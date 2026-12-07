#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1192: Smart Sensor, variable rate, See and Spray and the auto-rate index treat N as met where soybean or pea stands: does the bar catch the wrong fixes?

18 mutants, each a plausible wrong version, and each must send SF-1192-legume_tools_test.lua RED:

  M1-ss-no-exemption  Smart Sensor ignores the crop                                                                   S1 red (UREA on soybean still sprays)
  M2-ss-field-centre  Smart Sensor reads the vehicle root, not the section's point                                    S6/S6b red
  M3-ss-k-too  the exemption also turns a K-only product off                                                          S7 red
  M4-ss-read-first  the point is read before the N check, on every section                                            S11 red (a read with N at target)
  M5-vr-n-no-exemption  variable rate ignores the crop for an N product                                               V1 red
  M6-vr-n-field-centre  variable rate reads the vehicle root for an N product                                         V7 red
  M7-vr-npk-no-exemption  a product with N, P and K still follows N on soybean                                        V4 red
  M8-vr-npk-always  N is dropped from a complex product on every crop                                                 V5 red
  M9-nozzle-no-exemption  See and Spray ignores the crop                                                              N1 red
  M10-nozzle-under-the-boom  See and Spray reads the crop under the nozzle, not at the read point                     N8 red
  M11-nozzle-closes-all  a standing legume closes every fertilizer nozzle, P short or not                             N4 red
  M12-nozzle-call-dead  the nozzle's call to the point read always answers no                                         N1 red
  M13-any-growth-state  the point read ignores the growth state (sown or withered counts)                             S2/S4b red
  M14-display-n-weight-kept  the display keeps the N weight on an exempt field                                        D3 red
  M15-display-fallback  with no weight left the index falls back to 1.0x (the spec's named wrong build)               D1 and D6 red
  M15b-display-forced-low  with no weight left the index is forced to the lowest step (it would stay after AUTO-off)  D1 and D6 red
  M16-display-flag-truthy  a false flag counts as exempt                                                              D2 red
  M17-nozzle-n-first  N is judged first again, so the crop is read on every nozzle with N short                       N4b red

Each mutant removes or bends one clause of the change. The selection is the tests that
load src/NExempt.lua (the bar). The point read lives in HookManager.nExemptAtWorld; the
three tools call it at their own point.

Selection: run-tests.mjs --loads src/NExempt.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1192_legume_tools.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1192-legume_tools_test.lua'
SELECT = ['--loads', 'src/NExempt.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "HM": os.path.join(ROOT, *['src', 'hooks', 'HookManager.lua']),
    "SFN": os.path.join(ROOT, *['src', 'specializations', 'SFNozzleEffects.lua']),
    "SFM": os.path.join(ROOT, *['src', 'SoilFertilityManager.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1-ss-no-exemption', 'Smart Sensor ignores the crop', 'HM',
     [('                                    or HookManager.nExemptAtWorld(sx, sz)\n', '', 1)]),
    ('M2-ss-field-centre', "Smart Sensor reads the vehicle root, not the section's point", 'HM',
     [('                                    or HookManager.nExemptAtWorld(sx, sz)\n', '                                    or HookManager.nExemptAtWorld(rootX, rootZ)\n', 1)]),
    ('M3-ss-k-too', 'the exemption also turns a K-only product off', 'HM',
     [('                                skip = skip or ((fd.potassium  or 0) >= NUTRIENT_TARGET)\n', '                                skip = skip or ((fd.potassium  or 0) >= NUTRIENT_TARGET) or HookManager.nExemptAtWorld(sx, sz)\n', 1)]),
    ('M4-ss-read-first', 'the point is read before the N check, on every section', 'HM',
     [('                                skip = skip or ((fd.nitrogen   or 0) >= NUTRIENT_TARGET)\n                                    or HookManager.nExemptAtWorld(sx, sz)\n', '                                skip = skip or HookManager.nExemptAtWorld(sx, sz)\n                                    or ((fd.nitrogen   or 0) >= NUTRIENT_TARGET)\n', 1)]),
    ('M5-vr-n-no-exemption', 'variable rate ignores the crop for an N product', 'HM',
     [('                                if nutrientVal < effTarget and HookManager.nExemptAtWorld(sx, sz) then\n', '                                if false and HookManager.nExemptAtWorld(sx, sz) then\n', 1)]),
    ('M6-vr-n-field-centre', 'variable rate reads the vehicle root for an N product', 'HM',
     [('                                if nutrientVal < effTarget and HookManager.nExemptAtWorld(sx, sz) then\n', '                                if nutrientVal < effTarget and HookManager.nExemptAtWorld(rootX, rootZ) then\n', 1)]),
    ('M7-vr-npk-no-exemption', 'a product with N, P and K still follows N on soybean', 'HM',
     [('                                if n < target and HookManager.nExemptAtWorld(sx, sz) then n = target end\n', '', 1)]),
    ('M8-vr-npk-always', 'N is dropped from a complex product on every crop', 'HM',
     [('                                if n < target and HookManager.nExemptAtWorld(sx, sz) then n = target end\n', '                                if n < target then n = target end\n', 1)]),
    ('M9-nozzle-no-exemption', 'See and Spray ignores the crop', 'SFN',
     [('                    adequate = adequate and (cellN >= tgt.N or SFNozzleEffects.nExemptAt(readX, readZ))\n', '                    adequate = adequate and (cellN >= tgt.N)\n', 1)]),
    ('M10-nozzle-under-the-boom', 'See and Spray reads the crop under the nozzle, not at the read point', 'SFN',
     [('                    adequate = adequate and (cellN >= tgt.N or SFNozzleEffects.nExemptAt(readX, readZ))\n', '                    adequate = adequate and (cellN >= tgt.N or SFNozzleEffects.nExemptAt(probeX, probeZ))\n', 1)]),
    ('M11-nozzle-closes-all', 'a standing legume closes every fertilizer nozzle, P short or not', 'SFN',
     [('                    adequate = adequate and (cellN >= tgt.N or SFNozzleEffects.nExemptAt(readX, readZ))\n', '                    if SFNozzleEffects.nExemptAt(readX, readZ) then effectData.ssClosed = "full"; return false, 1 end\n                    adequate = adequate and (cellN >= tgt.N)\n', 1)]),
    ('M12-nozzle-call-dead', "the nozzle's call to the point read always answers no", 'SFN',
     [('    return HookManager.nExemptAtWorld(x, z) == true\n', '    return false\n', 1)]),
    ('M13-any-growth-state', 'the point read ignores the growth state (sown or withered counts)', 'HM',
     [('    return NExempt.isStanding(g_fruitTypeManager:getFruitTypeByIndex(fruitIndex), growthState)\n', '    return NExempt.isExemptFruitIndex(fruitIndex)\n', 1)]),
    ('M14-display-n-weight-kept', 'the display keeps the N weight on an exempt field', 'SFM',
     [('                if profile.N and profile.N > 0 and not nExempt then\n', '                if profile.N and profile.N > 0 then\n', 1)]),
    ('M15-display-fallback', "with no weight left the index falls back to 1.0x (the spec's named wrong build)", 'SFM',
     [('                elseif nExempt and profile.N and profile.N > 0 then\n', '                elseif false then\n', 1)]),
    ('M15b-display-forced-low', 'with no weight left the index is forced to the lowest step (it would stay after AUTO-off)', 'SFM',
     [('                    return nil\n                end\n            end\n        end\n', '                    multiplier = MULT_MIN\n                end\n            end\n        end\n', 1)]),
    ('M16-display-flag-truthy', 'a false flag counts as exempt', 'SFM',
     [('            local nExempt = fieldData.nitrogenExempt == true\n', '            local nExempt = fieldData.nitrogenExempt ~= nil\n', 1)]),
    ('M17-nozzle-n-first', 'N is judged first again, so the crop is read on every nozzle with N short', 'SFN',
     [('                if (prof.P  or 0) > 0 then', '                if (prof.N  or 0) > 0 and not SFNozzleEffects.nExemptAt(readX, readZ) and cellN < tgt.N then adequate = false end\n                if (prof.P  or 0) > 0 then', 1)]),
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
