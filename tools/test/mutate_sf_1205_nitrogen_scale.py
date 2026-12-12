#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""nitrogen fertilizers use one scale (#1205): does the bar catch the wrong fixes?

44 mutants, each a plausible wrong version, and each must send SF-1205-nitrogen_one_scale_spec_test.lua RED:

  M1  scale 2.975 kg per point                  A0
  M2  urea 45 % N                               A1
  M3  AN 34 % N                                 A1
  M4  AMS 20 % N                                A1
  M5  UAN32 density 1.30                        A1/A2
  M6  UAN28 read as 30 % N                      A1
  M7  anhydrous density 0.62                    A1/A2
  M8  liquid urea 18 % N                        A1
  M9  liquid AMS density 1.215                  A1/A2
  M10  liquid coefficient without density       A1
  M11  UAN32 rate left at 60.8                  B1
  M12  UAN28 rate set to UAN32's                B1
  M13  anhydrous rate left at 28                B1
  M14  liquid urea rate left at 168             B1
  M15  liquid AMS rate left at 168              B1
  M16  no burnN on liquid urea                  D1
  M17  no burnN on liquid AMS                   D2
  M18  burn reads N only                        D1/D2
  M19  burnN typed as a number                  E3
  M20  UAN32 coefficient typed as a number      E2
  M21  helper UAN32 left at 1.60                F1 helper
  M22  helper UAN28 left at 1.50                F1 helper
  M23  helper anhydrous override left at 1.85   F1 helper
  M24  helper liquid urea left at 1.70          F1 helper
  M25  helper liquid AMS left at 1.45           F1 helper
  M26  bulk UAN32 left at 0.45                  F1 bulk
  M27  bulk UAN28 left at 0.40                  F1 bulk
  M28  bulk anhydrous left at 1.85              F1 bulk
  M29  bulk liquid urea left at 0.60            F1 bulk
  M30  bulk liquid AMS left at 0.50             F1 bulk
  M31  shop UAN32 tank left at 3200             F1 shop
  M32  shop UAN28 tank left at 3000             F1 shop
  M33  shop anhydrous tank left at 3700         F1 shop
  M34  shop liquid urea tank left at 3400       F1 shop
  M35  shop liquid AMS tank left at 2900        F1 shop
  M36  a UAN32 quantity row left old            F2
  M37  the single UAN32 tank file left old      F3
  M38  one language left at the old UAN32 rate  H1
  M39  German UAN32 keeps the old hash          H2
  M40  German liquid urea says 46 % N again     H3
  M41  README claim put back                    H5
  M42  a product outside the scale moved        G1
  M43  an outside rate moved                    G2
  M44  an outside helper price moved            G3

Each mutant puts one value or one rule back to what it was, or to a plausible wrong
build. The helper price of ANHYDROUS in FALLBACK_PRICES is not mutated: the
PURCHASABLE_SINGLE_NUTRIENT override wins, so that line is never read (equivalent).

Selection: run-tests.mjs (the whole suite). A stale .bak next to a source means an earlier run was
killed mid-mutant; the script refuses to start until it is restored by hand.

Every edit asserts it LANDED by exact occurrence count. Restore is proved by sha256.
A mutation that fails to apply aborts rather than reporting a survivor. A bar that
crashes (a Lua error) counts as red, and its line is printed.

Run from tools/test:  python3 mutate_sf_1205_nitrogen_scale.py   (--list prints the ids; --only M1,M3 runs some)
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
BAR = 'SF-1205-nitrogen_one_scale_spec_test.lua'
SELECT = []
BAR_RE = re.compile(re.escape(BAR) + r"([^\n(]*)\((\d+) passed, (\d+) failed")
FILES = {
    "C": os.path.join(ROOT, *['src', 'config', 'Constants.lua']),
    "H": os.path.join(ROOT, *['src', 'hooks', 'HookManager.lua']),
    "S": os.path.join(ROOT, *['src', 'SoilFertilitySystem.lua']),
    "FT": os.path.join(ROOT, *['fillTypes.xml']),
    "R": os.path.join(ROOT, *['README.md']),
    "U32": os.path.join(ROOT, *['objects', 'liquidTank', 'uan32', 'multiPurchaseLiquidTank_uan32.xml']),
    "U28": os.path.join(ROOT, *['objects', 'liquidTank', 'uan28', 'multiPurchaseLiquidTank_uan28.xml']),
    "NH3": os.path.join(ROOT, *['objects', 'liquidTank', 'anhydrous', 'multiPurchaseLiquidTank_anhydrous.xml']),
    "LU": os.path.join(ROOT, *['objects', 'liquidTank', 'liquid_urea', 'multiPurchaseLiquidTank_liquid_urea.xml']),
    "LA": os.path.join(ROOT, *['objects', 'liquidTank', 'liquid_ams', 'multiPurchaseLiquidTank_liquid_ams.xml']),
    "U32S": os.path.join(ROOT, *['objects', 'liquidTank', 'uan32', 'liquidTank_uan32.xml']),
    "FI": os.path.join(ROOT, *['translations', 'translation_fi.xml']),
    "DE": os.path.join(ROOT, *['translations', 'translation_de.xml']),
}

# (id, what it does, file key, [(needle, replacement, exact count), ...])
MUTATIONS = [
    ('M1', 'scale 2.975 kg per point', 'C',
     [('N_KG_PER_POINT = 3.0', 'N_KG_PER_POINT = 2.975', 1)]),
    ('M2', 'urea 45 % N', 'C',
     [('    UREA        = { nFraction = 0.46 ', '    UREA        = { nFraction = 0.45 ', 1)]),
    ('M3', 'AN 34 % N', 'C',
     [('    AN          = { nFraction = 0.345', '    AN          = { nFraction = 0.34 ', 1)]),
    ('M4', 'AMS 20 % N', 'C',
     [('    AMS         = { nFraction = 0.21 ', '    AMS         = { nFraction = 0.20 ', 1)]),
    ('M5', 'UAN32 density 1.30', 'C',
     [('nFraction = 0.32, kgPerLiter = 1.32', 'nFraction = 0.32, kgPerLiter = 1.30', 1)]),
    ('M6', 'UAN28 read as 30 % N', 'C',
     [('nFraction = 0.28,', 'nFraction = 0.30,', 1)]),
    ('M7', 'anhydrous density 0.62', 'C',
     [('kgPerLiter = 0.61', 'kgPerLiter = 0.62', 1)]),
    ('M8', 'liquid urea 18 % N', 'C',
     [('nFraction = 0.20, kgPerLiter = 1.10', 'nFraction = 0.18, kgPerLiter = 1.10', 1)]),
    ('M9', 'liquid AMS density 1.215', 'C',
     [('kgPerLiter = 1.15', 'kgPerLiter = 1.215', 1)]),
    ('M10', 'liquid coefficient without density', 'C',
     [('c.nFraction * (c.kgPerLiter or 1) * 1000', 'c.nFraction * 1000', 1)]),
    ('M11', 'UAN32 rate left at 60.8', 'C',
     [('UAN32             = { value =   185.0', 'UAN32             = { value =    60.8', 1)]),
    ('M12', "UAN28 rate set to UAN32's", 'C',
     [('UAN28             = { value =   215.0', 'UAN28             = { value =   185.0', 1)]),
    ('M13', 'anhydrous rate left at 28', 'C',
     [('ANHYDROUS         = { value =   155.0', 'ANHYDROUS         = { value =    28.0', 1)]),
    ('M14', 'liquid urea rate left at 168', 'C',
     [('LIQUID_UREA       = { value =   350.0', 'LIQUID_UREA       = { value =   168.0', 1)]),
    ('M15', 'liquid AMS rate left at 168', 'C',
     [('LIQUID_AMS        = { value =   385.0', 'LIQUID_AMS        = { value =   168.0', 1)]),
    ('M16', 'no burnN on liquid urea', 'C',
     [(', burnN=SoilConstants.nCoefficient("UREA") }', ' }', 1)]),
    ('M17', 'no burnN on liquid AMS', 'C',
     [(', burnN=SoilConstants.nCoefficient("AMS") }', ' }', 1)]),
    ('M18', 'burn reads N only', 'S',
     [('(prof.burnN or prof.N or 0)', '(prof.N or 0)', 1)]),
    ('M19', 'burnN typed as a number', 'C',
     [('burnN=SoilConstants.nCoefficient("UREA")', 'burnN=460/3', 1)]),
    ('M20', 'UAN32 coefficient typed as a number', 'C',
     [('N=SoilConstants.nCoefficient("UAN32"),', 'N=140.8,', 1)]),
    ('M21', 'helper UAN32 left at 1.60', 'H',
     [('UAN32 = 2.23', 'UAN32 = 1.60', 1)]),
    ('M22', 'helper UAN28 left at 1.50', 'H',
     [('UAN28 = 1.85', 'UAN28 = 1.50', 1)]),
    ('M23', 'helper anhydrous override left at 1.85', 'C',
     [('pricePerLiter = 1.78,', 'pricePerLiter = 1.85,', 1)]),
    ('M24', 'helper liquid urea left at 1.70', 'H',
     [('LIQUID_UREA = 1.02', 'LIQUID_UREA = 1.70', 1)]),
    ('M25', 'helper liquid AMS left at 1.45', 'H',
     [('LIQUID_AMS = 0.70', 'LIQUID_AMS = 1.45', 1)]),
    ('M26', 'bulk UAN32 left at 0.45', 'FT',
     [('pricePerLiter="0.74"', 'pricePerLiter="0.45"', 1)]),
    ('M27', 'bulk UAN28 left at 0.40', 'FT',
     [('pricePerLiter="0.62"', 'pricePerLiter="0.40"', 1)]),
    ('M28', 'bulk anhydrous left at 1.85', 'FT',
     [('pricePerLiter="0.59"', 'pricePerLiter="1.85"', 1)]),
    ('M29', 'bulk liquid urea left at 0.60', 'FT',
     [('pricePerLiter="0.34"', 'pricePerLiter="0.60"', 1)]),
    ('M30', 'bulk liquid AMS left at 0.50', 'FT',
     [('pricePerLiter="0.23"', 'pricePerLiter="0.50"', 1)]),
    ('M31', 'shop UAN32 tank left at 3200', 'U32',
     [('<price>4990</price>', '<price>3200</price>', 1)]),
    ('M32', 'shop UAN28 tank left at 3000', 'U28',
     [('<price>4160</price>', '<price>3000</price>', 1)]),
    ('M33', 'shop anhydrous tank left at 3700', 'NH3',
     [('<price>4000</price>', '<price>3700</price>', 1)]),
    ('M34', 'shop liquid urea tank left at 3400', 'LU',
     [('<price>2300</price>', '<price>3400</price>', 1)]),
    ('M35', 'shop liquid AMS tank left at 2900', 'LA',
     [('<price>1610</price>', '<price>2900</price>', 1)]),
    ('M36', 'a UAN32 quantity row left old', 'U32',
     [('name="5" price="19960"', 'name="5" price="12800"', 1)]),
    ('M37', 'the single UAN32 tank file left old', 'U32S',
     [('value="4990"', 'value="3200"', 1)]),
    ('M38', 'one language left at the old UAN32 rate', 'FI',
     [('+78N ppm/ha @ 185 L/ha', '+44N ppm/ha @ 60.8 L/ha', 1)]),
    ('M39', 'German UAN32 keeps the old hash', 'DE',
     [('ca. 78 kg N/ha)." eh="', 'ca. 78 kg N/ha)." eh="0', 2)]),
    ('M40', 'German liquid urea says 46 % N again', 'DE',
     [('mit 20 % N.', 'mit 46 % N.', 1)]),
    ('M41', 'README claim put back', 'R',
     [('Common liquid N; one pass carries about the N of one urea pass', 'Highest N/L of liquid sources', 1)]),
    ('M42', 'a product outside the scale moved', 'C',
     [('STARTER           = { N=63.5,', 'STARTER           = { N=33.3,', 1)]),
    ('M43', 'an outside rate moved', 'C',
     [('STARTER           = { value =    46.8', 'STARTER           = { value =    60.8', 1)]),
    ('M44', 'an outside helper price moved', 'H',
     [('STARTER = 1.70,', 'STARTER = 1.50,', 1)]),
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
