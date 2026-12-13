#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1210 the shared host step (host read, host start and end, month clock, worked shares): does the bar catch the wrong fixes?

27 mutants, each a plausible wrong version, and each must send SF-A3-host_step_spec_test.lua RED:

  M1  wheelDestructionState counted as living                         R2: wheel tracks read as living
  M2  MEADOW counted as a living host                                 R10: fallow MEADOW reads living
  M3  grid counts farmland points off the field                       R17b
  M4  host end ignores the cut deferral                               H8
  M5  pass uses an older read                                         L6
  M6  host from sownCrop alone (hostLive nil, no read)                H12
  M7  weeder counts as a cultivator                                   T10
  M8  share taken after the per-day cap                               T12
  M9  decay per pass without elapsed days                             G4, C1
  M10  batch does not wait on the host read                           L3
  M11  first host read only at the first day boundary (no load read)  L1
  M12  host start at a quarter                                        H1
  M13  classes combined by minimum                                    T13
  M14  host step inside the disease gate                              G1
  M15  host step before the meadow return                             G3
  M16  hostLive false saved as absent                                 S4
  M17  host step runs on every catch-up repeat                        H13
  M18  host end always clears sownAfterEnd                            H14b
  M19  the one-frame drain reads the point grid                       H17
  M20  sownCrop fallback starts a non-crop                            H16
  M21  a point read instead of the polygon read                       R1, R2
  M22  subsoiler counted as a full cultivator                         T3/T8
  M23  disc harrow counted as a full cultivator                       T2/T6
  M24  same-crop resow gives no host end (rule 2b)                    H30b
  M25  a resown crop waits for the start share                        H14, H30b
  M26  a host starts on the total living share alone                  H31
  M27  a standing crop keeps the cut mark                             H32b

Each mutant is a wrong build named in the spec's wrong-build table (section 9) or a
review finding. SELECT runs the two #1210 bars on the shared world file; the bar named
here must go red.

Selection: run-tests.mjs --loads tools/test/lua/SF-A3-host_world.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_a3_host_step.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-A3-host_step_spec_test.lua'
SELECT = ['--loads', 'tools/test/lua/SF-A3-host_world.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "HS": os.path.join(ROOT, *['src', 'carry', 'HostStep.lua']),
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "HM": os.path.join(ROOT, *['src', 'hooks', 'HookManager.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'wheelDestructionState counted as living', 'HS',
     [('if type(desc.cutStates) == "table" and desc.cutStates[state] then return "cut" end', 'if type(desc.cutStates) == "table" and desc.cutStates[state] and state ~= desc.wheelDestructionState then return "cut" end', 1)]),
    ('M2', 'MEADOW counted as a living host', 'HS',
     [('if name ~= nil and name ~= "meadow" then', 'if name ~= nil then', 1)]),
    ('M3', 'grid counts farmland points off the field', 'HS',
     [('and fs.groundType ~= FieldGroundType.NONE then', 'then', 1)]),
    ('M4', 'host end ignores the cut deferral', 'HS',
     [('            if cutSince then\n                ev.pendingEnd = true', '            if false then\n                ev.pendingEnd = true', 1)]),
    ('M5', 'pass uses an older read', 'HS',
     [('and r.day == self._dailyBatchDay then', 'then', 1)]),
    ('M6', 'host from sownCrop alone (hostLive nil, no read)', 'HS',
     [('if field.hostLive == false and field.sownAfterEnd == true and field.sownCrop then', 'if field.hostLive ~= true and field.sownCrop then', 1)]),
    ('M7', 'weeder counts as a cultivator', 'HM',
     [('mgr.soilSystem:onCultivation(farmlandId, areaHa, nil, nil, "weeder")', 'mgr.soilSystem:onCultivation(farmlandId, areaHa, nil, nil, "chisel")', 1)]),
    ('M8', 'share taken after the per-day cap', 'SFS',
     [('    -- weeder passes "weeder" and a call with no class adds nothing), before the per-day\n    -- area cap below.\n    do\n        local fa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0\n        self:_tillShare(field, toolClass, (area or 0) / fa)\n    end\n', '', 1), ('    local cclampedArea = math.min(areaHa, math.max(0, fieldAreaHa - centry.used))\n    if cclampedArea <= 0 then return end\n', '    local cclampedArea = math.min(areaHa, math.max(0, fieldAreaHa - centry.used))\n    if cclampedArea <= 0 then return end\n    self:_tillShare(field, toolClass, cclampedArea / fieldAreaHa)\n', 1)]),
    ('M9', 'decay per pass without elapsed days', 'HS',
     [('        months = (today - last) / dpp', '        months = 1 / dpp', 1)]),
    ('M10', 'batch does not wait on the host read', 'SFS',
     [(' or self:_hostReadPending(list[cursor + 1]) then break end', ' then break end', 1)]),
    ('M11', 'first host read only at the first day boundary (no load read)', 'SFS',
     [('    self:_queueLoadHostReads()\n', '', 1)]),
    ('M12', 'host start at a quarter', 'HS',
     [('read.living >= total * SoilFertilitySystem.HOST_START_SHARE', 'read.living >= total * SoilFertilitySystem.HOST_END_SHARE', 1)]),
    ('M13', 'classes combined by minimum', 'HS',
     [('            s = s * (1 - math.min(1, share) * (1 - cls.surface))', '            s = math.min(s, (1 - math.min(1, share) * (1 - cls.surface)))', 1)]),
    ('M14', 'host step inside the disease gate', 'SFS',
     [('    local hostEvent = self:_hostStep(fieldId, field)', '    local hostEvent = self.settings.diseasePressure and self:_hostStep(fieldId, field) or {}', 1)]),
    ('M15', 'host step before the meadow return', 'SFS',
     [('    if isMeadow then\n        self:_applyMeadowProfile(fieldId, field, timeFactor, limits)\n', '    if isMeadow then\n        self:_carryElapsedMonths(field); self:_hostStep(fieldId, field)\n        self:_applyMeadowProfile(fieldId, field, timeFactor, limits)\n', 1)]),
    ('M16', 'hostLive false saved as absent', 'HS',
     [('    if field.hostLive ~= nil then\n        setXMLInt', '    if field.hostLive == true then\n        setXMLInt', 1)]),
    ('M17', 'host step runs on every catch-up repeat', 'HS',
     [('if day ~= nil and field._hostStepDay == day and field._hostEvent ~= nil then', 'if false then', 1)]),
    ('M18', 'host end always clears sownAfterEnd', 'HS',
     [('field.sownAfterEnd = field.sownAfterCut == true', 'field.sownAfterEnd = false', 1)]),
    ('M19', 'the one-frame drain reads the point grid', 'HS',
     [('    if self._hostNoGrid then return nil end', '    if false then return nil end', 1)]),
    ('M20', 'sownCrop fallback starts a non-crop', 'HS',
     [('                if e.name == crop then self:_hostStart(field, crop, ev); break end', '                self:_hostStart(field, crop, ev); break', 1)]),
    ('M21', 'a point read instead of the polygon read', 'HS',
     [('    local r = self._hostReads and self._hostReads[fieldId]\n    if r ~= nil and not r.failed', '    local r = nil\n    if r ~= nil and not r.failed', 1)]),
    ('M22', 'subsoiler counted as a full cultivator', 'HM',
     [('        return "subsoiler"\n    end', '        return "chisel"\n    end', 1)]),
    ('M23', 'disc harrow counted as a full cultivator', 'HM',
     [('    if spec and spec.useDeepMode == false then return "disc" end', '    if spec and spec.useDeepMode == false then return "chisel" end', 1)]),
    ('M24', 'same-crop resow gives no host end (rule 2b)', 'HS',
     [('        if hostLiving <= total * SoilFertilitySystem.HOST_END_SHARE or resown then', '        if hostLiving <= total * SoilFertilitySystem.HOST_END_SHARE then', 1)]),
    ('M25', 'a resown crop waits for the start share', 'HS',
     [('        if read.crop ~= nil and ((ev.ended ~= nil and resown)\n', '        if read.crop ~= nil and ((false)\n', 1)]),
    ('M26', 'a host starts on the total living share alone', 'HS',
     [('               and cropLiving > total * SoilFertilitySystem.HOST_END_SHARE)) then', '               and true)) then', 1)]),
    ('M27', 'a standing crop keeps the cut mark', 'HS',
     [('            field.cutThisHost = false\n        end\n    end\n', '            local _ = 0\n        end\n    end\n', 1)]),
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
