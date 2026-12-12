#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""The batch and update events carry the session tail: do the bars catch wrong fixes?

Seventeen mutants of src/network/NetworkEvents.lua, each a plausible wrong version of the
session tail (pass coverage, product, owner flag, sown crop), each must turn
SF-field_event_session_tail_test.lua RED. Every edit asserts it landed by exact
occurrence count, restore is proved by sha256, a mutant that does not apply aborts
instead of counting as a survivor, and a crashed bar counts as killed only when its
failures were reported.

Run from tools/test:  python3 mutate_sf_field_event_session_tail.py
"""
import hashlib, io, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
NET = os.path.join(ROOT, "src", "network", "NetworkEvents.lua")
BAR = "SF-field_event_session_tail_test.lua"
SELECT = ["--loads", "src/network/NetworkEvents.lua"]
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")

W_FRAC = "streamWriteFloat32(streamId, field.sessionCoverageFraction or 0)"
W_PROD = 'streamWriteString(streamId, field.sessionLastProduct or "")'
W_OWN = "streamWriteBool(streamId, field._geometricCoverageOwner == true)"
W_SOWN = 'streamWriteString(streamId, field.sownCrop or "")'
CLAMP = "math.max(0, math.min(1, frac))"
NAN = "    if frac ~= frac then frac = 0 end   -- NaN falls to 0, not into the HUD\n"
PRODNIL = 'product ~= "" and product or nil'
SOWNNIL = 'sown ~= "" and sown or nil'
OWNNIL = "owner == true or nil"
LOOP_B = "            for k, v in pairs(sessionTail) do self.batchFields[fieldId][k] = v end\n"
LOOP_U = "    for k, v in pairs(sessionTail) do self.field[k] = v end\n"
CALL_B = "        sfWriteSessionTail(streamId, field)\n"
CALL_U = "    sfWriteSessionTail(streamId, self.field)\n"
READ_ORDER = ("    local owner   = streamReadBool(streamId)\n"
              "    local sown    = streamReadString(streamId)\n")

MUTATIONS = [
    ("M1 fraction not written", [(W_FRAC, "streamWriteFloat32(streamId, 0)")]),
    ("M2 product not written", [(W_PROD, 'streamWriteString(streamId, "")')]),
    ("M3 owner flag always false", [(W_OWN, "streamWriteBool(streamId, false)")]),
    ("M4 sown crop not written", [(W_SOWN, 'streamWriteString(streamId, "")')]),
    ("M5 sown crop written from lastCrop", [(W_SOWN, 'streamWriteString(streamId, field.lastCrop or "")')]),
    ("M6 no upper clamp", [(CLAMP, "math.max(0, frac)")]),
    ("M7 no lower clamp", [(CLAMP, "math.min(1, frac)")]),
    ("M8 NaN guard removed", [(NAN, "")]),
    ("M9 empty product kept as a string", [(PRODNIL, "product")]),
    ("M10 empty sown crop kept as a string", [(SOWNNIL, "sown")]),
    ("M11 owner flag always true", [(OWNNIL, "true")]),
    ("M12 batch reader drops the tail", [(LOOP_B, "")]),
    ("M13 update reader drops the tail", [(LOOP_U, "")]),
    ("M14 batch writer skips the tail", [(CALL_B, "")]),
    ("M15 update writer skips the tail", [(CALL_U, "")]),
    ("M16 reader order swapped (owner/sown)", [(READ_ORDER,
        "    local sown    = streamReadString(streamId)\n    local owner   = streamReadBool(streamId)\n")]),
    ("M17 owner flag read as truthy string", [(OWNNIL, "(owner and 1) or nil")]),
]


def read(p):
    with io.open(p, "r", encoding="utf-8", newline="") as fh:
        return fh.read()


def write(p, s):
    with io.open(p, "w", encoding="utf-8", newline="") as fh:
        fh.write(s)


def digest(p):
    return hashlib.sha256(read(p).encode("utf-8")).hexdigest()[:12]


def run_bar():
    proc = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=HERE, capture_output=True, text=True)
    out = re.sub(r"\x1b\[[0-9;]*m", "", (proc.stdout or "") + (proc.stderr or ""))
    m = BAR_RE.search(out)
    if not m:
        return None, None, out.strip()[-400:]
    # A bar that crashes on the mutant (Lua error line) is red: the baseline is green.
    failed = int(m.group(3)) + (1 if "Lua error" in m.group(1) else 0)
    return int(m.group(2)), failed, m.group(0)


def main():
    if os.path.exists(NET + ".bak"):
        print("ABORT: stale backup %s.bak" % NET)
        return 1
    base = digest(NET)
    p, f, tail = run_bar()
    if p is None or f != 0 or p == 0:
        print("ABORT: the bar is not green before mutating.\n" + tail)
        return 1
    print("baseline: %d passed, %d failed\n" % (p, f))
    killed, survived = 0, []
    for name, edits in MUTATIONS:
        src = read(NET)
        for needle, repl in edits:
            if src.count(needle) != 1:
                print("ABORT %s: anchor found %d times: %r" % (name, src.count(needle), needle[:50]))
                return 1
            src = src.replace(needle, repl, 1)
        shutil.copyfile(NET, NET + ".bak")
        try:
            write(NET, src)
            mp, mf, mtail = run_bar()
            if mf is None:
                mp, mf, mtail = run_bar()   # one retry on an unparsed run
        finally:
            shutil.copyfile(NET + ".bak", NET)
            os.remove(NET + ".bak")
        if mf is None:
            print("  %-42s DID NOT RUN\n%s" % (name, mtail)); survived.append(name)
        elif mf > 0:
            killed += 1; print("  %-42s KILLED (%d failed)" % (name, mf))
        else:
            survived.append(name); print("  %-42s SURVIVED" % name)
    ok = digest(NET) == base
    print("\nkilled %d/%d; restore %s" % (killed, len(MUTATIONS), "proved" if ok else "FAILED"))
    if survived:
        print("SURVIVORS: " + ", ".join(survived))
    return 0 if ok and not survived else 1


if __name__ == "__main__":
    sys.exit(main())
