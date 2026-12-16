-- AuthorityDisposition.lua - the 2 m Phase 2 step 1 machine-readable authority inventory.
--
-- One row per SoilValueMaps layer and per non-layer authority (zoneData, coverage claims,
-- CD15 records, field scalars and the four native maps). The gate
-- tools/test/lua/SOIL-2M-P2A-authority_disposition_gate_test.lua audits this table against
-- the REAL SoilValueMaps.LAYER_DEFS, so it cannot drift from the registry it describes, and
-- tools/test/p2a-retirement-gate.mjs verifies each retirement's declared access against the
-- source AST. Both halves run together as `node tools/test/run-p2a.mjs`.
--
-- Pure data: no require, no engine global, no side effect, so the gate can load it alone.
--
-- FIELD NOTES, because later slices key off this table:
--   Writers and readers are expected source references in file.lua:entryPoint form.
--   The Node gate checks native-map and retirement references against the AST.
--   `UNRESOLVED: <why>` records a reference that has not been established.
--   interpolation answers one question: may a consumer interpolate this value spatially
--     between neighbouring cells? State, index, witness and unknown-sentinel layers
--     must be sampled without interpolation. Rows with no neighbouring cells (zone,
--     record, scalar, native) are also categorical.
--   adapters are functions that CONFIGURE a native path without writing it. The gate refuses
--     an adapter that calls an engine write primitive, because that would make it a writer.
--   The Lua gate checks registry coverage, field shape and selected invariants such as
--   visibility, ephemeral layers and categorical sampling. Fields such as grain, reset
--   and saveLoad record expected behavior; the gates do not verify each against its
--   implementation. Native-map entries and declared retirements have source checks.
--   retirements carry a PHASE. `at-cutover` means the old path is STILL LIVE today and its
--     absence proof is queued for the gate named in cutoverGate; the C-D-E activation
--     cutover flips these to `done`, where absence is demanded. Proving absence now would
--     contradict the activation barrier, not satisfy it.

AuthorityDisposition = {
    -- the C-D-E atomic activation cutover gate every at-cutover retirement is queued for
    CUTOVER_GATE = "2M-P2CDE-ACTIVATION",
    rows = {

        -- ── the 20 SoilValueMaps layers, in LAYER_DEFS order ──────────────────────────

        {
            name = "nitrogen", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyFertilizer",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:vmSeedField",
            },
            readers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
              "src/ViabilityMask.lua:ViabilityMask:getCellGrowthInfo",
            },
            reset = "never; applications and daily processes update in place",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "phosphorus", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyFertilizer",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:vmSeedField",
            },
            readers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
              "src/ViabilityMask.lua:ViabilityMask:getCellGrowthInfo",
            },
            reset = "never; applications and daily processes update in place",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "potassium", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyFertilizer",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:vmSeedField",
            },
            readers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
              "src/ViabilityMask.lua:ViabilityMask:getCellGrowthInfo",
            },
            reset = "never; applications and daily processes update in place",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "pH", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyFertilizer",
              "src/PositionalPH.lua:runDelta",
            },
            readers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
              "src/PositionalPH.lua:PositionalPH.sampleWorkAreasPH",
            },
            reset = "never; lime and drift move it",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "organicMatter", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyFertilizer",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:vmSeedField",
            },
            readers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:reliefCheck",
            },
            reset = "never; decay and additions update in place",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "compaction", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_compactPixel",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:relieveCompactionInQuad",
            },
            readers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:compactionMeanInSquare",
              "src/HandfulRead.lua:HandfulRead.assemble",
            },
            reset = "relieved by tillage; daily fade",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "weedPressure", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_vmMirrorDisplayField",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:onStripTill",
            },
            readers = {
              "src/ui/SoilMapOverlay.lua:SoilMapOverlay:_pdaKickBuild",
            },
            reset = "daily recompute from the field scalar mirror",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "pestPressure", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_vmMirrorDisplayField",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyFertilizer",
            },
            readers = {
              "src/hooks/HookManager.lua:HookManager.resolveCellPressure",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
            },
            reset = "daily recompute from the field scalar mirror",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "diseasePressure", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_vmMirrorDisplayField",
              "src/SpatialScouting.lua:SpatialScouting:overlayField",
            },
            readers = {
              "src/hooks/HookManager.lua:HookManager.resolveCellPressure",
              "src/SpatialScouting.lua:SpatialScouting:_sampleTruthAt",
            },
            reset = "daily recompute; the unscouted sentinel is a state, not a value",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "urgency", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_vmMirrorDisplayField",
            },
            readers = {
              "src/ui/SoilMapOverlay.lua:SoilMapOverlay:_pdaKickBuild",
            },
            reset = "mirrored from the field urgency score each display tick",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "yieldEfficiency", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/ZoneYield.lua:ZoneYield:_writeRegion",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_vmMirrorDisplayField",
            },
            readers = {
              "src/ZoneYield.lua:ZoneYield:readCapturedEfficiency",
              "src/ZoneYield.lua:ZoneYield:_readYieldPolygon",
            },
            reset = "captured per harvest; the mirror defers while capture owns the layer",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "organicStatus", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:paintOrganicStatus",
            },
            readers = {
              "src/ui/SoilMapOverlay.lua:SoilMapOverlay:_pdaKickBuild",
            },
            reset = "rebuilt from the certification state on load",
            saveLoad = "rebuilt-not-persisted", mpVisibility = "synced",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "materialAge", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/MaterialDown.lua:MaterialDown:onAgeTick",
              "src/MaterialDown.lua:MaterialDown:noteMaterialAt",
            },
            readers = {
              "src/MaterialDown.lua:MaterialDown:getDaysDownAt",
              "src/HandfulRead.lua:HandfulRead.assemble",
            },
            reset = "daily settle advances the age byte",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "materialWetness", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/MaterialWetness.lua:MaterialWetness:dryPass",
              "src/MaterialWetness.lua:MaterialWetness:wetPass",
            },
            readers = {
              "src/MaterialWetness.lua:MaterialWetness:probeCondition",
              "src/HandfulRead.lua:HandfulRead.assemble",
            },
            reset = "daily settle; rain and sun move it",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "trafficDrag", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/SoilFertilityManager.lua:SoilFertilityManager:_maybeWriteTrafficDrag",
            },
            readers = {
              "src/ZoneYield.lua:ZoneYield:_readTrafficDragPolygon",
              "src/ZoneYield.lua:ZoneYield:_readDragPath",
            },
            reset = "accumulates per pass; decays daily",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "linear",
        },

        {
            name = "growthCreditDays", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/GrowthCredit.lua:GrowthCredit:_writePair",
              "src/GrowthCredit.lua:GrowthCredit:_clearPair",
            },
            readers = {
              "src/GrowthCredit.lua:GrowthCredit:_readPair",
              "src/GrowthCredit.lua:GrowthCredit:_classifyBank",
            },
            reset = "cleared per fruit cycle",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "growthCreditFruit", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/GrowthCredit.lua:GrowthCredit:_writePair",
              "src/GrowthCredit.lua:GrowthCredit:_clearPair",
            },
            readers = {
              "src/GrowthCredit.lua:GrowthCredit:_readPair",
              "src/GrowthCredit.lua:GrowthCredit:_classifyBank",
            },
            reset = "cleared per fruit cycle",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "growthBlockState", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/GrowthBlock.lua:GrowthBlock:_writePair",
              "src/GrowthBlock.lua:GrowthBlock:_clearPair",
            },
            readers = {
              "src/GrowthBlock.lua:GrowthBlock:_readPair",
              "src/GrowthBlock.lua:GrowthBlock:_classifyPairState",
            },
            reset = "cleared when the block resolves",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "growthBlockFruit", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/GrowthBlock.lua:GrowthBlock:_writePair",
              "src/GrowthBlock.lua:GrowthBlock:_clearPair",
            },
            readers = {
              "src/GrowthBlock.lua:GrowthBlock:_readPair",
              "src/GrowthBlock.lua:GrowthBlock:_classifyPairState",
            },
            reset = "cleared when the block resolves",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "groundMembership", kind = "layer",
            grain = "legacy map pixel (2 m standard, 4 m on 16x)",
            writers = {
              "src/ground/GroundConditionCoordinator.lua:GroundConditionCoordinator:_writeMemberBit",
              "src/ground/GroundConditionCoordinator.lua:GroundConditionCoordinator:_membershipRebuild",
            },
            readers = {
              "src/ground/GroundConditionCoordinator.lua:GroundConditionCoordinator:_readMemberBit",
              "src/ground/GroundConditionCoordinator.lua:GroundConditionCoordinator:_armMembership",
            },
            reset = "rebuilt from the condition bytes and native occupancy on arm",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "categorical",
        },

        -- ── the non-layer authorities step 1 names ────────────────────────────────────

        {
            name = "zoneData", kind = "zone",
            grain = "legacy 10 m to 40 m zone cell",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_prePopulateZoneData",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:markBoomCells",
              "src/network/NetworkEvents.lua:SoilFieldUpdateEvent:run",
            },
            readers = {
              "src/hooks/HookManager.lua:readPoint",
              "src/NeighbourCrossing.lua:NeighbourCrossing:sampleFieldNeighbours",
              "src/EstablishmentFailure.lua:EstablishmentFailure:_checkEstablishingField",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
            },
            reset = "never; a client resync preserves the local cell table",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "derived-view", interpolation = "categorical",
            retirements = {
                { id = "ZD-READPOINT-CELL", kind = "inline", access = "zoneData",
                  scope = "src/hooks/HookManager.lua:readPoint",
                  phase = "at-cutover", cutoverGate = "2M-P2CDE-ACTIVATION" },
                { id = "ZD-NEIGHBOUR-CELL", kind = "inline", access = "zoneData",
                  scope = "src/NeighbourCrossing.lua:NeighbourCrossing:sampleFieldNeighbours",
                  phase = "at-cutover", cutoverGate = "2M-P2CDE-ACTIVATION" },
                { id = "ZD-ESTABLISH-CELL", kind = "inline", access = "zoneData",
                  scope = "src/EstablishmentFailure.lua:EstablishmentFailure:_checkEstablishingField",
                  phase = "at-cutover", cutoverGate = "2M-P2CDE-ACTIVATION" },
            },
        },

        {
            name = "coverageClaims", kind = "record",
            grain = "per field per session, cell keyed",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:trackSprayerCoverage",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:markBoomCells",
            },
            readers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:checkPassCoverageNotice",
              "src/hooks/HookManager.lua:HookManager:installOverlapPreventionHook",
            },
            reset = "per product change and at session end",
            saveLoad = "not-persisted", mpVisibility = "server-only",
            disposition = "derived-view", interpolation = "categorical",
            streamedAggregate = "coverageFraction",
            note = "the CELL-KEYED records are server-side and never streamed; only the float aggregate coverageFraction reaches clients (NetworkEvents streamWriteFloat32), so this row is server-only AT THIS GRAIN and the client sees a derived aggregate, not these records",
            retirements = {
                { id = "CC-OVERLAP-DECISION", kind = "inline", access = "sessionCoverageCells",
                  scope = "src/hooks/HookManager.lua:HookManager:installOverlapPreventionHook",
                  phase = "at-cutover", cutoverGate = "2M-P2CDE-ACTIVATION" },
            },
        },

        {
            name = "cd15", kind = "record",
            grain = "CD15 tile and cell record",
            writers = {
              "src/disease/CD15Grid.lua:Store:put",
              "src/disease/CD15Day.lua:D.seed",
            },
            readers = {
              "src/disease/CD15Grid.lua:Store:get",
              "src/disease/CD15Grid.lua:G.validCell",
            },
            reset = "15 day rolling admission window",
            saveLoad = "persisted", mpVisibility = "server-only",
            disposition = "fine-authority", interpolation = "categorical",
        },

        {
            name = "fieldScalars", kind = "scalar",
            grain = "one value per field",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:_processOneDailyField",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyFertilizer",
            },
            readers = {
              "src/hooks/HookManager.lua:HookManager.resolveCellPressure",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:getFieldInfo",
            },
            reset = "never; the daily processes update in place",
            saveLoad = "persisted", mpVisibility = "synced",
            disposition = "derived-view", interpolation = "categorical",
            retirements = {
                { id = "FSC-PEST-FALLBACK", kind = "inline", access = "pestPressure",
                  scope = "src/hooks/HookManager.lua:HookManager.resolveCellPressure",
                  phase = "at-cutover", cutoverGate = "2M-P2CDE-ACTIVATION" },
                { id = "FSC-DISEASE-FALLBACK", kind = "inline", access = "diseasePressure",
                  scope = "src/hooks/HookManager.lua:HookManager.resolveCellPressure",
                  phase = "at-cutover", cutoverGate = "2M-P2CDE-ACTIVATION" },
            },
        },

        {
            name = "nativeWeedMap", kind = "native-map",
            grain = "native weed density map cell",
            writers = {
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:applyWeedMapState",
              "src/EstablishmentFailure.lua:EstablishmentFailure:_clearWeeds",
            },
            readers = {
              "src/specializations/SFNozzleEffects.lua:SFNozzleEffects.readEngineWeedState",
            },
            reset = "engine owned; our writes clear or set whole regions",
            saveLoad = "native-save", mpVisibility = "synced",
            disposition = "native-authority", interpolation = "categorical",
        },

        {
            name = "nativeFruitMap", kind = "native-map",
            grain = "native fruit density map cell",
            writers = {
              "UNRESOLVED: HOLD, EXTERNAL NATIVE WRITER - the base game owns every fruit state transition; no mod-side fruit write exists and none is planned",
            },
            readers = {
              "src/GrowthBlock.lua:GrowthBlock:_readCellState",
              "src/SoilFertilitySystem.lua:SoilFertilitySystem:computeCoveredBurnShare",
            },
            reset = "engine owned",
            saveLoad = "native-save", mpVisibility = "synced",
            disposition = "native-authority", interpolation = "categorical",
            note = "both readers reach the map through FSDensityMapUtil.getFruitTypeIndexAtWorldPos, guarded by pcall; _decodeKey decodes a cell key and reads nothing native, which is why it is not cited",
        },

        {
            name = "nativeSprayMap", kind = "native-map",
            grain = "native SPRAY_LEVEL density map cell",
            writers = {
              "UNRESOLVED: HOLD, EXTERNAL NATIVE WRITER - GIANTS Sprayer:processSprayerArea calls FSDensityMapUtil.updateSprayArea; this mod configures spray types and never writes the map",
            },
            readers = {
              "UNRESOLVED: HOLD, OWED BY P2-F - no mod-side native spray-level readback is established; P2-F must prove it and no earlier slice may borrow that proof",
            },
            reset = "engine owned; cleared by the engine on the next growth step",
            saveLoad = "native-save", mpVisibility = "synced",
            disposition = "native-authority", interpolation = "categorical",
            adapters = {
              "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes",
              "src/hooks/HookManager.lua:HookManager:installDensityMapSprayHook",
            },
            note = "the overlap prevention hook reads sessionCoverageCells, not SPRAY_LEVEL, so it is a coverageClaims reader and not a readback of this map",
        },

        {
            name = "nativeLimeMap", kind = "native-map",
            grain = "native lime level density map cell",
            writers = {
              "UNRESOLVED: HOLD, EXTERNAL NATIVE WRITER - the engine's FSDensityMapUtil.updateLimeArea writes the map after sprayer application; this mod only selects the LIME ground type",
            },
            readers = {
              "UNRESOLVED: HOLD, OWED BY P2-F - no mod-side lime readback exists yet; P2-F owes it and no earlier slice may claim it",
            },
            reset = "engine owned; consumed by the engine's own lime state",
            saveLoad = "native-save", mpVisibility = "synced",
            disposition = "native-authority", interpolation = "categorical",
            adapters = {
              "src/hooks/HookManager.lua:HookManager:registerCustomSprayTypes",
            },
            note = "LIQUIDLIME is registered against LIME's ground type so the engine's own write lands on the lime state rather than the fertilizer state",
        },
    },
}

--- P2-B CARRIER RULE, explicit and testable BEFORE P2-B is implemented.
--
-- Only a 2 m value-map layer carrying fine authority moves to the new SoilFineGrid store.
-- Everything else keeps the carrier it has today: cd15 stays in its own server tile and cell
-- store, zoneData stays a Lua cell table, the native maps stay with the engine. The rule
-- tests `kind` as well as `disposition`, so a non-layer row can never be swept into the new
-- store by its disposition alone; that is why cd15, a fine per-cell authority in its own
-- right, needs no new disposition value to stay out.
function AuthorityDisposition.getsFineGridStore(row)
    return type(row) == "table"
        and row.kind == "layer"
        and row.disposition == "fine-authority"
end
