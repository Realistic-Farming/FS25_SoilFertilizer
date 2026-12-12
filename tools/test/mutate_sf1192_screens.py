#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""#1192 part b: the drawn Soil screens follow the N-exempt flag: does the bar catch the wrong fixes?

17 mutants, each a plausible wrong version, and each must send SF-1192-legume_screens_test.lua RED:

  S1  HUD N row ignores the flag                              H, X1
  S2  HUD target rate keeps the N weight                      H UREA, X1
  S3  HUD Target line keeps N                                 H Target line
  S4  sprayer panel N bar ignores the flag                    P
  S5  tooltip N gap and target rows ignore the flag           O gap and target rows, X1
  S6  tooltip names N limiting                                O limiting
  S7  Esc PDA plan band ignores the flag                      D band, X1
  S8  old PDA treatment list keeps Nitrogen                   D list, X1
  S9  field detail ignores the flag                           D detail, X1
  S10  guide line dropped                                     G1
  S11  HUD N row keeps the target tick and suffix             H suffix
  S12  HUD Target line for an N-only product is a bare label  H UREA line
  S13  English word left long ("Fixed by crop")                W2 en, W3 en
  S14  one placeholder left long (German)                      W2 de, W3 de
  S15  HUD fallback left long                                  W5, W6 HUD
  S16  field detail fallback left long                         W5, W6 detail
  S17  HUD N row minimum tick in the and/or form             H minimum tick

One mutant per screen: the screen stops reading the flag. The bar is the screens bench.

Selection: run-tests.mjs --loads src/NExempt.lua. A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf1192_screens.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1192-legume_screens_test.lua'
SELECT = ['--loads', 'src/NExempt.lua']
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "HUD": os.path.join(ROOT, *['src', 'ui', 'SoilHUD.lua']),
    "SPR": os.path.join(ROOT, *['src', 'ui', 'SoilSprayerInfoPanel.lua']),
    "MAP": os.path.join(ROOT, *['src', 'ui', 'SoilMapOverlay.lua']),
    "PNL": os.path.join(ROOT, *['src', 'ui', 'RfPdaSoilPanel.lua']),
    "PDA": os.path.join(ROOT, *['src', 'ui', 'SoilPDAScreen.lua']),
    "DET": os.path.join(ROOT, *['src', 'ui', 'SoilFieldDetailDialog.lua']),
    "GUIDE": os.path.join(ROOT, *['src', 'ui', 'SoilGuideDialog.lua']),
    "EN": os.path.join(ROOT, *['translations', 'translation_en.xml']),
    "DE": os.path.join(ROOT, *['translations', 'translation_de.xml']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('S1', 'HUD N row ignores the flag', 'HUD',
     [('    local nExempt = baseLabel == "N" and info ~= nil and info.nitrogenExempt == true\n', '    local nExempt = false\n', 1)]),
    ('S2', 'HUD target rate keeps the N weight', 'HUD',
     [('ct.N and ct.N.opt > 0 and not info.nitrogenExempt then', 'ct.N and ct.N.opt > 0 then', 1)]),
    ('S3', 'HUD Target line keeps N', 'HUD',
     [('if profile.N and profile.N > 0 and not nExempt then targetText', 'if profile.N and profile.N > 0 then targetText', 1)]),
    ('S4', 'sprayer panel N bar ignores the flag', 'SPR',
     [('            local nExempt = pKey == "N" and self._fieldInfo ~= nil and self._fieldInfo.nitrogenExempt == true\n', '            local nExempt = false\n', 1)]),
    ('S5', 'tooltip N gap and target rows ignore the flag', 'MAP',
     [('                if layerIdx == 1 and info.nitrogenExempt then\n', '                if false then\n', 1)]),
    ('S6', 'tooltip names N limiting', 'MAP',
     [('        if not info.nitrogenExempt then   -- #1192', '        if true then   -- #1192', 1)]),
    ('S7', 'Esc PDA plan band ignores the flag', 'PNL',
     [('        if info.nitrogenExempt then\n            -- #1192: no N band', '        if false then\n            -- #1192: no N band', 1)]),
    ('S8', 'old PDA treatment list keeps Nitrogen', 'PDA',
     [('    if info.nitrogen.value   < nThreshPoor and not info.nitrogenExempt then', '    if info.nitrogen.value   < nThreshPoor then', 1)]),
    ('S9', 'field detail ignores the flag', 'DET',
     [('    if info.nitrogenExempt and self.detailNStatus then', '    if false and self.detailNStatus then', 1)]),
    ('S10', 'guide line dropped', 'GUIDE',
     [('    { t="B", k="sf_guide_p3_23b", v="   Not for a standing soybean or pea." },\n', '', 1)]),
    ('S11', 'HUD N row keeps the target tick and suffix', 'HUD',
     [('        cropTarget = nil\n', '', 1)]),
    ('S12', 'HUD Target line for an N-only product is a bare label', 'HUD',
     [('    if nExempt and targetText == label then return nil end\n', '', 1)]),
    ('S13', 'English word left long', 'EN',
     [('<e k="sf_n_fixed_by_crop" v="Fixed" eh="4457d440" />', '<e k="sf_n_fixed_by_crop" v="Fixed by crop" eh="003d10a6" />', 1)]),
    ('S14', 'one placeholder left long (German)', 'DE',
     [('<e k="sf_n_fixed_by_crop" v="[EN] Fixed" eh="4457d440" />', '<e k="sf_n_fixed_by_crop" v="[EN] Fixed by crop" eh="003d10a6" />', 1)]),
    ('S15', 'HUD fallback left long', 'HUD',
     [('"sf_n_fixed_by_crop", "Fixed")', '"sf_n_fixed_by_crop", "Fixed by crop")', 1)]),
    ('S16', 'field detail fallback left long', 'DET',
     [('"sf_n_fixed_by_crop", "Fixed")', '"sf_n_fixed_by_crop", "Fixed by crop")', 1)]),
    ('S17', 'HUD N row minimum tick in the and/or form (falls through to nitrogen)', 'HUD',
     [('    local thresholdKey = nil\n    if not nExempt then\n        thresholdKey = baseLabel == "N" and "nitrogen"\n',
       '    local thresholdKey = nExempt and nil or nil\n    if true then\n        thresholdKey = baseLabel == "N" and "nitrogen"\n', 1)]),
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
