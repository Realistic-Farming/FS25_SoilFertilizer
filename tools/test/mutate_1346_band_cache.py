# #1346 battery: the per-band hull and pending caches are retired when a field's bands are
# replaced (daily refresh, purchase) or dropped (sale). The bar is SF-1346-band_cache_test.lua.
# For each mutation: assert the edit LANDED (exact occurrence count), run ONLY that bar through a
# filtered copy of run-tests.mjs (written beside it, deleted in finally), record KILLED or
# SURVIVED, restore the file byte for byte and prove the restore with a hash.
# RUN IT ALONE: a battery edits production files in place.
# Usage: py tools/test/mutate_1346_band_cache.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SYS, SN = "src/SoilFertilitySystem.lua", "src/SpatialNutrients.lua"
BARS = ["SF-1346-band_cache_test.lua"]
QUEUE = "                selfSoilSystem:_vmQueueFieldDelta(field, mapKey, amount)\n            end\n            pend[bandKey] = nil\n"

MUTATIONS = [
 ("R1-refresh-retire-dropped", SN, [("    self:_retireBandCache(selfSoilSystem, field)\nend\n\n--- Drop", "end\n\n--- Drop", 1)], "a refresh leaves the old hulls and pending amounts"),
 ("R2-retire-before-replace", SN, [("    field._snBands = self:refreshBands(fieldId, field, poly)\n    self:_retireBandCache(selfSoilSystem, field)\n", "    self:_retireBandCache(selfSoilSystem, field)\n    field._snBands = self:refreshBands(fieldId, field, poly)\n", 1)], "vanished keys are judged against the old bands"),
 ("C1-clear-retire-dropped", SN, [("    field._snBands = nil\n    self:_retireBandCache(selfSoilSystem, field)\n", "    field._snBands = nil\n", 1)], "a sale keeps hulls and pending amounts"),
 ("H1-hulls-kept", SN, [("    field._snBandHull = nil\n", "", 1)], "the first hull of a key is painted for ever"),
 ("H2-hull-only-vanished-keys", SN, [("    field._snBandHull = nil\n", "", 1), ("            pend[bandKey] = nil\n        end\n    end\nend\n", "            pend[bandKey] = nil\n            if field._snBandHull then field._snBandHull[bandKey] = nil end\n        end\n    end\nend\n", 1)], "only a vanished key loses its hull"),
 ("P1-pending-discarded", SN, [(QUEUE, "            end\n            pend[bandKey] = nil\n", 1)], "a vanished key's amount is thrown away"),
 ("P2-pending-not-removed", SN, [(QUEUE, "                selfSoilSystem:_vmQueueFieldDelta(field, mapKey, amount)\n            end\n", 1)], "the amount is queued and also stays pending"),
 ("P3-all-keys-settled", SN, [("        if not live[bandKey] then\n", "        if true then\n", 1)], "a surviving key loses its banded amount every day"),
 ("P4-no-key-settled", SN, [("        if not live[bandKey] then\n", "        if false then\n", 1)], "nothing ever settles uniform"),
 ("P5-clear-retires-before-drop", SN, [("    field._snBands = nil\n    self:_retireBandCache(selfSoilSystem, field)\n", "    self:_retireBandCache(selfSoilSystem, field)\n    field._snBands = nil\n", 1)], "a sale judges the pending keys against the bands it is dropping"),
 ("P6-pending-table-wiped", SN, [("    local pend = field._snPend\n    if not pend then return end\n    local live", "    local pend = field._snPend\n    field._snPend = nil\n    if not pend then return end\n    local live", 1)], "surviving keys lose their amounts with the table"),
]

def sha(b): return hashlib.sha256(b).hexdigest()

def make_runner():
    src = open(os.path.join(ROOT, "tools/test/run-tests.mjs"), "r", encoding="utf-8").read()
    anchor = "let testFiles = allTestFiles;"
    assert src.count(anchor) == 1, "runner anchor"
    dst = src.replace(anchor, 'let testFiles = allTestFiles.filter((f) => %s.includes(f));' % repr(BARS).replace("'", '"'))
    path = os.path.join(ROOT, "tools/test/_run-1346-selected.mjs")
    open(path, "w", encoding="utf-8").write(dst)
    return path

def run(runner):
    r = subprocess.run(["node", runner], cwd=os.path.join(ROOT, "tools/test"), capture_output=True, text=True)
    out = r.stdout + r.stderr
    fails = [l.strip() for l in out.splitlines() if l.strip().startswith("FAIL") and ":: " in l]
    return r.returncode, fails, out

prefixes = sys.argv[1:]
bad = 0
runner = make_runner()
try:
    code, fails, out = run(runner)
    if code != 0:
        print("CONTROL: the bar does not pass on the unmutated tree"); print(out[-1500:]); sys.exit(2)
    print("CONTROL: the bar passes unmutated")
    for mid, rel, edits, what in MUTATIONS:
        if prefixes and not any(mid.startswith(x) for x in prefixes): continue
        path = os.path.join(ROOT, rel)
        orig = open(path, "rb").read(); h = sha(orig)
        crlf = b"\r\n" in orig
        text = orig.decode("utf-8")
        ok = True
        for a, b, n in edits:
            if crlf:
                a = a.replace("\n", "\r\n"); b = b.replace("\n", "\r\n")
            if text.count(a) != n:
                print(f"{mid}: ANCHOR count {text.count(a)} != {n}"); ok = False; break
            text = text.replace(a, b)
        if not ok: bad += 1; continue
        try:
            open(path, "wb").write(text.encode("utf-8"))
            assert sha(open(path, "rb").read()) != h, "the mutation did not change the file"
            code, fails, out = run(runner)
        finally:
            open(path, "wb").write(orig)
        assert sha(open(path, "rb").read()) == h, "restore failed"
        killed = code != 0
        if not killed: bad += 1
        print(f"{mid}: {'KILLED' if killed else 'SURVIVED'} ({len(fails)} failing rows, exit {code}) - {what}")
finally:
    try: os.remove(runner)
    except OSError: pass
print("ALL KILLED" if bad == 0 else f"{bad} PROBLEM(S)")
sys.exit(1 if bad else 0)
