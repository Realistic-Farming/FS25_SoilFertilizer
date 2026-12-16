# Spray type category battery: every fill type in the FERTILIZER or LIQUIDFERTILIZER category gets a
# spray type on the fertilizer slots. Rows in tools/test/lua/SF-spraytype_category_test.lua.
# Run ONE mutant per call: py tools/test/mutate_spraytype_category.py <id> | --check | --baseline | --list
import hashlib, os, re, subprocess, sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

HM = "src/hooks/HookManager.lua"
MUTATIONS = [
 ("M01-no-solid-category", HM, [("local catSolid  = categoryNames(\"FERTILIZER\")", "local catSolid  = {}", 1)], "solid category ignored"),
 ("M02-no-liquid-category", HM, [("local catLiquid = categoryNames(\"LIQUIDFERTILIZER\")", "local catLiquid = {}", 1)], "liquid category ignored"),
 ("M03-swapped-categories", HM, [("categoryNames(\"FERTILIZER\")", "categoryNames(\"LIQUIDFERTILIZER\")", 1), ("local catLiquid = categoryNames(\"LIQUIDFERTILIZER\")", "local catLiquid = categoryNames(\"FERTILIZER\")", 1)], "categories swapped"),
 ("M04-manure-allowed", HM, [("MANURE = true, LIQUIDMANURE = true, DIGESTATE = true, LIME = true", "LIME = true", 1)], "manure types injected"),
 ("M05-lime-allowed", HM, [("DIGESTATE = true, LIME = true }", "DIGESTATE = true }", 1)], "lime injected"),
 ("M06-no-late-hook", HM, [('if result and (cat == "FERTILIZER" or cat == "LIQUIDFERTILIZER") then', "if false then", 1)], "late registration ignored"),
 ("M07-late-only-liquid", HM, [('if result and (cat == "FERTILIZER" or cat == "LIQUIDFERTILIZER") then', 'if result and cat == "LIQUIDFERTILIZER" then', 1)], "late solid ignored"),
 ("M08-floor-dropped", HM, [("for _, list in ipairs({ solidNames, catSolid }) do", "for _, list in ipairs({ catSolid }) do", 1)], "name floor dropped"),
 ("M09-dup-inject", HM, [("not existing[name] and not (list == catSolid and ownSlot[name])", "not (list == catSolid and ownSlot[name])", 1)], "no duplicate guard"),
 ("M10-herbicide-gets-category", HM, [("if hasFert then\n                    for _, list", "if hasFert or st.fillTypes[1] == \"HERBICIDE\" then\n                    for _, list", 1)], "herbicide slot gets solid types"),
 ("M11-pcall-removed", HM, [("local ok, names = pcall(fm.getFillTypeNamesByCategoryNamesList, fm, { categoryName })", "local ok, names = true, fm:getFillTypeNamesByCategoryNamesList({ categoryName })", 1)], "a raising category lookup breaks the vehicle load"),
 ("M13-own-slot-ignored", HM, [("not existing[name] and not (list == catLiquid and ownSlot[name])", "not existing[name]", 1)], "category type with its own slot also goes to the boom slot"),
 ("M14-own-slot-ignored-solid", HM, [("not existing[name] and not (list == catSolid and ownSlot[name])", "not existing[name]", 1)], "solid twin of M13"),
 ("M15-return-dropped", HM, [("            return result\n        end\n        self:register(FillTypeManager", "        end\n        self:register(FillTypeManager", 1)], "the engine loses the return value of addFillTypeToCategory"),
 ("M12-no-patch-loaded", HM, [("            for _, vehicle in pairs(vehicleSystem.vehicles) do\n                patchVehicleSprayTypes(vehicle)\n                count", "            for _, vehicle in pairs({}) do\n                patchVehicleSprayTypes(vehicle)\n                count", 1)], "loaded vehicles never patched"),
]


def sha(b): return hashlib.sha256(b).hexdigest()


def read(rel):
    with open(p(rel), "rb") as f: return f.read()


def anchors(rel, edits):
    data = read(rel)
    crlf = b"\r\n" in data
    out = []
    for old, new, want in edits:
        o = old.encode("utf-8")
        n = new.encode("utf-8")
        if crlf:
            o = o.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
            n = n.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
        out.append((o, n, want, data.count(o)))
    return data, out


def run_suite(rel="src/main.lua"):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: (re.sub(r"\x1b\[[0-9;]*m", "", l).strip().encode("ascii", "replace").decode("ascii"))
    lines = [strip(l) for l in out.splitlines()]
    fails = [l for l in lines if l.startswith("FAIL ") or "Lua error" in l or "crashed" in l]
    return r.returncode, fails, out


def main(argv):
    if not argv or argv[0] == "--list":
        for mid, rel, _, why in MUTATIONS: print(f"{mid:34s} {rel}  {why}")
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
        rc, fails, out = run_suite()
        tail = [l for l in out.strip().splitlines() if l.strip()]
        print(re.sub(r"\x1b\[[0-9;]*m", "", tail[-1]) if tail else "(no output)")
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
        rc, fails, _ = run_suite(rel)
    finally:
        with open(p(rel), "wb") as f: f.write(data)
    after = sha(read(rel))
    if after != before:
        print(f"{mid}: RESTORE FAILED ({before[:12]} -> {after[:12]})")
        return 3
    assertion = [f for f in fails if "Lua error" not in f and "crashed" not in f and not f.startswith("FAIL -")]
    verdict = "SURVIVED" if rc == 0 else ("KILLED" if assertion else "KILLED*")
    print(f"{mid}: {verdict}  ({why}); restored {before[:12]}")
    shown = assertion + [f for f in fails if f not in assertion]
    for f in shown[:4]: print("    " + f[:220])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
