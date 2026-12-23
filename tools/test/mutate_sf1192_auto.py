#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1192 AUTO over standing soybean or pea: N-only, organic and NPK products pause; mineral P/K doses to P and K; a helper stops: does the bar catch the wrong fixes?

24 mutants, each a plausible wrong version, and each must send SF-1192-legume_auto_test.lua RED:

  M1  the witness never marks standing ground                                       A1, B1, D3, J1
  M2  TargetApplication does not pass the standing test to the witness              B1, D3
  M3  state 1 (sown, not up) counts as standing                                     A1, F soybean state 1
  M4  the pause comes after the priming return                                      C1, B1
  M5  the pause keeps the anchor                                                    C5
  M6  the N need is 0 but N still sets the dose (bindCoefs.N kept)                  D3, D4
  M7  the N need is kept over standing soybean (only the build zeroes it)           D3
  M8  every N product pauses, MAP and DAP too                                       D1, E20
  M9  only N-only products pause (A2 as first sent): organic and NPK products dose  E DIGESTATE, E LIQUIDFERTILIZER
  M10  the classify step counts N short on an exempt pass                           G2, G5
  M11  the outcome carries no marker                                                D8, G5, I11
  M12  the helper is left to the two-cycle guard                                    J1
  M13  the helper stop uses the boundary message                                    J2
  M14  the N-fixing message class is never registered                               J1, J4
  M15  a dosed pass (not only a refusal) stops the helper                           J7
  M16  the reason is a no-crop reason: the manual hint shows                        I4, I14
  M17  the note never shows                                                         I3, I7
  M18  the note shows on the final result                                           I10
  M19  the N row stays on an exempt outcome                                         I11
  M20  the pause line falls to the generic text                                     I2
  M21  the reason is missing from the display order: no surface names it            B11, I2
  M22  the pause names no field or crop                                             B3
  M23  a cut or withered cell still marks the width                                 F soybean withered, F soybean cut
  M24  the N-fixing stop leaves the guard's counted refusal set                     J1b

Each mutant is one wrong build the spec names (pause after the reprime return, keep the
N coefficient in the dose, pause every N product, pause only N-only products, state 1
counted as standing, the helper left to the two-cycle guard, the reason in the no-crop
set) or one wiring step removed. The selection is every test that can see the four
files.

Selection: run-tests.mjs --loads src/target/TargetApplication.lua --loads src/target/TargetFootprint.lua --loads src/target/TargetNutrientCore.lua --loads src/ui/SoilHUD.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1192_auto.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1192-legume_auto_test.lua'
SELECT = ['--loads', 'src/target/TargetApplication.lua', '--loads', 'src/target/TargetFootprint.lua', '--loads', 'src/target/TargetNutrientCore.lua', '--loads', 'src/ui/SoilHUD.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "TA": os.path.join(ROOT, *['src', 'target', 'TargetApplication.lua']),
    "FP": os.path.join(ROOT, *['src', 'target', 'TargetFootprint.lua']),
    "CORE": os.path.join(ROOT, *['src', 'target', 'TargetNutrientCore.lua']),
    "HUD": os.path.join(ROOT, *['src', 'ui', 'SoilHUD.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the witness never marks standing ground', 'FP',
     [('verdict.nExempt = true', 'verdict.nExempt = nil', 1)]),
    ('M2', 'TargetApplication does not pass the standing test to the witness', 'TA',
     [('        nExemptFor = TA.nExemptFor,\n', '', 1)]),
    ('M3', 'state 1 (sown, not up) counts as standing', 'TA',
     [('NExempt.isStanding(desc, growthState) == true', '(NExempt.isStanding(desc, growthState) == true or (NExempt.isExemptCropName(desc and desc.name) and growthState == 1))', 1)]),
    ('M4', 'the pause comes after the priming return', 'TA',
     [('    local nExempt = verdict.accepted == true and verdict.nExempt == true\n    if nExempt and TA.nFixingPauses(profile) then', '    local nExempt = verdict.accepted == true and verdict.nExempt == true\n    if nExempt and TA.nFixingPauses(profile) and not reprime then', 1)]),
    ('M5', 'the pause keeps the anchor', 'TA',
     [('{ C.REASON.N_FIXING_CROP }, { clearAnchor = true,', '{ C.REASON.N_FIXING_CROP }, { clearAnchor = false,', 1)]),
    ('M6', 'the N need is 0 but N still sets the dose (bindCoefs.N kept)', 'TA',
     [('        bindCoefs = { N = 0, P = coefs.P, K = coefs.K }', '        bindCoefs = (build and { N = 0, P = coefs.P, K = coefs.K }) or coefs', 1)]),
    ('M7', 'the N need is kept over standing soybean (only the build zeroes it)', 'TA',
     [('    if build or nExempt then\n        needs.N = 0', '    if build or nExempt then\n        needs.N = build and 0 or needs.N', 1)]),
    ('M8', 'every N product pauses, MAP and DAP too', 'TA',
     [('    return not TA.isBuildProduct(profile)\nend', '    return true\nend', 1)]),
    ('M9', 'only N-only products pause (A2 as first sent): organic and NPK products dose', 'TA',
     [('    return not TA.isBuildProduct(profile)\nend', '    return not ((C.finite(profile.P) and profile.P > 0) or (C.finite(profile.K) and profile.K > 0))\nend', 1)]),
    ('M10', 'the classify step counts N short on an exempt pass', 'TA',
     [('local counted = not ((plan.build or plan.nExempt) and n == "N")', 'local counted = not (plan.build and n == "N")', 1)]),
    ('M11', 'the outcome carries no marker', 'TA',
     [('    if plan.nExempt then reasons[#reasons + 1] = C.REASON.N_FIXING_CROP end\n', '', 1)]),
    ('M12', 'the helper is left to the two-cycle guard', 'TA',
     [('stop = self:updateGuard(st, sprayer, plan, primaryProgress(sprayer)) or nFixing', 'stop = self:updateGuard(st, sprayer, plan, primaryProgress(sprayer))', 1)]),
    ('M13', 'the helper stop uses the boundary message', 'TA',
     [('    if nFixing then\n        class, hostKey = self.aiNFixingMessageClass, "sf_target_ai_n_fixing_host"\n', '    if false then\n        class, hostKey = self.aiNFixingMessageClass, "sf_target_ai_n_fixing_host"\n', 1)]),
    ('M14', 'the N-fixing message class is never registered', 'TA',
     [('TA.registerMessageClass(mgr, TA.AI_MESSAGE_N_FIXING_NAME, SoilTargetNFixingAIMessage) then', 'false then', 1)]),
    ('M15', 'a dosed pass (not only a refusal) stops the helper', 'TA',
     [('nFixing = plan.refused == true and TA.hasNFixingReason(plan)', 'nFixing = TA.hasNFixingReason(plan) or plan.nExempt == true', 1)]),
    ('M16', 'the reason is a no-crop reason: the manual hint shows', 'HUD',
     [('SoilHUD.TARGET_NO_CROP = { UNSUPPORTED_CROP = true, BARE_GROUND = true }', 'SoilHUD.TARGET_NO_CROP = { UNSUPPORTED_CROP = true, BARE_GROUND = true, N_FIXING_CROP = true }', 1)]),
    ('M17', 'the note never shows', 'HUD',
     [('        elseif reason == "N_FIXING_CROP" and not final then', '        elseif false then', 1)]),
    ('M18', 'the note shows on the final result', 'HUD',
     [('        elseif reason == "N_FIXING_CROP" and not final then', '        elseif reason == "N_FIXING_CROP" then', 1)]),
    ('M19', 'the N row stays on an exempt outcome', 'HUD',
     [('    local noNRow = build or SoilHUD.hasNFixingReason(r)', '    local noNRow = build', 1)]),
    ('M20', 'the pause line falls to the generic text', 'HUD',
     [('    N_FIXING_CROP               = { line = "sf_tgt_r_n_fixing", tone = "paused" },\n', '', 1)]),
    ('M21', 'the reason is missing from the display order: no surface names it', 'CORE',
     [('    "N_FIXING_CROP", "BARE_GROUND",', '    "BARE_GROUND",', 1)]),
    ('M22', 'the pause names no field or crop', 'TA',
     [('            geometry = geometry, fieldId = verdict.farmlandId, fruitIndex = verdict.fruitIndex,\n            cropKey = verdict.cropKey })', '            geometry = geometry })', 1)]),
    ('M23', 'a cut or withered cell still marks the width', 'FP',
     [('if living and ck and opts.nExemptFor ~= nil', 'if ck and opts.nExemptFor ~= nil', 1)]),
    ('M24', "the N-fixing stop leaves the guard's counted refusal set", 'TA',
     [('        if nFixing then st.guard = { key = nil, blocked = false } end\n', '', 1)]),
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
