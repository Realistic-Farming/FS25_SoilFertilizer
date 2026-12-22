# SF-T7 (hook cleanup) mutation battery: the bale hooks' cleanup rows and uninstallAll's
# early return (src/hooks/HookManager.lua). Rows live in SF-T7-hook_cleanup_spec_test.lua.
# Each mutation bends one clause and must be KILLED by a named row; the anchor must match
# exactly once; the file is restored byte for byte and proved by hash.
# Usage (from the repo root): python3 tools/test/mutate_sf_t7_hook_cleanup.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

HM = "src/hooks/HookManager.lua"
R = '    self:register(Bale, "register", origRegister, "Bale.register (yard ladder birth)")\n'
D = '    self:register(Bale, "delete", origDelete, "Bale.delete (yard ladder death)")\n'
S = '    self:register(cls, "addToStorage", original, "AbstractBaleObject.addToStorage (yard ladder storage frame)")\n'
G = "    if not self.installed and #self.hooks == 0 and self._clientJoinListener == nil then return end\n"

MUTATIONS = [
 ("B1-birth-row-dropped", HM, [(R, "", 1)], "no cleanup row for Bale.register"),
 ("B2-delete-row-dropped", HM, [(D, "", 1)], "no cleanup row for Bale.delete"),
 ("B3-storage-row-dropped", HM, [(S, "", 1)], "no cleanup row for addToStorage"),
 ("B4-birth-row-wrong-key", HM, [(R, R.replace('"register"', '"delete"'), 1)], "the birth row restores the wrong key"),
 ("B5-delete-row-wrong-original", HM, [(D, D.replace("origDelete", "Bale.delete"), 1)], "the delete row stores the wrapper as the original"),
 ("B6-storage-row-wrong-target", HM, [(S, S.replace("cls,", "Bale,"), 1)], "the storage row targets Bale, not the storage class"),
 ("B7-storage-row-wrong-original", HM, [(S, S.replace("original,", "cls.addToStorage,"), 1)], "the storage row stores the wrapper"),
 ("G1-old-early-return", HM, [(G, "    if not self.installed then return end\n", 1)], "uninstallAll returns while installed is false"),
 ("G2-guard-or", HM, [(G, "    if not self.installed or #self.hooks == 0 then return end\n", 1)], "uninstallAll returns whenever installed is false, even with rows"),
 ("G3-guard-always-return-empty", HM, [(G, "    if #self.hooks == 0 then return end\n", 1)], "the client-join listener is skipped on an empty row list"),
 ("G4-installed-left-true", HM, [("    self.hooks = {}\n    self.installed = false\n    SoilLogger.info(\"All hooks uninstalled\")", "    self.hooks = {}\n    SoilLogger.info(\"All hooks uninstalled\")", 1)], "installed not reset"),
 ("G5-rows-kept", HM, [("    self.hooks = {}\n    self.installed = false\n    SoilLogger.info(\"All hooks uninstalled\")", "    self.installed = false\n    SoilLogger.info(\"All hooks uninstalled\")", 1)], "rows not cleared, a second uninstall runs them again"),
 ("G6-forward-order", HM, [("    for i = #self.hooks, 1, -1 do\n        local hook = self.hooks[i]\n        if hook.cleanup then\n            hook.cleanup()\n            SoilLogger.debug(\"Cleaned up", "    for i = 1, #self.hooks do\n        local hook = self.hooks[i]\n        if hook.cleanup then\n            hook.cleanup()\n            SoilLogger.debug(\"Cleaned up", 1)], "unwinds oldest first"),
] + [
 ("G7-cleanup-not-protected", HM, [("local okC, errC = pcall(hook.cleanup)", "local okC, errC = true, hook.cleanup()", 1)], "a throwing cleanup aborts the unwind"),
]

def sha(b): return hashlib.sha256(b).hexdigest()


def run_suite():
    r = subprocess.run(["node", "run-tests.mjs"], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = r.stdout + r.stderr
    strip = lambda l: (re.sub(r"\x1b\[[0-9;]*m", "", l).strip()
                       .encode("ascii", "replace").decode("ascii"))
    fails = [strip(l) for l in out.splitlines() if "FAIL" in l and "assertions passed" not in l]
    crashes = [strip(l) for l in out.splitlines() if "Lua error while loading/running" in l]
    return r.returncode, fails, crashes


only = sys.argv[1:]
rc, fails, crashes = run_suite()
if rc != 0:
    print("BASELINE IS NOT GREEN; fix that before trusting any mutation result.")
    for l in fails[:10]:
        print("   " + l)
    sys.exit(2)
print("baseline green")

killed, crashkills, survived, badedit = [], [], [], []

for mid, rel, edits, why in MUTATIONS:
    if only and not any(mid.startswith(o) for o in only):
        continue
    path = p(rel)
    with open(path, "rb") as f:
        original = f.read()
    crlf = b"\r\n" in original
    enc = lambda s: (s.replace("\n", "\r\n") if crlf else s).encode("utf-8")

    ok, mutated = True, original
    for old, new, want in edits:
        ob, nb = enc(old), enc(new)
        n = mutated.count(ob)
        if n != want:
            badedit.append((mid, "anchor matched %dx, expected %d" % (n, want)))
            print("  !! %s: ANCHOR MISMATCH (%d != %d), mutation NOT applied" % (mid, n, want))
            ok = False
            break
        mutated = mutated.replace(ob, nb, want)
    if not ok:
        continue

    with open(path, "wb") as f:
        f.write(mutated)
    with open(path, "rb") as f:
        landed = f.read()
    if landed == original or landed != mutated:
        with open(path, "wb") as f:
            f.write(original)
        badedit.append((mid, "edit did not land"))
        print("  !! %s: EDIT DID NOT LAND" % mid)
        continue

    try:
        rc, fails, crashes = run_suite()
    finally:
        with open(path, "wb") as f:
            f.write(original)
    with open(path, "rb") as f:
        if sha(f.read()) != sha(original):
            print("  !! %s: RESTORE FAILED, stopping" % mid)
            sys.exit(3)

    named = [l for l in fails if l.startswith("FAIL ")]
    if rc != 0:
        killed.append(mid)
        tag = "KILLED  "
        if crashes and not named:
            crashkills.append(mid)
            tag = "KILLED* "
    else:
        survived.append((mid, why))
        tag = "SURVIVED"
    print("  %s %s  [%s]" % (tag, mid, rel))
    print("        (%s)" % why)
    for l in named[:4]:
        print("        " + l[:170])
    for l in crashes[:2]:
        print("        CRASH " + l[:170])

print("\n==== MUTATION RESULT ====")
print("killed   %d (of which %d only by a Lua error, marked KILLED*)" % (len(killed), len(crashkills)))
print("survived %d" % len(survived))
for mid, why in survived:
    print("   SURVIVED %s: %s" % (mid, why))
print("bad edit %d" % len(badedit))
for mid, why in badedit:
    print("   BAD EDIT %s: %s" % (mid, why))
print("all files restored byte-identical (hash-checked per mutation)")
sys.exit(1 if (survived or badedit or crashkills) else 0)
