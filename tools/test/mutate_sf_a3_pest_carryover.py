#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SF-A3 pest carry-over: does the bar catch the wrong fixes?

38 mutants, each a plausible wrong version, and each must send SF-A3-pest_carryover_spec_test.lua RED:

  M1  the per-cut 0.6 harvest reset is back                                                       B2 (300 cuts leave 20)
  M2  the 0.6 reset once a day instead of no reset                                                B2
  M3  the pest rules read hostCrop for the ended crop, not the event record                       B4, B2
  M4  the pest rules read lastCrop for the ended crop                                             B4
  M5  the pest host rules run only with the disease setting on                                    B5
  M6  tillage classes combine by minimum, not product                                             B7 (plough then disc 0.48)
  M7  tillage per tick compounds (till x factor on every tick)                                    B7 (1000 ticks give 0.6)
  M8  the class factor read the wrong way round (w x F left, not 1 - w x (1 - F))                 B7 (1000 plough ticks give 0.6)
  M9  tillage before the host end is lost (a new carry starts at till 1)                          B8
  M9b  the till factor taken after the host step (a start in the same pass reset the shares)      B8b
  M10  a host of another group uses up the carry-over                                             B3 (the carry stays at 10)
  M11  a forage or catch-crop host counts as a pest host                                          B9b
  M12  the insecticide gate misses the applyFertilizer branch                                     B13
  M13  the insecticide gate misses the protection grant                                           B13
  M14  the insecticide gate reads only hostLive (a crop sown today cannot be sprayed)             B13
  M15  the key oats only                                                                          B14
  M16  decay per pass, not by elapsed days                                                        B6 (a frozen field catches up)
  M17  no decay at all                                                                            B6
  M18  growth on the pass where the host end waits for the combine (pendingEnd ignored)           B2
  M19  growth gated on nothing (today's growth on bare ground)                                    B1
  M20  growth multiplier from lastCrop, not the host                                              B14
  M21  no level rule                                                                              B5, B15 (old save)
  M22  the spatial pest spread ignores the host                                                   SP
  M23  maize share as the default 0.2                                                             B2, B3
  M24  the mulcher counts on every crop group                                                     B7 (mulcher on a wheat carry)
  M25  the host step runs inside the disease setting gate                                         B5
  M26  a new carry-over always replaces the old one (not the larger effective amount)             B3 (a small soybean carry-over does not replace the maize one)
  M27  the old floor of 0.5 points                                                                B6b
  M28  the insecticide protection always ends at a host end (also the new crop's)                 B13b
  M30  the protection kept for any crop sown after the cut (also a spray on the old crop)         B13c
  M31  the mulcher gate reads the carry-over's group, not the stalks in the ground                B7 (mulcher on wheat stubble)
  M32  the level rule makes a carry-over from grass                                               B15b
  M29  getFieldInfo gives the carry amount without the tillage factor                             B16
  M33  no repaint of the pest map at a host end                                                   B13e
  M34  grant and sowing compared by whole days                                                    B13d
  M35  the spatial pest spread runs under grass                                                   SP (grass)
  M36  a grass host end leaves its pressure to the level rule (a carry-over of lastCrop's group)  B9c
  M37  insecticide after a catch-crop sowing works                                                B13f

One mutant or more for each row of the spec's wrong-build table (section 9), and a few
more for the parts the table names only by test. The share cap is in _tillShare (the
host step's own bar) and again in _pestTillFactor, so removing one of the two is an
equivalent mutant and is not listed. Selection: --loads
tools/test/lua/SF-A3-host_world.lua runs the bar and the host step bar, the two bars on
the host world.

Selection: run-tests.mjs --loads tools/test/lua/SF-A3-host_world.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_a3_pest_carryover.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-A3-pest_carryover_spec_test.lua'
SELECT = ['--loads', 'tools/test/lua/SF-A3-host_world.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "PEST": os.path.join(ROOT, *['src', 'carry', 'PestCarry.lua']),
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
    "SP": os.path.join(ROOT, *['src', 'SpatialPressures.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the per-cut 0.6 harvest reset is back', 'SFS',
     [('    -- Pest pressure is not changed here. This function runs once for each combine cut,\n', '    if self.fieldData[fieldId] then\n        self.fieldData[fieldId].pestPressure = (self.fieldData[fieldId].pestPressure or 0) * 0.60\n    end\n    -- Pest pressure is not changed here. This function runs once for each combine cut,\n', 1)]),
    ('M2', 'the 0.6 reset once a day instead of no reset', 'SFS',
     [('    -- Pest pressure is not changed here. This function runs once for each combine cut,\n', '    do\n        local hf = self.fieldData[fieldId]\n        local today = g_currentMission.environment.currentDay\n        if hf and hf._resetDay ~= today then\n            hf._resetDay = today\n            hf.pestPressure = (hf.pestPressure or 0) * 0.60\n        end\n    end\n    -- Pest pressure is not changed here. This function runs once for each combine cut,\n', 1)]),
    ('M3', 'the pest rules read hostCrop for the ended crop, not the event record', 'SFS',
     [('        if hostEvent and hostEvent.ended then self:_pestHostEnd(field, hostEvent.ended, pestTillAtEnd) end\n', '        if hostEvent and hostEvent.ended then self:_pestHostEnd(field, field.hostCrop) end\n', 1)]),
    ('M4', 'the pest rules read lastCrop for the ended crop', 'SFS',
     [('        if hostEvent and hostEvent.ended then self:_pestHostEnd(field, hostEvent.ended, pestTillAtEnd) end\n', '        if hostEvent and hostEvent.ended then self:_pestHostEnd(field, field.lastCrop) end\n', 1)]),
    ('M5', 'the pest host rules run only with the disease setting on', 'SFS',
     [('        if hostEvent and hostEvent.ended then self:_pestHostEnd(field, hostEvent.ended, pestTillAtEnd) end\n', '        if hostEvent and hostEvent.ended and self.settings.diseasePressure then self:_pestHostEnd(field, hostEvent.ended) end\n', 1)]),
    ('M6', 'tillage classes combine by minimum, not product', 'PEST',
     [('        if w > 0 then f = f * (1 - w * (1 - F)) end\n', '        if F and w > 0 then f = math.min(f, 1 - w * (1 - F)) end\n', 1)]),
    ('M7', 'tillage per tick compounds (till x factor on every tick)', 'PEST',
     [('        field.pestCarryTill = math.min(before, self:_pestTillFactor(field))\n', '        field.pestCarryTill = before * self:_pestTillFactor(field)\n', 1)]),
    ('M8', 'the class factor read the wrong way round (w x F left, not 1 - w x (1 - F))', 'PEST',
     [('        if w > 0 then f = f * (1 - w * (1 - F)) end\n', '        if w > 0 then f = f * (1 - w * F) end\n', 1)]),
    ('M9', 'tillage before the host end is lost (a new carry starts at till 1)', 'PEST',
     [('    till = till or self:_pestTillFactor(field)\n', '    till = 1\n', 1)]),
    ('M9b', 'the till factor taken after the host step (a start in the same pass reset the shares)', 'SFS',
     [('        if hostEvent and hostEvent.ended then self:_pestHostEnd(field, hostEvent.ended, pestTillAtEnd) end\n', '        if hostEvent and hostEvent.ended then self:_pestHostEnd(field, hostEvent.ended) end\n', 1)]),
    ('M10', 'a host of another group uses up the carry-over', 'PEST',
     [('        local frac = SoilConstants.PEST_CARRY.OTHER_GROUP_FRACTION or 0.2\n        field.pestPressure = math.max(field.pestPressure or 0, eff * frac)\n', '        local frac = SoilConstants.PEST_CARRY.OTHER_GROUP_FRACTION or 0.2\n        field.pestPressure = math.max(field.pestPressure or 0, eff * frac)\n        SoilFertilitySystem._pestClearCarry(field)\n', 1)]),
    ('M11', 'a forage or catch-crop host counts as a pest host', 'PEST',
     [('function SoilFertilitySystem:_pestHostStart(field, crop)\n    if not field or crop == nil or SoilFertilitySystem._pestIsNonCrop(crop) then return end\n', 'function SoilFertilitySystem:_pestHostStart(field, crop)\n    if not field or crop == nil then return end\n', 1)]),
    ('M12', 'the insecticide gate misses the applyFertilizer branch', 'SFS',
     [('    local pestTreat = entry.pestReduction and self:_pestTreatable(field)\n', '    local pestTreat = entry.pestReduction\n', 1)]),
    ('M13', 'the insecticide gate misses the protection grant', 'SFS',
     [('    if kind == "insecticide" and not self:_pestTreatable(field) then return false end\n', '', 1)]),
    ('M14', 'the insecticide gate reads only hostLive (a crop sown today cannot be sprayed)', 'PEST',
     [('    return field.sownAfterEnd == true and not SoilFertilitySystem._pestIsNonCrop(field.sownCrop)\n', '    return false\n', 1)]),
    ('M15', 'the key oats only', 'CONST',
     [('        oat       = 0.7,   -- the base-game fruit name\n', '', 1)]),
    ('M16', 'decay per pass, not by elapsed days', 'SFS',
     [('    self:_pestCarryDecay(field, field._carryMonths)\n', '    self:_pestCarryDecay(field, 1 / ((g_currentMission.environment.daysPerPeriod) or 1))\n', 1)]),
    ('M17', 'no decay at all', 'SFS',
     [('    self:_pestCarryDecay(field, field._carryMonths)\n', '', 1)]),
    ('M18', 'growth on the pass where the host end waits for the combine (pendingEnd ignored)', 'SFS',
     [('        local hostGrows = hostCrop ~= nil and not (hostEvent and hostEvent.pendingEnd)\n', '        local hostGrows = hostCrop ~= nil\n', 1)]),
    ('M19', "growth gated on nothing (today's growth on bare ground)", 'SFS',
     [('        local hostGrows = hostCrop ~= nil and not (hostEvent and hostEvent.pendingEnd)\n', '        hostCrop = hostCrop or field.lastCrop or "none"\n        local hostGrows = true\n', 1)]),
    ('M20', 'growth multiplier from lastCrop, not the host', 'SFS',
     [('            local cropMult = pp.CROP_SUSCEPTIBILITY[string.lower(hostCrop)] or 1.0\n', "            local cropMult = pp.CROP_SUSCEPTIBILITY[string.lower(field.lastCrop or '')] or 1.0\n", 1)]),
    ('M21', 'no level rule', 'PEST',
     [('    if not field or field.hostLive ~= false then return end\n', '    if true then return end\n', 1)]),
    ('M22', 'the spatial pest spread ignores the host', 'SP',
     [('    local pestHost    = field.hostLive == nil or (', '    local pestHost    = true or (', 1)]),
    ('M23', 'maize share as the default 0.2', 'CONST',
     [('        maize = 0.5, potato = 0.5, beet = 0.4, cereal = 0.3, sunflower = 0.3,\n', '        maize = 0.2, potato = 0.5, beet = 0.4, cereal = 0.3, sunflower = 0.3,\n', 1)]),
    ('M24', 'the mulcher counts on every crop group', 'CONST',
     [('    MULCH_GROUPS = { maize = true, sorghum = true, sunflower = true, cotton = true },\n', '    MULCH_GROUPS = setmetatable({}, { __index = function() return true end }),\n', 1)]),
    ('M25', 'the host step runs inside the disease setting gate', 'SFS',
     [('    local hostEvent = self:_hostStep(fieldId, field)\n', '    local hostEvent = (self.settings.diseasePressure and self:_hostStep(fieldId, field)) or {}\n', 1)]),
    ('M26', 'a new carry-over always replaces the old one (not the larger effective amount)', 'PEST',
     [('    if amount * till > self:_pestCarryEffective(field) then\n', '    if true then\n', 1)]),
    ('M27', 'the old floor of 0.5 points', 'CONST',
     [('    DROP_BELOW = 0.05,\n', '    DROP_BELOW = 0.5,\n', 1)]),
    ('M28', "the insecticide protection always ends at a host end (also the new crop's)", 'PEST',
     [('    if not forNewCrop then field.insecticideDaysLeft = 0 end\n', '    field.insecticideDaysLeft = 0\n', 1)]),
    ('M30', 'the protection kept for any crop sown after the cut (also a spray on the old crop)', 'PEST',
     [('        and field.pestSowDay ~= nil and field.insecticideGrantDay >= field.pestSowDay\n', '\n', 1)]),
    ('M31', "the mulcher gate reads the carry-over's group, not the stalks in the ground", 'PEST',
     [('    local stalks = (field.hostLive == true) and field.hostCrop or field.lastCrop\n', '    local stalks = field.pestCarryGroup == "maize" and "MAIZE" or ((field.hostLive == true) and field.hostCrop or field.lastCrop)\n', 1)]),
    ('M32', 'the level rule makes a carry-over from grass', 'PEST',
     [('    if SoilFertilitySystem._pestIsNonCrop(field.lastCrop) then\n', '    if false then\n', 1)]),
    ('M29', 'getFieldInfo gives the carry amount without the tillage factor', 'SFS',
     [('        pestCarry = self:_pestCarryEffective(field),\n', '        pestCarry = field.pestCarryAmount or 0,\n', 1)]),
    ('M33', 'no repaint of the pest map at a host end', 'SFS',
     [('            self:_pestRepaintMap(fieldId, field)\n', '', 1)]),
    ('M34', 'grant and sowing compared by whole days', 'PEST',
     [('    return self:_currentMonotonicDay() + math.max(0, math.min(1, dayTime / 86400000))\n', '    return self:_currentMonotonicDay()\n', 1)]),
    ('M35', 'the spatial pest spread runs under grass', 'SP',
     [('    local pestHost    = field.hostLive == nil or (field.hostLive == true and not nonCrop\n', '    local pestHost    = field.hostLive == nil or (field.hostLive == true\n', 1)]),
    ('M36', "a grass host end leaves its pressure to the level rule (a carry-over of lastCrop's group)", 'PEST',
     [('        if (field.pestPressure or 0) > 0 then SoilFertilitySystem._pestZero(field) end\n', '', 1)]),
    ('M37', 'insecticide after a catch-crop sowing works', 'PEST',
     [('    return field.sownAfterEnd == true and not SoilFertilitySystem._pestIsNonCrop(field.sownCrop)\n', '    return field.sownAfterEnd == true\n', 1)]),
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
