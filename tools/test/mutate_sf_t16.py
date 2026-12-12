# Soil T16 mutation battery: the never-initialized guard in saveSoilData (src/SoilFertilityManager.lua).
# Bar: tools/test/lua/SF-T16-save_never_initialized_test.lua (selected by --loads src/SoilFertilityManager.lua,
# which also runs the neighbouring save bars). Each mutant must be KILLED; anchors apply exactly once; every file
# is restored byte-identical (hash-checked).
# Usage (from the repo root): python3 tools/test/mutate_sf_t16.py [id-prefix ...]
import hashlib, os, re, subprocess, sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def p(rel): return os.path.join(ROOT, rel)

MGR = "src/SoilFertilityManager.lua"
GUARD = "    if self.soilSystem.isInitialized ~= true then\n"
CARRY = "        self:_carryForwardSoilFiles(savegamePath)\n"
GUARD_BLOCK = (GUARD + '        SoilLogger.info("saveSoilData: the soil system did not start this session, so the saved soil files are carried forward")\n'
               + CARRY + "        return\n    end\n")

MUTATIONS = [
 ("M01-guard-removed", MGR, [(GUARD_BLOCK, "", 1)], "a never-started system saves its empty data over the file"),
 ("M02-false-counts-started", MGR, [(GUARD, "    if self.soilSystem.isInitialized == nil then\n", 1)], "an explicit false passes the guard"),
 ("M03-nil-counts-started", MGR, [(GUARD, "    if self.soilSystem.isInitialized == false then\n", 1)], "an unset flag passes the guard"),
 ("M04-guard-on-enabled", MGR, [(GUARD, "    if self.settings == nil or self.settings.enabled ~= true then\n", 1)], "a mod switched off in the session no longer saves its loaded data"),
 ("M05-no-return", MGR, [(CARRY + "        return\n", CARRY, 1)], "the guard logs and goes on to write"),
 ("M06-inverted", MGR, [(GUARD, "    if self.soilSystem.isInitialized == true then\n", 1)], "a started system is the one skipped"),
 ("M07-empty-data-heuristic", MGR, [(GUARD, "    if next(self.soilSystem.fieldData or {}) == nil then\n", 1)], "skips on empty fieldData: a started system with no fields is skipped"),
 ("M08-guard-after-create", MGR,
  [(GUARD_BLOCK, "", 1),
   ('    local xmlFile = createXMLFile("soilData", xmlPath, "soilData")\n',
    '    local xmlFile = createXMLFile("soilData", xmlPath, "soilData")\n' + GUARD_BLOCK, 1)],
  "the file is already created (truncated) when the guard fires"),
 ("M09-guard-after-layers", MGR,
  [(GUARD_BLOCK, "", 1),
   ("    local indexStamp = nil\n", GUARD_BLOCK + "    local indexStamp = nil\n", 1)],
  "the value layers are saved before the guard fires"),
 ("M10-wrong-field", MGR, [(GUARD, "    if self.soilSystem.initialized ~= true then\n", 1)], "the guard reads a flag the system never sets"),
 ("M11-not-nil-counts-started", MGR, [(GUARD, "    if self.soilSystem.isInitialized ~= nil then\n", 1)], "any set flag is skipped, even true"),
 ("M12-server-only", MGR, [(GUARD, "    if g_server == nil then\n", 1)], "the guard tests the wrong thing (server) and skips a started system on a bench"),
 ("M16-no-overwrite", MGR, [("pcall(copyFile, liveDir .. \"/\" .. name, target, true)", "pcall(copyFile, liveDir .. \"/\" .. name, target, false)", 1)], "a stale staged file is kept"),
 ("M17-failed-counts", MGR, [("if okCopy and res ~= false and ", "if okCopy and ", 1)], "a copy that returned false is counted as done"),
 ("M22-no-sidecar", MGR, [(' or name == "sfMaterialDown.xml"', "", 1)], "the MaterialDown sidecar is lost"),
 ("M23-no-empty-warn", MGR, [("    if matched == 0 then\n", "    if false then\n", 1)], "an empty live folder carries nothing and says nothing"),
 ("M24-no-target-check", MGR, [(" and (fileExists == nil or fileExists(target)) then", " then", 1)], "a copy that leaves no file is counted as done"),
 ("M25-no-scouting", MGR, [(' or name == "sfSpatialScouting.xml"', "", 1)], "the scouting file is lost"),
 ("M13-no-carry", MGR, [(CARRY, "", 1)], "the guard skips the write but copies nothing: the file is lost (the in-game result)"),
 ("M14-no-layers", MGR, [(' or name:match("^sfSoilMap_.*%.grle$")', "", 1)], "soilData.xml is kept but the value layers are lost"),
 ("M15-no-xml", MGR, [('name == "soilData.xml" or ', "", 1)], "the layers are kept but soilData.xml is lost"),
 ("M18-copies-folders", MGR, [("type(name) == \"string\" and not f.isDirectory\n", "type(name) == \"string\"\n", 1)], "a folder named like a layer is copied"),
 ("M19-copies-all", MGR, [('           and (name == "soilData.xml" or name == "soilDisease.xml" or name == "sfMaterialDown.xml"\n                or name == "sfSpatialScouting.xml" or name:match("^sfSoilMap_.*%.grle$")) then', "           then", 1)], "every file of the save is copied, not only the soil files"),
 ("M20-same-dir", MGR, [("    if liveDir == stagingDir then return 0 end\n", "", 1)], "the real folder is copied onto itself"),
 ("M21-wrong-folder", MGR, [('"savegame" .. tostring(mi.savegameIndex)', '"savegame"', 1)], "the real folder is built without the save index"),
]

def sha(b): return hashlib.sha256(b).hexdigest()
def run(rel):
    r = subprocess.run(["node", "run-tests.mjs", "--loads", rel], cwd=os.path.join(ROOT, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    return r.returncode, out.splitlines()

only = sys.argv[1:]
todo = [m for m in MUTATIONS if not only or any(m[0].startswith(o) for o in only)]
for rel in sorted(set(m[1] for m in todo)):
    rc, _ = run(rel)
    if rc != 0:
        print("BASELINE IS NOT GREEN for %s; fix that before trusting the battery." % rel)
        sys.exit(2)
print("baseline green")

killed, survived, bad = [], [], []
for mid, rel, edits, why in todo:
    path = p(rel)
    original = open(path, "rb").read()
    crlf = b"\r\n" in original
    enc = lambda s: (s.replace("\n", "\r\n") if crlf else s).encode("utf-8")
    mutated, ok = original, True
    for old, new, want in edits:
        n = mutated.count(enc(old))
        if n != want:
            print("  !! %s: ANCHOR MISMATCH (%d != %d), mutation NOT applied" % (mid, n, want))
            ok = False
            break
        mutated = mutated.replace(enc(old), enc(new))
    if not ok:
        bad.append(mid)
        continue
    open(path, "wb").write(mutated)
    try:
        assert open(path, "rb").read() == mutated and mutated != original, "edit did not land"
        rc, lines = run(rel)
    finally:
        open(path, "wb").write(original)
    if sha(open(path, "rb").read()) != sha(original):
        print("  !! RESTORE FAILED for %s" % rel)
        sys.exit(3)
    rows = [l.strip() for l in lines if l.strip().startswith("FAIL ") and "assertions passed" not in l]
    if rc != 0:
        killed.append(mid)
        print("  KILLED   %s  [%s]" % (mid, rel))
    else:
        survived.append(mid)
        print("  SURVIVED %s  [%s]" % (mid, rel))
    print("        (%s)" % why)
    for l in rows[:3]:
        print("        " + l[:170])

print("\n==== MUTATION RESULT ====")
print("killed   %d" % len(killed))
print("survived %d %s" % (len(survived), " ".join(survived)))
print("bad edit %d %s" % (len(bad), " ".join(bad)))
print("all files restored byte-identical (hash-checked)")
sys.exit(0 if not survived and not bad else 1)
