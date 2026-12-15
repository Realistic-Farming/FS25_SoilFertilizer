#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Rate keys register only with a fertilizer applicator: does the bar catch the wrong fixes?

26 mutants, each a plausible wrong version, and each must send SF-rate_keys_applicator_only_test.lua RED:

  M1  rate up ungated                                                   rate up stays in a tractor
  M2  rate down ungated                                                 rate down stays
  M3  auto rate ungated                                                 auto stays
  M4  variable rate ungated                                             variable rate stays
  M5  applicator = any vehicle                                          a tractor counts
  M6  the driven vehicle only (no implement scan)                       a towed spreader is missed
  M7  the implement scan only                                           a self-propelled sprayer is missed
  M8  first level of implements only                                    a spreader two joints down is missed
  M9  nil vehicle answers true                                          on foot, the predicate says yes
  M10  gate put on the settings key instead                             settings vanishes in a tractor
  M11  gate put on the HUD toggle too                                   the HUD toggle vanishes in a tractor
  M12  gate inverted                                                    keys only without an applicator
  M13  variable rate takes the applicator test                          a manure spreader shows a dead variable rate row
  M14  hasSensorVehicle always true                                     the variable rate row in every vehicle
  M15  hasSensorVehicle inverted                                        the row only where the handler cannot act
  M16  no rebuild request                                               an attach with no engine rebuild leaves the keys missing
  M17  compare with the last sample, not the registered set             detach and re-attach in one interval: no request
  M18  request again while the rebuild is pending                       a request twice a second
  M19  no half-second throttle                                          the scan runs every frame and requests at once
  M20  the check never called from update                               the rebuild request never runs
  M21  rateKeysPresent does not record the registered answer            no comparison possible: never requests
  M22  variable rate answer left out of the comparison                  a change of the sensor answer alone requests nothing
  M23  a rebuild does not clear the earlier request                     the same wanted set later requests nothing
  M24  passenger guard removed                                          a passenger asks for a rebuild of the driver's vehicle
  M25  both answers required before comparing                           without SF_VARIABLE_RATE the rate keys never ask
  M26  the check uses the applicator test for the variable rate answer  a manure spreader asks for a rebuild at every check

M1 to M4 drop the gate from one key each; M5 to M9 break hasPlayerApplicator; M10 and
M11 gate the wrong keys; M12 inverts the gate; M13 to M15 break the variable rate key's
own test; M16 to M26 break the rebuild request of _updateRateKeyPresence.

Selection: run-tests.mjs --loads src/utils/SoilContextInput.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_rate_keys_applicator_only.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-rate_keys_applicator_only_test.lua'
SELECT = ['--loads', 'src/utils/SoilContextInput.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "SFM": os.path.join(ROOT, *['src', 'SoilFertilityManager.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'rate up ungated', 'SFM',
     [('"rateUpEventId",               SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip', '"rateUpEventId",               nil, sfShowOnCabStrip', 1)]),
    ('M2', 'rate down ungated', 'SFM',
     [('"rateDownEventId",             SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip', '"rateDownEventId",             nil, sfShowOnCabStrip', 1)]),
    ('M3', 'auto rate ungated', 'SFM',
     [('"toggleAutoEventId",           SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip', '"toggleAutoEventId",           nil, sfShowOnCabStrip', 1)]),
    ('M4', 'variable rate ungated', 'SFM',
     [('"variableRateEventId",         SoilFertilityManager.variableRateKeyPresent, sfShowOnCabStrip', '"variableRateEventId",         nil, sfShowOnCabStrip', 1)]),
    ('M5', 'applicator = any vehicle', 'SFM',
     [('    local v = getPlayerVehicle()\n    if v == nil then return false end\n    if SoilFertilityManager.isFertilizerApplicator(v) then return true end\n    return scanImpls(v) ~= nil\n', '    local v = getPlayerVehicle()\n    return v ~= nil\n', 1)]),
    ('M6', 'the driven vehicle only (no implement scan)', 'SFM',
     [('    local v = getPlayerVehicle()\n    if v == nil then return false end\n    if SoilFertilityManager.isFertilizerApplicator(v) then return true end\n    return scanImpls(v) ~= nil\n', '    local v = getPlayerVehicle()\n    if v == nil then return false end\n    if SoilFertilityManager.isFertilizerApplicator(v) then return true end\n    return false\n', 1)]),
    ('M7', 'the implement scan only', 'SFM',
     [('    local v = getPlayerVehicle()\n    if v == nil then return false end\n    if SoilFertilityManager.isFertilizerApplicator(v) then return true end\n    return scanImpls(v) ~= nil\n', '    local v = getPlayerVehicle()\n    if v == nil then return false end\n    return scanImpls(v) ~= nil\n', 1)]),
    ('M8', 'first level of implements only', 'SFM',
     [('            local found = scanImpls(obj)\n            if found then return found end\n', '', 1)]),
    ('M9', 'nil vehicle answers true', 'SFM',
     [('    local v = getPlayerVehicle()\n    if v == nil then return false end\n    if SoilFertilityManager.isFertilizerApplicator(v) then return true end\n    return scanImpls(v) ~= nil\n', '    local v = getPlayerVehicle()\n    if v == nil then return true end\n    if SoilFertilityManager.isFertilizerApplicator(v) then return true end\n    return scanImpls(v) ~= nil\n', 1)]),
    ('M10', 'gate put on the settings key instead', 'SFM',
     [('"rateUpEventId",               SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip', '"rateUpEventId",               nil, sfShowOnCabStrip', 1), ('"vehicleSettingsPanelEventId", sfHasSettingsPanel,  sfShowOnCabStrip', '"vehicleSettingsPanelEventId", SoilFertilityManager.rateKeysPresent,  sfShowOnCabStrip', 1)]),
    ('M11', 'gate put on the HUD toggle too', 'SFM',
     [('"vehicleHUDEventId",           sfOwnsHudKeys,       sfShowOnCabStrip', '"vehicleHUDEventId",           SoilFertilityManager.rateKeysPresent,       sfShowOnCabStrip', 1)]),
    ('M12', 'gate inverted', 'SFM',
     [('    local yes = SoilFertilityManager.hasPlayerApplicator()\n', '    local yes = not SoilFertilityManager.hasPlayerApplicator()\n', 1)]),
    ('M13', 'variable rate takes the applicator test', 'SFM',
     [('"variableRateEventId",         SoilFertilityManager.variableRateKeyPresent, sfShowOnCabStrip', '"variableRateEventId",         SoilFertilityManager.rateKeysPresent, sfShowOnCabStrip', 1)]),
    ('M14', 'hasSensorVehicle always true', 'SFM',
     [('    return getSensorVehicle() ~= nil\n', '    return true\n', 1)]),
    ('M15', 'hasSensorVehicle inverted', 'SFM',
     [('    return getSensorVehicle() ~= nil\n', '    return getSensorVehicle() == nil\n', 1)]),
    ('M16', 'no rebuild request', 'SFM',
     [('        root:requestActionEventUpdate()\n', '', 1)]),
    ('M17', 'compare with the last sample, not the registered set', 'SFM',
     [('    if (regA == nil or a == regA) and (regS == nil or sv == regS) then\n', '    local same = (a == self._lastA and sv == self._lastS)\n    self._lastA, self._lastS = a, sv\n    if same or self._lastSeen == nil then\n        self._lastSeen = true\n', 1)]),
    ('M18', 'request again while the rebuild is pending', 'SFM',
     [('    if self._rateKeyAsked == want then return end\n', '', 1)]),
    ('M19', 'no half-second throttle', 'SFM',
     [('    if self._rateKeyTimer < 500 then return end\n', '', 1)]),
    ('M20', 'the check never called from update', 'SFM',
     [('    self:_updateRateKeyPresence(dt)\n', '', 1)]),
    ('M21', 'rateKeysPresent does not record the registered answer', 'SFM',
     [('        owner._rateKeysRegistered = yes\n', '', 1)]),
    ('M22', 'variable rate answer left out of the comparison', 'SFM',
     [('    if (regA == nil or a == regA) and (regS == nil or sv == regS) then\n', '    if (regA == nil or a == regA) then\n', 1)]),
    ('M23', 'a rebuild does not clear the earlier request', 'SFM',
     [('        owner._rateKeyAsked = nil  -- a rebuild ran: an earlier request is answered\n', '', 2)]),
    ('M24', 'passenger guard removed', 'SFM',
     [('    if type(v.getIsEnteredForInput) == "function" and not v:getIsEnteredForInput() then return end\n', '', 1)]),
    ('M25', 'both answers required before comparing', 'SFM',
     [('    if regA == nil and regS == nil then return end\n', '    if regA == nil or regS == nil then return end\n', 1)]),
    ('M26', 'the check uses the applicator test for the variable rate answer', 'SFM',
     [('    local sv = SoilFertilityManager.hasSensorVehicle()\n', '    local sv = SoilFertilityManager.hasPlayerApplicator()\n', 1)]),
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
