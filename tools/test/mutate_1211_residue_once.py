# #1211 battery: the residue credit is paid once, only for the stubble a tool clears.
# One mutation for each wrong build in the spec's wrong-build table, plus the rule's other parts.
# The bars are SF-1211-residue_once_spec_test.lua, crop_incorporation_sowing_778_test.lua,
# no_till_om_spec_test.lua, SF-2m-compaction_entry_test.lua and the SF-79 plough pH benches.
#
# The battery works in a TEMPORARY COPY of the repo (src, translations, tools/test with only the
# bars above), so the working tree is never edited. For each mutation: assert the edit LANDED
# (exact occurrence count), run the bars, record KILLED/SURVIVED with the rows that failed, and
# restore the copy's file byte-for-byte (hash-checked) before the next one.
#
# Usage: python3 tools/test/mutate_1211_residue_once.py [id-prefix ...]
import hashlib, os, re, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BARS = ["SF-1211-residue_once_spec_test.lua", "crop_incorporation_sowing_778_test.lua",
        "no_till_om_spec_test.lua", "SF-2m-compaction_entry_test.lua",
        "SF-79-ph_bank_cause_kind_test.lua", "SF-79-plow_ph_routing_test.lua"]
SFS = "src/SoilFertilitySystem.lua"
HM = "src/hooks/HookManager.lua"
RC = HM
CON = "src/config/Constants.lua"

MUTATIONS = [
 # ---- the spec's wrong-build table ----
 ("W01-gate-tilledSinceHarvest", SFS,
  [("    -- #1211: the residue the cultivator worked this tick, before the day cap (see onPlowing).\n    local residueChanged = self:_applyResidueCredit(fieldId, field, residueHa)",
    "    local residueChanged = self:_applyResidueCredit(fieldId, field, (not field.tilledSinceHarvest) and (area or 0) or 0)", 1)],
  "gate on tilledSinceHarvest (set on the first tick): only the first tick pays"),
 ("W02-field-budget-no-pixel-check", SFS,
  [("    local residueChanged = self:_applyResidueCredit(fieldId, field, residueHa)\n\n    local areaHa = area or 0.001\n    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0\n\n    -- Per-day area accumulation cap on the changed-area effects (oxidation, pH, the",
    "    field._resBudget = field._resBudget or field.fieldArea or 1\n    local useHa = math.min(area or 0, field._resBudget); field._resBudget = field._resBudget - useHa\n    local residueChanged = self:_applyResidueCredit(fieldId, field, useHa)\n\n    local areaHa = area or 0.001\n    local fieldAreaHa = field.fieldArea and field.fieldArea > 0 and field.fieldArea or 1.0\n\n    -- Per-day area accumulation cap on the changed-area effects (oxidation, pH, the", 1)],
  "plough: a per-harvest area budget on the field record, no pixel check"),
 ("W03-gate-root-biomass-probe", HM,
  [("            local residueHa = hookMgrRef:_takeResidueHa(cultivatorSelf)",
    "            local residueHa = ((cultivatorSelf._sfCropBiomass or 0) > 0) and 0.01 or 0", 1)],
  "gate on the root _sfCropBiomass point read"),
 ("W04-read-after-clear", RC,
  [("            local cleared = endPx ~= nil and math.max(0, st.startPx - endPx) or 0",
    "            local cleared = endPx or 0", 1)],
  "read the residue in onEndWorkAreaProcessing only (after the clear)"),
 ("W05-growing-crop-is-residue", RC,
  [("                        c.stateFilter:setValueCompareParams(DensityValueCompareType.EQUAL, state)",
    "                        c.stateFilter:setValueCompareParams(DensityValueCompareType.GREATER, 0)", 1)],
  "count any growth state (a growing or ripe crop) as residue"),
 ("W06-shred-mark-alone", RC,
  [("        return total\n    end)\n    if not ok then\n        if not self._residueCountErrorLogged then",
    "        local sm = DensityMapModifier.new(g_currentMission.fieldGroundSystem:getDensityMapData(FieldDensityMap.STUBBLE_SHRED_LEVEL))\n        local sf = DensityMapFilter.new(sm); sf:setValueCompareParams(DensityValueCompareType.GREATER, 0)\n        local shred = 0\n        for _, p in ipairs(paras) do sm:setParallelogramWorldCoords(p[1], p[2], p[3], p[4], p[5], p[6], DensityCoordType.POINT_POINT_POINT); local _, n = sm:executeGet(sf); shred = shred + (n or 0) end\n        return shred\n    end)\n    if not ok then\n        if not self._residueCountErrorLogged then", 1)],
  "gate on the shred mark alone"),
 ("W07-one-cut-state", RC,
  [("            table.sort(cuts)\n", "            table.sort(cuts)\n            cuts = { desc.cutState }\n", 1)],
  "key on growthState == cutState (one state)"),
 ("W08a-count-in-each-start-hook", RC,
  [("    if st ~= nil and st.stamp == now then return end\n", "", 1)],
  "count in each spec's start hook (a combination tool reads twice)"),
 ("W08b-each-end-hook-pays", RC,
  [("    local ha = st.ha or 0\n    st.ha = 0\n    return ha", "    return st.ha or 0", 1)],
  "every end hook of a combination tool takes the same residue"),
 ("W09a-keep-changed-area-exit-cultivator", HM,
  [("            local statsArea = spec.workAreaParameters.lastChangedArea or 0\n            if statsArea <= 0 and residueHa <= 0 then return end\n\n            local isPlowSpec",
    "            local statsArea = spec.workAreaParameters.lastChangedArea or 0\n            if statsArea <= 0 then return end\n\n            local isPlowSpec", 1)],
  "keep the lastChangedArea early exit (cultivator)"),
 ("W09b-keep-changed-area-exit-plough", HM,
  [("            local statsArea = spec.workAreaParameters.lastChangedArea or 0\n            if statsArea <= 0 and residueHa <= 0 then return end\n\n            -- Convert density-map pixels",
    "            local statsArea = spec.workAreaParameters.lastChangedArea or 0\n            if statsArea <= 0 then return end\n\n            -- Convert density-map pixels", 1)],
  "keep the lastChangedArea early exit (dedicated plough)"),
 ("W10a-cells-in-residue-gate-plough", SFS,
  [("    local tx, tz = self._lastTillageX, self._lastTillageZ\n    if tx and tz then\n        local zone = SoilConstants.ZONE\n        -- Cell-factor",
    "    local tx, tz = self._lastTillageX, self._lastTillageZ\n    if tx and tz and (residueHa or 0) > 0 then\n        local zone = SoilConstants.ZONE\n        -- Cell-factor", 1)],
  "leave the plough's pressure cell writes inside the residue gate"),
 ("W10b-cells-in-residue-gate-cultivator", SFS,
  [("    -- so bare ground still loses its weeds, pests and disease here.\n    local tx, tz = self._lastTillageX, self._lastTillageZ\n    if tx and tz then",
    "    -- so bare ground still loses its weeds, pests and disease here.\n    local tx, tz = self._lastTillageX, self._lastTillageZ\n    if tx and tz and (residueHa or 0) > 0 then", 1)],
  "leave the cultivator's pressure cell writes inside the residue gate"),
 ("W12-oxidation-in-residue-gate", SFS,
  [("    if self.settings.residueIncorporation then\n        local omDyn = SoilConstants.OM_DYNAMICS\n        if self:_applyTillageOxidation(field, omDyn and omDyn.OXIDATION and omDyn.OXIDATION.CULTIVATOR, factor, areaHa) then",
    "    if self.settings.residueIncorporation and (residueHa or 0) > 0 then\n        local omDyn = SoilConstants.OM_DYNAMICS\n        if self:_applyTillageOxidation(field, omDyn and omDyn.OXIDATION and omDyn.OXIDATION.CULTIVATOR, factor, areaHa) then", 1)],
  "keep the cultivator oxidation inside the residue gate"),
 ("W13-day-tally-pays", SFS,
  [("    local changed = residueChanged\n    local c = SoilConstants.CULTIVATION",
    "    local changed = residueChanged or self:_applyResidueCredit(fieldId, field, cclampedArea)\n    local c = SoilConstants.CULTIVATION", 1)],
  "pay on the changed area under the day tally (a saved tally, as today)"),
 ("W14-start-only", RC,
  [("            local cleared = endPx ~= nil and math.max(0, st.startPx - endPx) or 0",
    "            local cleared = st.startPx", 1)],
  "count at the start of the tick only"),
 ("W15-no-harvest-ground-filter", RC,
  [("            if harvested > 0 then\n", "            if true then\n", 1),
   ("                                _, n = c.mod:executeGet(c.typeFilter, c.stateFilter, gf)",
    "                                _, n = c.mod:executeGet(c.typeFilter, c.stateFilter); n = (g == reader.grounds[1]) and n or 0", 1)],
  "count cut-state fruit on any ground"),
 ("W16-enum-ground-values", RC,
  [("            local v = fgs:getFieldGroundValue(t)", "            local v = t", 1)],
  "filter the ground map with FieldGroundType enum numbers"),
 ("W17-branch-b-shred", RC,
  [("        return total\n    end)\n    if not ok then\n        if not self._residueCountErrorLogged then",
    "        local sm = DensityMapModifier.new(g_currentMission.fieldGroundSystem:getDensityMapData(FieldDensityMap.STUBBLE_SHRED_LEVEL))\n        local shf = DensityMapFilter.new(sm); shf:setValueCompareParams(DensityValueCompareType.GREATER, 0)\n        local nf = DensityMapFilter.new(reader.crops[1].mod); nf:setValueCompareParams(DensityValueCompareType.EQUAL, 0)\n        for _, p in ipairs(paras) do\n            reader.groundMod:setParallelogramWorldCoords(p[1], p[2], p[3], p[4], p[5], p[6], DensityCoordType.POINT_POINT_POINT)\n            for _, g in ipairs(reader.grounds) do gf:setValueCompareParams(DensityValueCompareType.EQUAL, g); local _, n = reader.groundMod:executeGet(gf, shf, nf); total = total + (n or 0) end\n        end\n        return total\n    end)\n    if not ok then\n        if not self._residueCountErrorLogged then", 1)],
  "pay mulched stubble through the shred mark (branch b) before D6"),
 # ---- the rule's other parts ----
 ("X01-end-recounts-live-areas", RC,
  [("            local endPx = self:_countResiduePixels(st.paras)",
    "            local live = {}\n            for _, q in ipairs(self:_activeWorkAreaQuads(vehicle)) do live[#live + 1] = { q[1].x, q[1].z, q[2].x, q[2].z, q[4].x, q[4].z } end\n            local endPx = self:_countResiduePixels(live)", 1)],
  "the end count reads the work areas active at the end, not the saved ones"),
 ("X02-npk-at-tillage", SFS,
  [("    field.organicMatter = omAfter\n\n    -- The value map: the same per-pixel bump",
    "    field.organicMatter = omAfter\n    field.nitrogen = (field.nitrogen or 0) + 2.5 * factor\n\n    -- The value map: the same per-pixel bump", 1)],
  "the residue pays N again (D1 O1 broken)"),
 ("X03-per-tool-amount", SFS,
  [("    -- #1211: the residue the cultivator worked this tick, before the day cap (see onPlowing).\n    local residueChanged = self:_applyResidueCredit(fieldId, field, residueHa)",
    "    local residueChanged = self:_applyResidueCredit(fieldId, field, residueHa and residueHa * 0.08 / 0.15)", 1)],
  "the cultivator pays its old per-tool fraction (D5a broken)"),
 ("X04-setting-ignored", SFS,
  [("    if not self.settings.residueIncorporation or not field then return false end", "    if not field then return false end", 1)],
  "the residue credit ignores the setting"),
 ("X05-root-crop-counts", CON,
  [("        potato = true, sugarbeet = true, carrot = true, parsnip = true,", "        potato = true, carrot = true, parsnip = true,", 1)],
  "a root crop's cut state counts as residue"),
 ("X06-forage-counts", RC,
  [("    return not (ri.SKIP_CROPS and ri.SKIP_CROPS[name]) and not pf[name]",
    "    return not (ri.SKIP_CROPS and ri.SKIP_CROPS[name])", 1)],
  "a mown forage or grass sward counts as residue"),
 ("X07-stubble-is-green-manure", HM,
  [("        if HookManager.isResidueCutState(fruitDesc, gs)\n           or (mulched", "        if false\n           or (mulched", 1)],
  "harvest stubble also pays green manure (D3 broken)"),
 ("X10-no-union", RC,
  [("    paras = HookManager.residueUnionParas(paras)\n", "", 1)],
  "overlapping work areas are counted once each (a combination tool pays twice)"),
 ("X11-d3-any-ground", HM,
  [("    if FieldGroundType ~= nil\n       and (fs.groundType == FieldGroundType.HARVEST_READY or fs.groundType == FieldGroundType.HARVEST_READY_OTHER) then\n        local mulched",
    "    if true then\n        local mulched", 1)],
  "the green-manure probe drops every cut state, also wheel tracks on SOWN ground"),
 ("X13-mulched-stubble-is-green-manure", HM,
  [("           or (mulched and HookManager.isResidueCutState(fruitDesc, fruitDesc.cutState)) then", "           or false then", 1)],
  "mulched stubble still pays as green manure (D3 broken for crops with a mulched state)"),
 ("X14-residue-only-not-tilled", SFS,
  [("    if clampedArea <= 0 then\n        if residueChanged then\n            -- The pass worked stubble (#738: the field is tilled since the harvest).\n            field.tilledSinceHarvest = true\n            field.noTillActive       = false\n",
    "    if clampedArea <= 0 then\n        if residueChanged then\n", 1)],
  "a residue-only plough tick does not mark the field tilled (the next drill gets the no-till credit)"),
 ("X15-residue-only-not-tilled-cultivator", SFS,
  [("    if cclampedArea <= 0 then\n        if residueChanged then\n            -- The pass worked stubble (#738: the field is tilled since the harvest).\n            field.tilledSinceHarvest = true\n            field.noTillActive       = false\n",
    "    if cclampedArea <= 0 then\n        if residueChanged then\n", 1)],
  "a residue-only cultivator tick does not mark the field tilled"),
 ("X16-reads-value-sum", RC,
  [("                                _, n = c.mod:executeGet(c.typeFilter, c.stateFilter, gf)", "                                n = c.mod:executeGet(c.typeFilter, c.stateFilter, gf)", 1)],
  "the count reads executeGet's first value (the sum of the state values) instead of the pixel count"),
 ("X12-presence-read-inverted", RC,
  [("                    if present > 0 then\n", "                    if present == 0 then\n", 1)],
  "the per-crop presence read skips the crops that are there"),
 ("X08-residue-under-cap", SFS,
  [("    if clampedArea <= 0 then\n        if residueChanged then\n",
    "    if clampedArea <= 0 then\n        if residueChanged then field.organicMatter = field.organicMatter - SoilConstants.RESIDUE_INCORPORATION.OM * math.min(1, (residueHa or 0) / fieldAreaHa) end\n        if residueChanged then\n", 1)],
  "the plough's residue is taken back when the day cap is used up"),
 ("X09-sowing-takes-before-guard", HM,
  [("            if (spec.workAreaParameters.lastChangedArea or 0) <= 0 then return end\n\n            local ok, err = pcall(function()\n                local x, _, z = getWorldTranslation(sowingSelf.rootNode)",
    "            hookMgrRef:_takeResidueHa(sowingSelf)\n            if (spec.workAreaParameters.lastChangedArea or 0) <= 0 then return end\n\n            local ok, err = pcall(function()\n                local x, _, z = getWorldTranslation(sowingSelf.rootNode)", 1)],
  "the sowing hook takes (and drops) the residue before its own guard"),
]

def sha(b): return hashlib.sha256(b).hexdigest()

def make_copy():
    tmp = tempfile.mkdtemp(prefix="mut1211-")
    for d in ("src", "translations"):
        shutil.copytree(os.path.join(ROOT, d), os.path.join(tmp, d))
    t_src = os.path.join(ROOT, "tools", "test")
    t_dst = os.path.join(tmp, "tools", "test")
    os.makedirs(os.path.join(t_dst, "lua"))
    for f in os.listdir(t_src):
        fp = os.path.join(t_src, f)
        if os.path.isfile(fp) and f.endswith((".mjs", ".json")):
            shutil.copy2(fp, t_dst)
    os.symlink(os.path.join(t_src, "node_modules"), os.path.join(t_dst, "node_modules"))
    lsrc = os.path.join(t_src, "lua")
    for f in os.listdir(lsrc):
        if f in BARS or not f.endswith("_test.lua"):
            src = os.path.join(lsrc, f)
            (shutil.copytree if os.path.isdir(src) else shutil.copy2)(src, os.path.join(t_dst, "lua", f))
    return tmp

def run(tmp):
    r = subprocess.run(["node", "run-tests.mjs"], cwd=os.path.join(tmp, "tools", "test"),
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = re.sub(r"\x1b\[[0-9;]*m", "", r.stdout + r.stderr)
    return r.returncode, out.splitlines()

only = sys.argv[1:]
todo = [m for m in MUTATIONS if not only or any(m[0].startswith(o) for o in only)]
tmp = make_copy()
try:
    rc, lines = run(tmp)
    summary = [l for l in lines if "assertions passed" in l]
    if rc != 0:
        print("BASELINE IS NOT GREEN in the copy; fix that before trusting the battery.")
        print("\n".join(lines[-20:]))
        sys.exit(2)
    print("baseline green: " + (summary[-1].strip() if summary else "?"))
    killed, survived, bad = [], [], []
    for mid, rel, edits, why in todo:
        path = os.path.join(tmp, rel)
        original = open(path, "rb").read()
        mutated, ok = original, True
        for old, new, want in edits:
            n = mutated.count(old.encode("utf-8"))
            if n != want:
                print("  !! %s: ANCHOR MISMATCH (%d != %d), mutation NOT applied" % (mid, n, want))
                ok = False
                break
            mutated = mutated.replace(old.encode("utf-8"), new.encode("utf-8"))
        if not ok:
            bad.append(mid)
            continue
        open(path, "wb").write(mutated)
        try:
            assert open(path, "rb").read() == mutated and mutated != original, "edit did not land"
            rc, lines = run(tmp)
        finally:
            open(path, "wb").write(original)
        if sha(open(path, "rb").read()) != sha(original):
            print("  !! RESTORE FAILED for %s" % rel)
            sys.exit(3)
        rows = [l.strip() for l in lines if l.strip().startswith("FAIL ") and "assertions passed" not in l]
        errs = [l.strip() for l in lines if "Lua error" in l]
        if rc != 0:
            killed.append(mid)
            print("  KILLED   %s  [%s]" % (mid, rel))
        else:
            survived.append(mid)
            print("  SURVIVED %s  [%s]" % (mid, rel))
        print("        (%s)" % why)
        for l in (rows + errs)[:3]:
            print("        " + l[:170])
    print("\n==== MUTATION RESULT ====")
    print("killed   %d of %d" % (len(killed), len(todo)))
    print("survived %d %s" % (len(survived), " ".join(survived)))
    print("bad edit %d %s" % (len(bad), " ".join(bad)))
    print("the working tree was never edited; the copy was restored byte-identical after each mutation")
    sys.exit(0 if not survived and not bad else 1)
finally:
    shutil.rmtree(tmp, ignore_errors=True)
