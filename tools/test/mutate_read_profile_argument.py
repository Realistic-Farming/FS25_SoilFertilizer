# SoilFertilizer mutation battery: the Option-Scaling profile read in GrowthBlock, GrowthCredit
# and ZoneYield. Rows live in read_profile_argument_test.lua.
#
# Each mutant runs the bar through `node run-tests.mjs --loads <file>`; KILLED* means killed only by a
# Lua error (a weak kill, treated as a failure). Anchors must match exactly once.
#
# Usage: python3 tools/test/mutate_read_profile_argument.py --check | --list | --all | <id>
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

FILES = {"GB": "src/GrowthBlock.lua", "GC": "src/GrowthCredit.lua", "ZY": "src/ZoneYield.lua"}
CALL = "    local ok, profile = pcall(OptionScalingResolver.readProfile, sh)\n"
HUB = "    local sh = (g_currentMission ~= nil and g_currentMission.settingsHub) or nil\n"
RET = "    if not ok then return nil end\n    return profile\n"

MUTATIONS = []
for k, rel in FILES.items():
    MUTATIONS += [
        (f"{k}1-old-extra-argument", rel,
         [(CALL, "    local ok, profile = pcall(OptionScalingResolver.readProfile, OptionScalingResolver, sh)\n", 1)],
         "the resolver table is passed in as the hub again"),
        (f"{k}2-nil-argument", rel,
         [(CALL, "    local ok, profile = pcall(OptionScalingResolver.readProfile, nil)\n", 1)],
         "no hub is passed"),
        (f"{k}3-no-hub-read", rel,
         [(HUB, "    local sh = nil\n", 1)],
         "the mission's hub is never looked up"),
        (f"{k}4-global-hub", rel,
         [(HUB, "    local sh = g_settingsHub\n", 1)],
         "a bare g_settingsHub read in place of the mission handle (nil across mod environments)"),
        (f"{k}5-drop-profile", rel,
         [(RET, "    if not ok then return nil end\n    return nil\n", 1)],
         "the profile is read and thrown away"),
    ]
# one wrong-hub mutant that survives a nil-check: the read keeps a stale profile across calls
MUTATIONS.append(("GB6-cached-profile", FILES["GB"],
    [(CALL, CALL + "    GrowthBlock._cachedProfile = GrowthBlock._cachedProfile or profile\n    profile = GrowthBlock._cachedProfile\n", 1)],
    "the first profile read is kept for good (a later dial change is ignored)"))

def sha(b): return hashlib.sha256(b).hexdigest()
def read(rel):
    with open(p(rel), "rb") as f: return f.read()

def anchors(rel, edits):
    data = read(rel)
    out = []
    for old, new, want in edits:
        o, n = old.encode(), new.encode()
        out.append((o, n, want, data.count(o)))
    return data, out

def run_bench(rel):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: re.sub(r"\x1b\[[0-9;]*m", "", l).strip()
    fails = [strip(l) for l in out.splitlines() if strip(l).startswith("FAIL ") or "Lua error" in l]
    return r.returncode, fails

def one(m):
    mid, rel, edits, why = m
    data, found = anchors(rel, edits)
    for i, (_, _, want, got) in enumerate(found):
        if got != want:
            print(f"{mid}: ANCHOR edit {i + 1} want {want}, found {got}; nothing changed"); return None
    before = sha(data)
    mutated = data
    for o, n, _, _ in found: mutated = mutated.replace(o, n)
    if mutated == data:
        print(f"{mid}: the edit changed nothing; not run"); return None
    try:
        with open(p(rel), "wb") as f: f.write(mutated)
        rc, fails = run_bench(rel)
    finally:
        with open(p(rel), "wb") as f: f.write(data)
    if sha(read(rel)) != before:
        print(f"{mid}: RESTORE FAILED"); sys.exit(3)
    hard = [f for f in fails if "Lua error" not in f and not f.startswith("FAIL -")]
    verdict = "SURVIVED" if rc == 0 else ("KILLED" if hard else "KILLED*")
    print(f"{mid}: {verdict}  ({why})")
    for f in fails[:2]: print("    " + f[:200])
    return verdict

def main(argv):
    if not argv or argv[0] == "--list":
        for mid, rel, _, why in MUTATIONS: print(f"{mid:26s} {rel}  {why}")
        return 0
    if argv[0] == "--check":
        bad = 0
        for mid, rel, edits, _ in MUTATIONS:
            _, found = anchors(rel, edits)
            for i, (_, _, want, got) in enumerate(found):
                if got != want: bad += 1; print(f"ANCHOR {mid} edit {i + 1}: want {want}, found {got}")
        print(f"{len(MUTATIONS)} mutants, {bad} bad anchor(s)")
        return 1 if bad else 0
    if argv[0] == "--all":
        res = [one(m) for m in MUTATIONS]
        print(f"killed {res.count('KILLED')} of {len(MUTATIONS)}; weak {res.count('KILLED*')}; survived {res.count('SURVIVED')}")
        return 0 if res.count("KILLED") == len(MUTATIONS) else 1
    picked = [m for m in MUTATIONS if m[0].startswith(argv[0])]
    if len(picked) != 1:
        print(f"'{argv[0]}' matches {len(picked)} mutants"); return 2
    return 0 if one(picked[0]) == "KILLED" else 1

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
