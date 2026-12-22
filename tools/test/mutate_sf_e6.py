# SoilFertilizer E6 mutation battery: every spray route reports its input to the organic certification
# (SoilFertilitySystem:_reportOrganicInput and its callers in onHerbicideAppliedDirect,
# onInsecticideAppliedDirect, applyNamedFungicide, and the two onHerbicideAppliedDirect calls in
# src/hooks/HookManager.lua). Rows live in SF-E6-organic_spray_paths_test.lua.
#
# Each mutant runs through `node run-tests.mjs --loads src/OrganicCertification.lua` (22 files, about 15 s): this bar,
# the organic benches and the main.lua loaders. Run ONE mutant per call, in the foreground.
#
# KILLED* means killed only by a Lua error: a weak kill, treated as a failure.
#
# NOT RUN, and why:
#   - dropping the `fillName and` guard in _reportOrganicInput: onInputApplied(nil name) reads the input as
#     approved (isApprovedInput), so the result is the same (equivalent);
#   - comments and the header.
#
# Anchors are written with "\n"; in a CRLF file they are matched as "\r\n".
#
# Usage: python3 tools/test/mutate_sf_e6.py <id>       one mutant (a unique prefix)
#        python3 tools/test/mutate_sf_e6.py --check    every anchor matches its count; runs nothing
#        python3 tools/test/mutate_sf_e6.py --baseline the selected benches, unmutated
#        python3 tools/test/mutate_sf_e6.py --list
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

SF = "src/SoilFertilitySystem.lua"
HM = "src/hooks/HookManager.lua"
SELECT = ["--loads", "src/OrganicCertification.lua"]

REPORT_H = "    self:_reportOrganicInput(fieldId, fillName)\n    if not self.settings.weedPressure then return end\n"
REPORT_I = "    self:_reportOrganicInput(fieldId, fillName)\n    if not self.settings.pestPressure then return end\n"
REPORT_N = "    self:_reportOrganicInput(fieldId, chemId)\n\n    local diseaseId = field.activeDisease\n"

MUTATIONS = [
 ("E01-herbicide-not-reported", SF, [(REPORT_H, "    if not self.settings.weedPressure then return end\n", 1)],
  "onHerbicideAppliedDirect never reports (H1-H3, X1)"),
 ("E02-herbicide-after-guard", SF, [(REPORT_H, "    if not self.settings.weedPressure then return end\n    self:_reportOrganicInput(fieldId, fillName)\n", 1)],
  "the herbicide reports only when weed pressure is on (X1)"),
 ("E03-insecticide-not-reported", SF, [(REPORT_I, "    if not self.settings.pestPressure then return end\n", 1)],
  "onInsecticideAppliedDirect never reports (P1-P3, X4)"),
 ("E04-insecticide-after-guard", SF, [(REPORT_I, "    if not self.settings.pestPressure then return end\n    self:_reportOrganicInput(fieldId, fillName)\n", 1)],
  "the insecticide reports only when pest pressure is on (X4)"),
 ("E05-named-not-reported", SF, [(REPORT_N, "\n    local diseaseId = field.activeDisease\n", 1)],
  "applyNamedFungicide never reports (N1-N3)"),
 ("E06-named-before-host-check", SF,
  [(REPORT_N, "\n    local diseaseId = field.activeDisease\n", 1),
   ("    if not self:_diseaseHostAllowsTreatment(field) then\n        return false, \"sf_treat_no_host\", {}\n    end\n",
    "    self:_reportOrganicInput(fieldId, chemId)\n    if not self:_diseaseHostAllowsTreatment(field) then\n        return false, \"sf_treat_no_host\", {}\n    end\n", 1)],
  "a refused treatment (no crop) still counts as a breach (N5)"),
 ("E07-named-wrong-name", SF, [(REPORT_N, "    self:_reportOrganicInput(fieldId, \"FUNGICIDE\")\n\n    local diseaseId = field.activeDisease\n", 1)],
  "the named route reports a generic FUNGICIDE, so SULFUR breaches (N1, N3)"),
 ("E08-insecticide-literal-name", SF, [(REPORT_I, "    self:_reportOrganicInput(fieldId, \"INSECTICIDE\")\n    if not self.settings.pestPressure then return end\n", 1)],
  "the insecticide reports a fixed name, not the pass's own (P1, M1)"),
 ("E09-helper-empty", SF, [("    if fillName and g_SoilFertilityManager and g_SoilFertilityManager.organic then\n        g_SoilFertilityManager.organic:onInputApplied(fieldId, fillName)\n    end\n",
                           "    if fillName and g_SoilFertilityManager and g_SoilFertilityManager.organic then\n    end\n", 1)],
  "the helper reports nothing (every N, H, P row)"),
 ("E10-helper-wrong-field", SF, [("        g_SoilFertilityManager.organic:onInputApplied(fieldId, fillName)\n    end\nend\n\n--- Direct-path",
                                 "        g_SoilFertilityManager.organic:onInputApplied(0, fillName)\n    end\nend\n\n--- Direct-path", 1)],
  "the helper reports field 0 (H2, P2, N2)"),
 ("E11-helper-requires-no-manager", SF, [("    if fillName and g_SoilFertilityManager and g_SoilFertilityManager.organic then\n        g_SoilFertilityManager.organic:onInputApplied",
                                         "    if fillName and g_SoilFertilityManager.organic then\n        g_SoilFertilityManager.organic:onInputApplied", 1)],
  "no manager table makes the helper error (X5 sets the manager nil)"),
 ("E15-named-before-standing", SF,
  [(REPORT_N, "\n    local diseaseId = field.activeDisease\n", 1),
   ("    if opts.charge ~= false and not SoilFertilitySystem.isTreatAuthorized(opts.farmId, fieldId) then\n        return false, \"sf_treat_no_standing\", {}\n",
    "    self:_reportOrganicInput(fieldId, chemId)\n    if opts.charge ~= false and not SoilFertilitySystem.isTreatAuthorized(opts.farmId, fieldId) then\n        return false, \"sf_treat_no_standing\", {}\n", 1)],
  "a call with no standing still breaches the field (N7)"),
 ("E16-named-before-client-send", SF,
  [(REPORT_N, "\n    local diseaseId = field.activeDisease\n", 1),
   ("    -- Clients ask the server to perform the authoritative application (MP).\n",
    "    self:_reportOrganicInput(fieldId, chemId)\n    -- Clients ask the server to perform the authoritative application (MP).\n", 1)],
  "a client reports locally as well as the server (N8)"),
 ("E12-hook-herbicide-no-name", HM, [("soilSys:onHerbicideAppliedDirect(fId, herbEffectiveness, sectionLiters * herbAreaFraction, fillType.name)",
                                     "soilSys:onHerbicideAppliedDirect(fId, herbEffectiveness, sectionLiters * herbAreaFraction)", 1)],
  "the sprayer hook does not pass the herbicide's name (H1-H3, X1)"),
 ("E13-hook-multitank-herbicide-no-name", HM, [("soilSys:onHerbicideAppliedDirect(fId2, herbE, sLiters2 * herbAreaFraction, ftName)",
                                                "soilSys:onHerbicideAppliedDirect(fId2, herbE, sLiters2 * herbAreaFraction)", 1)],
  "the multi-tank replay does not pass the herbicide's name (M1)"),
 ("E14-hook-herbicide-wrong-name", HM, [("soilSys:onHerbicideAppliedDirect(fId, herbEffectiveness, sectionLiters * herbAreaFraction, fillType.name)",
                                         "soilSys:onHerbicideAppliedDirect(fId, herbEffectiveness, sectionLiters * herbAreaFraction, \"MANURE\")", 1)],
  "the hook passes an approved name, so a herbicide never breaches (H2)"),
]


def sha(b): return hashlib.sha256(b).hexdigest()


def read(rel):
    with open(p(rel), "rb") as f: return f.read()


def anchors(rel, edits):
    data = read(rel)
    crlf = b"\r\n" in data
    out = []
    for old, new, want in edits:
        o, n = old.encode("utf-8"), new.encode("utf-8")
        if crlf:
            o = o.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
            n = n.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
        out.append((o, n, want, data.count(o)))
    return data, out


def run_bench():
    r = subprocess.run(["node", "run-tests.mjs"] + SELECT, cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: (re.sub(r"\x1b\[[0-9;]*m", "", l).strip().encode("ascii", "replace").decode("ascii"))
    fails = [strip(l) for l in out.splitlines() if strip(l).startswith("FAIL ") or "Lua error" in l]
    return r.returncode, fails, out


def main(argv):
    if not argv or argv[0] == "--list":
        for mid, rel, _, why in MUTATIONS: print(f"{mid:28s} {rel}  {why}")
        return 0
    if argv[0] == "--check":
        bad = 0
        for mid, rel, edits, _ in MUTATIONS:
            _, found = anchors(rel, edits)
            for i, (_, _, want, got) in enumerate(found):
                if got != want:
                    bad += 1
                    print(f"ANCHOR {mid} edit {i + 1}: want {want}, found {got}")
        print(f"{len(MUTATIONS)} mutants, {bad} bad anchor(s)")
        return 1 if bad else 0
    if argv[0] == "--baseline":
        rc, _, out = run_bench()
        lines = [re.sub(r"\x1b\[[0-9;]*m", "", l) for l in out.strip().splitlines()]
        print(lines[-1] if lines else "(no output)")
        return rc
    picked = [m for m in MUTATIONS if m[0].startswith(argv[0])]
    if len(picked) != 1:
        print(f"'{argv[0]}' matches {len(picked)} mutants; name exactly one")
        return 2
    mid, rel, edits, why = picked[0]
    data, found = anchors(rel, edits)
    for i, (_, _, want, got) in enumerate(found):
        if got != want:
            print(f"{mid}: ANCHOR edit {i + 1} want {want}, found {got}; nothing changed")
            return 2
    before = sha(data)
    mutated = data
    for o, n, _, _ in found: mutated = mutated.replace(o, n)
    if mutated == data:
        print(f"{mid}: the edit changed nothing; not run")
        return 2
    try:
        with open(p(rel), "wb") as f: f.write(mutated)
        rc, fails, _ = run_bench()
    finally:
        with open(p(rel), "wb") as f: f.write(data)
    after = sha(read(rel))
    if after != before:
        print(f"{mid}: RESTORE FAILED ({before[:12]} -> {after[:12]})")
        return 3
    assertionFails = [f for f in fails if "Lua error" not in f and not f.startswith("FAIL -")]
    verdict = "SURVIVED" if rc == 0 else ("KILLED" if assertionFails else "KILLED*")
    print(f"{mid}: {verdict}  ({why}); restored {before[:12]}")
    for f in fails[:3]: print("    " + f[:200])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
