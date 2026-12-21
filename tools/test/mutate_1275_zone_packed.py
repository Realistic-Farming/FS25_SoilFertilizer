# #1275 battery: a field's zone cells travel in the StateLedger block as one string (zonePacked), both
# shapes are read for good, and a string that cannot be trusted sends that field to soilData.xml.
# The bars are stateledger_roundtrip_test.lua, SF-1275-zone_fallback_manager_test.lua and
# SF-1275-zone_ledger_path_test.lua. For each
# mutation: assert the edit LANDED (exact occurrence count), run ONLY those three bars through a
# filtered copy of run-tests.mjs (written beside it, deleted in finally), record KILLED or SURVIVED,
# restore the file byte for byte and prove the restore with a hash.
# RUN IT ALONE: a battery edits production files in place.
# Usage: py tools/test/mutate_1275_zone_packed.py [id-prefix ...]
import hashlib, os, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SYS, MGR = "src/SoilFertilitySystem.lua", "src/SoilFertilityManager.lua"
BARS = ["stateledger_roundtrip_test.lua", "SF-1275-zone_fallback_manager_test.lua", "SF-1275-zone_ledger_path_test.lua"]

MUTATIONS = [
 ("P1-precision-lost", SYS, [('string.format("%.17g", n)', 'string.format("%.6g", n)', 1)], "numbers written with 6 digits: no longer exact"),
 ("P2-nonfinite-kept", SYS, [("    if n ~= n or n == math.huge or n == -math.huge then n = 0 end\n", "", 1)], "a nan or infinity is written as text, not 0"),
 ("P3-default-ph-zero", SYS, [("packZoneNumber(cell.pH, 6.0)", "packZoneNumber(cell.pH, 0)", 1)], "a missing pH packs as 0, not the old default 6.0"),
 ("P4-key-guard-dropped", SYS, [('type(cell) ~= "table"\n           or string.find(cellKey, "[;,%c]") ~= nil then', 'type(cell) ~= "table" then', 1)], "a key with a comma or semicolon is packed and corrupts the string"),
 ("U1-count-check-dropped", SYS, [('    if n ~= expectedCount then return nil, "read " .. n .. " cells, expected " .. tostring(expectedCount) end\n', "", 1)], "a short or long string is trusted"),
 ("U2-duplicate-key-dropped", SYS, [('        if cells[key] ~= nil then return nil, "a cell key appears twice" end\n', "", 1)], "a repeated key overwrites a cell silently"),
 ("U3-nonfinite-parse-kept", SYS, [("if x == nil or x ~= x or x == math.huge or x == -math.huge then", "if x == nil then", 1)], "an infinite value is accepted on read"),
 ("A1-format-ignored", SYS, [("if e.zonePackedFormat == SoilFertilitySystem.ZONE_PACK_FORMAT then", "if true then", 1)], "an unknown format number is read as format 1"),
 ("A2-fallback-mark-dropped", SYS, [("                    self._zoneXmlFallback[fieldId] = why\n", "", 1)], "a broken string marks nothing, so soilData.xml is never read"),
 ("A3-old-reader-dropped", SYS, [("            if e.zoneData then\n                for cellKey, cell in pairs(e.zoneData) do\n                    f.zoneData[cellKey] = {", "            if false then\n                for cellKey, cell in pairs(e.zoneData) do\n                    f.zoneData[cellKey] = {", 1)], "the old zoneData reader is gone: an old save loses its cells"),
 ("B1-always-old-shape", SYS, [("                if packed == nil then\n                    local zt = {}", "                if true then\n                    local zt = {}", 1)], "the block is still written one entry per cell"),
 ("B2-count-dropped", SYS, [("                    e.zonePackedCount  = packedCount\n", "", 1)], "the count is not stored beside the string"),
 ("B3-format-dropped", SYS, [("                    e.zonePackedFormat = SoilFertilitySystem.ZONE_PACK_FORMAT\n", "", 1)], "the format number is not stored"),
 ("U4-value-count-weakened", SYS, [("if nt ~= 10 then", "if nt < 10 then", 1)], "a cell with an eleventh value is accepted"),
 ("T1-terminator-not-required", SYS, [("    if packed ~= \"\" and string.sub(packed, -1) ~= \";\" then return nil, \"the string is cut short\" end\n", "", 1)], "a string cut inside its last number is accepted"),
 ("T2-terminator-not-written", SYS, [("    return table.concat(parts, \";\") .. \";\", n\n", "    return table.concat(parts, \";\"), n\n", 1)], "the string is written without its last terminator"),
 ("L1-negative-keys-unpackable", SYS, [("string.find(cellKey, \"[;,%c]\") ~= nil", "string.find(cellKey, \"[;,%c%-]\") ~= nil", 1)], "production keys with a minus fall back to the old shape for those fields"),
 ("M1-restores-every-field", MGR, [("local f = marks[fieldId] ~= nil and sys.fieldData[fieldId] or nil", "local f = sys.fieldData[fieldId]", 1)], "the fallback overwrites fields whose ledger cells were fine"),
 ("M2-marks-not-cleared", MGR, [("    sys._zoneXmlFallback = nil\n", "", 1)], "the marks outlive the restore"),
 ("M3-call-removed", MGR, [("        self:_restoreZoneCellsFromXML()\n", "", 1)], "loadSoilData never runs the fallback"),
 ("M4-cells-not-read", MGR, [("if f ~= nil and sys:_readZoneCellsXML(xmlFile, fieldKey, f.zoneData) > 0 then", "if f ~= nil then", 1)], "the fallback finds the field but reads no cells"),
]

def sha(b): return hashlib.sha256(b).hexdigest()

def make_runner():
    src = open(os.path.join(ROOT, "tools/test/run-tests.mjs"), "r", encoding="utf-8").read()
    anchor = "let testFiles = allTestFiles;"
    assert src.count(anchor) == 1, "runner anchor"
    sel = ",".join(BARS)
    dst = src.replace(anchor, 'let testFiles = allTestFiles.filter((f) => %s.includes(f));' % repr(BARS).replace("'", '"'))
    path = os.path.join(ROOT, "tools/test/_run-1275-selected.mjs")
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
        print("CONTROL: the bars do not pass on the unmutated tree"); print(out[-1500:]); sys.exit(2)
    print("CONTROL: the three bars pass unmutated")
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
