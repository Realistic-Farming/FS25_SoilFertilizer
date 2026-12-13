#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The AUTO helper stop on ground with no crop says unplanted ground (#1207): does the bar catch the wrong fixes?

12 mutants, each a plausible wrong version, and each must send SF-73-target_entry_point_test.lua RED:

  M1  the stop never picks the bare ground class                           E6.6
  M2  every stop picks the bare ground class                               E6.11, E6.13
  M3  any refusal that carries bare ground picks it, not the named reason  E6.11, E6.13
  M4  the bare ground class reads the general key                          E6.6
  M5  the host notice always carries the general line                      E6.17
  M6  the bare ground class is never registered                            E6.6, E6.7
  M7  the bare ground class registers first (wrong index order)            E6.7
  M8  the fallback host notice is skipped for bare ground                  E6.17
  M9  the bare line unless access is denied (mixed field still gets it)    E6.13
  M10  the bare line only when it is the first reason listed               E6.9
  M11  the bare line only when it is the only reason                       E6.9
  M12  no fall-through to the general class when only it is registered     E6.14

Each mutant undoes one part of the stop-reason choice or the second message class. The
bar drives the real stop from a WorkArea tick.

Selection: run-tests.mjs --loads src/target/TargetApplication.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_1207_auto_stop_bare_ground.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-73-target_entry_point_test.lua'
SELECT = ['--loads', 'src/target/TargetApplication.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "TA": os.path.join(ROOT, *['src', 'target', 'TargetApplication.lua']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'the stop never picks the bare ground class', 'TA',
     [('function TA.stopsOnBareGround(plan)\n    return plan ~= nil and C.primaryReason({ reasons = plan.reasons }) == C.REASON.BARE_GROUND\nend', 'function TA.stopsOnBareGround(plan)\n    return false\nend', 1)]),
    ('M2', 'every stop picks the bare ground class', 'TA',
     [('function TA.stopsOnBareGround(plan)\n    return plan ~= nil and C.primaryReason({ reasons = plan.reasons }) == C.REASON.BARE_GROUND\nend', 'function TA.stopsOnBareGround(plan)\n    return true\nend', 1)]),
    ('M3', 'any refusal that carries bare ground picks it, not the named reason', 'TA',
     [('function TA.stopsOnBareGround(plan)\n    return plan ~= nil and C.primaryReason({ reasons = plan.reasons }) == C.REASON.BARE_GROUND\nend', 'function TA.stopsOnBareGround(plan)\n    for _, r in ipairs(plan and plan.reasons or {}) do if r == C.REASON.BARE_GROUND then return true end end\n    return false\nend', 1)]),
    ('M4', 'the bare ground class reads the general key', 'TA',
     [('return g_i18n:getText("sf_target_ai_bare_ground")', 'return g_i18n:getText("sf_target_ai_boundary")', 1)]),
    ('M5', 'the host notice always carries the general line', 'TA',
     [('g_i18n:getText(bare and "sf_target_ai_bare_ground_host" or "sf_target_ai_boundary_host")', 'g_i18n:getText("sf_target_ai_boundary_host")', 1)]),
    ('M6', 'the bare ground class is never registered', 'TA',
     [('if TA.bareGroundMessageMt() ~= nil and register(TA.AI_BARE_MESSAGE_NAME, SoilTargetBareGroundAIMessage) then', 'if false and register(TA.AI_BARE_MESSAGE_NAME, SoilTargetBareGroundAIMessage) then', 1)]),
    ('M7', 'the bare ground class registers first (wrong index order)', 'TA',
     [('    if not register(TA.AI_MESSAGE_NAME, SoilTargetBoundaryAIMessage) then return false end\n', '    register(TA.AI_BARE_MESSAGE_NAME, SoilTargetBareGroundAIMessage)\n    if not register(TA.AI_MESSAGE_NAME, SoilTargetBoundaryAIMessage) then return false end\n', 1)]),
    ('M8', 'the fallback host notice is skipped for bare ground', 'TA',
     [('    local bare = TA.stopsOnBareGround(plan)\n    if bare and', '    local bare = false\n    if TA.stopsOnBareGround(plan) and', 1)]),
    ('M9', 'the bare line unless access is denied (mixed field still gets it)', 'TA',
     [('function TA.stopsOnBareGround(plan)\n    return plan ~= nil and C.primaryReason({ reasons = plan.reasons }) == C.REASON.BARE_GROUND\nend', 'function TA.stopsOnBareGround(plan)\n    local has = {}\n    for _, r in ipairs(plan and plan.reasons or {}) do has[r] = true end\n    return has.BARE_GROUND == true and not has.FARM_ACCESS\nend', 1)]),
    ('M10', 'the bare line only when it is the first reason listed', 'TA',
     [('function TA.stopsOnBareGround(plan)\n    return plan ~= nil and C.primaryReason({ reasons = plan.reasons }) == C.REASON.BARE_GROUND\nend', 'function TA.stopsOnBareGround(plan)\n    return plan ~= nil and plan.reasons ~= nil and plan.reasons[1] == C.REASON.BARE_GROUND\nend', 1)]),
    ('M11', 'the bare line only when it is the only reason', 'TA',
     [('function TA.stopsOnBareGround(plan)\n    return plan ~= nil and C.primaryReason({ reasons = plan.reasons }) == C.REASON.BARE_GROUND\nend', 'function TA.stopsOnBareGround(plan)\n    return plan ~= nil and plan.reasons ~= nil and #plan.reasons == 1 and plan.reasons[1] == C.REASON.BARE_GROUND\nend', 1)]),
    ('M12', 'no fall-through to the general class when only it is registered', 'TA',
     [('    if bare and self.aiBareMessageClass ~= nil then\n        message = self.aiBareMessageClass.new()', '    if bare and self.aiMessageClass ~= nil then\n        message = SoilTargetBareGroundAIMessage.new()', 1)]),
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
