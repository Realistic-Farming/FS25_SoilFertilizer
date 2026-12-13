#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1210 disease carry-over (no growth without a host, inoculum records, burial, the fungicide gate): does the bar catch the wrong fixes?

45 mutants, each a plausible wrong version, and each must send SF-A3-disease_carry_spec_test.lua RED:

  D1  growth without a host (the development rule)                                     A1
  D2  rotationMult kept in the growth                                                  A2
  D3  crop multiplier from the last harvest                                            A2
  D4  record identity = any named disease                                              A4
  D5  record = pressure on the last pass (a late spray cleans the stubble)             A11f
  D6  fungicide protection stops the inoculum term                                     A11b
  D7  records turned into pressure at sowing                                           A10k
  D8  inoculum term without season and dry scaling                                     A10, A10b
  D9  S above the stability bound (0.12)                                               A10, A22
  D10  no hybrid cooldown at host end                                                  A24
  D11  planner ignores the standing crop                                               A25
  D12  burial per tick as share x A + (1 - share)                                      A7
  D13  burial only while no host is stored                                             A8
  D14  decay per pass without elapsed days                                             A6
  D15  fungicide gate not in _grantCropProtection                                      A12b
  D16  fungicide gate only in the dialog (not in onFungicideApplied)                   A12
  D17  gate on hostLive only (a fresh crop cannot be sprayed)                          A12g
  D18  gate on sownCrop without sownAfterEnd                                           A12h
  D19  gate on sownCrop (a map-planted crop of a new career cannot be sprayed)         A27
  D20  FHB link through the maize record's identity                                    A10h, A10i
  D21  cells keep spreading on bare ground                                             A21
  D22  boundary seeding without a host                                                 A21b
  D23  old save zeroes a standing crop (nil read as no host)                           A27d
  D24  growth continues while the host end is deferred                                 A28
  D25  host end in onHarvest (per cut)                                                 A5, A26
  D26  a per-call effect in onHarvest (snapshot write)                                 A26
  D27  the bus ignores the snapshot                                                    A5b
  D28  level rule only with the setting on before (no record after a toggle)           A18b
  D29  first record takes a frozen spell (clock set at the record, not by the driver)  A6e
  D30  an end and a start in one pass lose the burial                                  A8c
  D31  S records buried too                                                            A7b
  D32  ergot as an ordinary residue record                                             A7f
  D33  save drops the records' crop                                                    A19b
  D34  an end and a start in one pass lose the peak                                    A8d
  D35  every record marked scouted when any disease was scouted                        A4c
  D36  host end inside the disease setting gate                                        A18c
  D37  host start zeroes protection bought after the sowing                            A10l, A27e
  D39  the host end drops protection bought for the new crop                           A5h
  D40  fungicide accepted on a cut host crop                                           A12i, A12k
  D41  inoculum line shown with disease off                                            A12j
  D42  any fruit's cut counts as the host's cut                                        A5j
  D44  a pass with no read drops the cut deferral                                      A12m
  D45  a cover crop sowing opens the fungicide gate                                    A12l
  D46  a cut of another fruit defers the host on a pass with no read                   A12p
  D47  a crop ploughed in before its host start keeps the gate open                    A12o

Each mutant is a wrong build named in the spec's wrong-build table (section 9) or a
review finding. SELECT runs the two #1210 bars on the shared world file; the bar named
here must go red.

Selection: run-tests.mjs --loads tools/test/lua/SF-A3-host_world.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_a3_disease_carry.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-A3-disease_carry_spec_test.lua'
SELECT = ['--loads', 'tools/test/lua/SF-A3-host_world.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "DC": os.path.join(ROOT, *['src', 'carry', 'DiseaseCarry.lua']),
    "SFS": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "HS": os.path.join(ROOT, *['src', 'carry', 'HostStep.lua']),
    "SP": os.path.join(ROOT, *['src', 'SpatialPressures.lua']),
    "NC": os.path.join(ROOT, *['src', 'NeighbourCrossing.lua']),
    "CONST": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('D1', 'growth without a host (the development rule)', 'SFS',
     [('        local growing = field.hostLive == true and not hostEvent.pendingEnd', '        local growing = true', 1)]),
    ('D2', 'rotationMult kept in the growth', 'SFS',
     [('                growth = (baseRate * cm.growthMult * seasonMult * cropMult * tunDis * diffMult * soilMult * dryMult) + rainBonus', '                growth = (baseRate * cm.growthMult * seasonMult * cropMult * tunDis * diffMult * soilMult * dryMult * (self.settings.cropRotation and SoilDiseaseSystem.rotationMult(field) or 1.0)) + rainBonus', 1)]),
    ('D3', 'crop multiplier from the last harvest', 'SFS',
     [('            local cropMult = dp.CROP_SUSCEPTIBILITY[field.hostCrop or ""] or 1.0', '            local cropMult = dp.CROP_SUSCEPTIBILITY[string.lower(field.lastCrop or "")] or 1.0', 1)]),
    ('D4', 'record identity = any named disease', 'DC',
     [('    if def ~= nil and (def.cls == "R" or def.cls == "S") then return activeDisease end', '    if activeDisease ~= nil then return activeDisease end', 1)]),
    ('D5', 'record = pressure on the last pass (a late spray cleans the stubble)', 'DC',
     [('    local amount = math.max(peak or field.hostPeak or 0, field.diseasePressure or 0)\n    self:_diseaseRecordsFor', '    local amount = field.diseasePressure or 0\n    self:_diseaseRecordsFor', 1)]),
    ('D6', 'fungicide protection stops the inoculum term', 'SFS',
     [('            local inocTerm = SoilConstants.DISEASE_CARRY.S * inoculum * seasonMult * dryMult', '            local inocTerm = ((field.fungicideDaysLeft or 0) > 0) and 0 or SoilConstants.DISEASE_CARRY.S * inoculum * seasonMult * dryMult', 1)]),
    ('D7', 'records turned into pressure at sowing', 'DC',
     [('function SoilFertilitySystem:_diseaseHostStart(field)\n    field.hsFruit', 'function SoilFertilitySystem:_diseaseHostStart(field)\n    for _, r in ipairs(field.carryRecords or {}) do field.diseasePressure = (field.diseasePressure or 0) + r.amount end\n    field.hsFruit', 1)]),
    ('D8', 'inoculum term without season and dry scaling', 'SFS',
     [('            local inocTerm = SoilConstants.DISEASE_CARRY.S * inoculum * seasonMult * dryMult', '            local inocTerm = SoilConstants.DISEASE_CARRY.S * inoculum', 1)]),
    ('D9', 'S above the stability bound (0.12)', 'CONST',
     [('    S             = 0.09,', '    S             = 0.12,', 1)]),
    ('D10', 'no hybrid cooldown at host end', 'DC',
     [('        HybridStrains.beginCooldown(field, currentDay, (env and env.daysPerPeriod) or 1)', '        local _ = env', 1)]),
    ('D11', 'planner ignores the standing crop', 'DC',
     [('    if ground ~= nil then\n        local amount = math.max(field.hostPeak or 0, field.diseasePressure or 0)', '    if false then\n        local amount = math.max(field.hostPeak or 0, field.diseasePressure or 0)', 1)]),
    ('D12', 'burial per tick as share x A + (1 - share)', 'DC',
     [('            rec.avail = math.min(rec.avail or 1, SoilFertilitySystem._carryAvail(def, s))', '            rec.avail = (rec.avail or 1) * (0.001 * SoilFertilitySystem._carryAvail(def, 0.05) + 0.999)', 1)]),
    ('D13', 'burial only while no host is stored', 'DC',
     [('    if type(recs) ~= "table" or #recs == 0 then return end\n    local s = self:_tillSurface(field)', '    if type(recs) ~= "table" or #recs == 0 or field.hostLive == true then return end\n    local s = self:_tillSurface(field)', 1), ('    local def = SoilFertilitySystem._carryDef(id)\n    if def == nil or def.cls == "L"', '    surface = 1\n    local def = SoilFertilitySystem._carryDef(id)\n    if def == nil or def.cls == "L"', 1)]),
    ('D14', 'decay per pass without elapsed days', 'DC',
     [('    local months = field._carryMonths or 0', '    local months = ((field._carryMonths or 0) > 0) and 1 or 0', 1)]),
    ('D15', 'fungicide gate not in _grantCropProtection', 'SFS',
     [('    if kind == "fungicide" and not self:_diseaseHostAllowsTreatment(field) then return false end\n', '', 1)]),
    ('D16', 'fungicide gate only in the dialog (not in onFungicideApplied)', 'SFS',
     [('    -- #1210: no crop, nothing to protect. A fungicide does not clean the inoculum.\n    if not self:_diseaseHostAllowsTreatment(field) then return end\n', '', 1)]),
    ('D17', 'gate on hostLive only (a fresh crop cannot be sprayed)', 'DC',
     [('    if field.hostLive == false and field.sownAfterEnd ~= true then return false end', '    if field.hostLive == false then return false end', 1)]),
    ('D18', 'gate on sownCrop without sownAfterEnd', 'DC',
     [('    if field.hostLive == false and field.sownAfterEnd ~= true then return false end', '    if field.hostLive == false and field.sownCrop == nil then return false end', 1)]),
    ('D19', 'gate on sownCrop (a map-planted crop of a new career cannot be sprayed)', 'DC',
     [('    if field == nil then return true end\n    if field.hostLive == false', '    if field == nil then return true end\n    if field.sownCrop == nil then return false end\n    if field.hostLive == false', 1)]),
    ('D20', "FHB link through the maize record's identity", 'DC',
     [('    if crop ~= nil and SoilConstants.DISEASE_CARRY.FHB_SOURCES[SoilFertilitySystem._carryCanon(crop)] then\n', '    if false then\n', 1)]),
    ('D21', 'cells keep spreading on bare ground', 'SP',
     [('    local diseaseHost = field.hostLive == true and not (field._hostEvent and field._hostEvent.pendingEnd)', '    local diseaseHost = true', 1)]),
    ('D22', 'boundary seeding without a host', 'NC',
     [('    if field.hostLive ~= true or (field._hostEvent and field._hostEvent.pendingEnd) then return 0 end\n', '', 1)]),
    ('D23', 'old save zeroes a standing crop (nil read as no host)', 'DC',
     [('    if field.hostLive ~= false or (field.diseasePressure or 0) <= 0 then return end', '    if field.hostLive == true or (field.diseasePressure or 0) <= 0 then return end', 1)]),
    ('D24', 'growth continues while the host end is deferred', 'SFS',
     [('        local growing = field.hostLive == true and not hostEvent.pendingEnd', '        local growing = field.hostLive == true', 1)]),
    ('D25', 'host end in onHarvest (per cut)', 'SFS',
     [('            cutField.cutSincePass = true\n', '            cutField.cutSincePass = true\n            cutField.diseasePressure = 0\n', 1)]),
    ('D26', 'a per-call effect in onHarvest (snapshot write)', 'SFS',
     [('            cutField.cutSincePass = true\n', '            cutField.cutSincePass = true\n            cutField.hsFruit = "wheat"\n', 1)]),
    ('D27', 'the bus ignores the snapshot', 'SFS',
     [('        if desc and desc.name and string.lower(desc.name) == field.hsFruit then snap = field end', '        local _ = desc', 1)]),
    ('D28', 'level rule only with the setting on before (no record after a toggle)', 'DC',
     [('    self:_diseaseRecordsFor(field, crop, field.diseasePressure, field.activeDisease, field.diseaseDiscovered)\n    self:_diseaseClearField(field)\n    SoilLogger.debug("[A3] disease level rule', '    self:_diseaseClearField(field)\n    SoilLogger.debug("[A3] disease level rule', 1)]),
    ('D29', 'first record takes a frozen spell (clock set at the record, not by the driver)', 'SFS',
     [('    self:_carryElapsedMonths(field)\n    self:_diseaseCarryDecay(field)   -- #1210 rule 1', '    self:_diseaseCarryDecay(field)   -- #1210 rule 1', 1), ('    local hostEvent = self:_hostStep(fieldId, field)\n', '    local hostEvent = self:_hostStep(fieldId, field)\n    self:_carryElapsedMonths(field); self:_diseaseCarryDecay(field)\n', 1)]),
    ('D30', 'an end and a start in one pass lose the burial', 'SFS',
     [('self:_diseaseHostEnd(fieldId, field, hostEvent.ended, currentDay, tillSurfaceAtEnd, hostPeakAtEnd)', 'self:_diseaseHostEnd(fieldId, field, hostEvent.ended, currentDay, nil, hostPeakAtEnd)', 1)]),
    ('D31', 'S records buried too', 'DC',
     [('    if def == nil or def.cls ~= "R" then return 1 end', '    if def == nil then return 1 end', 1)]),
    ('D32', 'ergot as an ordinary residue record', 'DC',
     [('    if def.buriedDead then return s end\n', '', 1)]),
    ('D33', "save drops the records' crop", 'DC',
     [('        setXMLString(xmlFile, p .. "Crop", rec.crop or "")\n', '', 1)]),
    ('D34', 'an end and a start in one pass lose the peak', 'SFS',
     [('self:_diseaseHostEnd(fieldId, field, hostEvent.ended, currentDay, tillSurfaceAtEnd, hostPeakAtEnd)', 'self:_diseaseHostEnd(fieldId, field, hostEvent.ended, currentDay, tillSurfaceAtEnd, nil)', 1)]),
    ('D35', 'every record marked scouted when any disease was scouted', 'DC',
     [('self:_diseaseAddRecord(field, id, crop, amount, seen == true and id == activeDisease, surface)', 'self:_diseaseAddRecord(field, id, crop, amount, seen, surface)', 1)]),
    ('D36', 'host end inside the disease setting gate', 'SFS',
     [('    if hostEvent.ended then\n        self:_diseaseHostEnd(fieldId, field, hostEvent.ended, currentDay, tillSurfaceAtEnd, hostPeakAtEnd)\n    end\n', '    if hostEvent.ended and self.settings.diseasePressure then\n        self:_diseaseHostEnd(fieldId, field, hostEvent.ended, currentDay, tillSurfaceAtEnd, hostPeakAtEnd)\n    end\n', 1)]),
    ('D37', 'host start zeroes protection bought after the sowing', 'DC',
     [('function SoilFertilitySystem:_diseaseHostStart(field)\n    field.hsFruit', 'function SoilFertilitySystem:_diseaseHostStart(field)\n    field.fungicideDaysLeft = 0\n    field.hsFruit', 1)]),
    ('D39', 'the host end drops protection bought for the new crop', 'DC',
     [('    if field.sownAfterEnd ~= true then field.fungicideDaysLeft = 0 end', '    field.fungicideDaysLeft = 0', 1)]),
    ('D40', 'fungicide accepted on a cut host crop', 'DC',
     [('    if field.hostLive == true and field.cutThisHost == true and field.sownAfterCut ~= true then\n', '    if false then\n', 1)]),
    ('D41', 'inoculum line shown with disease off', 'DC',
     [('    if self.settings ~= nil and self.settings.diseasePressure == false then return nil end\n', '', 1)]),
    ('D42', "any fruit's cut counts as the host's cut", 'SFS',
     [('                if cutDesc and cutDesc.name and string.lower(cutDesc.name) == cutField.hostCrop then', '                if cutDesc and cutDesc.name then', 1)]),
    ('D44', 'a pass with no read drops the cut deferral', 'HS',
     [('        if cutSince and field.hostLive == true and field.cutThisHost == true then\n            ev.pendingEnd = true', '        if false then\n            ev.pendingEnd = true', 1)]),
    ('D45', 'a cover crop sowing opens the fungicide gate', 'SFS',
     [('    if seedsFruitType and g_fruitTypeManager and self:_hostCanBe(seedsFruitType) then', '    if seedsFruitType and g_fruitTypeManager then', 1)]),
    ('D46', 'a cut of another fruit defers the host on a pass with no read', 'HS',
     [('        if cutSince and field.hostLive == true and field.cutThisHost == true then', '        if cutSince and field.hostLive == true then', 1)]),
    ('D47', 'a crop ploughed in before its host start keeps the gate open', 'HS',
     [('        if sf == nil or (sf.living or 0) <= 0 then field.sownAfterEnd = false end', '        local _ = sf', 1)]),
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
