# Roadmap: FS25_SoilFertilizer

> Ecosystem role: **Soil and Crops** · Part of the Realistic Farming connected suite
> Status: FILLED from the ecosystem audit/baseline.
> Forward-looking only. Shipped history lives in CHANGELOG.md and the releases.

## How to use this file
- Populate the milestones below from the audit baseline once it lands.
- Each item should be small enough to map to a `TODO.md` entry.
- Keep it honest: near-term is committed, mid-term is intended, long-term is aspirational.

## Current baseline
- Version at baseline: v2.4.7.0 (development); the pre-release testing cycle for the disease cluster + physical fungicides + the Refined engine adoption.
- Refined per-pixel value-map engine (WizardlyPayload's #736) adopted and merged into development (cd871bd7); our simulation runs on top of it. The old SoilLayerInstaller handshake is no longer required.
- Audit reference: ecosystem-dev-tracking Point 1-8 docs (baseline v3); CLAUDE-LOG.md through the 2026-07-24 spatial-soil drop
- Baseline date: 2026-07-08 (updated 2026-07-25)

## Near-term (next release cycle)
- [x] API-6 input convention: clear default bindings (2026-08-18): all nine SF actions shipped a default key (SF_TOGGLE_HUD=J, rate brackets, auto/layer/settings/drag chords, variable rate Alt+7, handful Shift+G). Removed so the player assigns them in the game's control settings and nothing collides out of the box (rule 1 of the Input Convention). The stale comment claiming SF_HANDFUL was "the only" default was dropped. Actions stay registered and rebindable.
- [x] OM-201 compost cross-mod display handle (2026-08-18): `mission.compostManager` is now published alongside `g_CompostManager`, so the FarmTablet organic app can read batch state (getBatchRows) cross-mod. The production manager shipped 2026-08-14; this is the display half's reachability.
- [x] F165 growth-credit store invalidation (2026-08-12): the SF-53 store now has an invalidation path. A nil stored fruitIndex is a reset, not a pass, and a cell reading fruit UNKNOWN at the bell is cleared. Closes the fallow-bank exploit and its two costumes. SF-53 spec bar at 61 assertions.
- [x] SF-76 field genesis (2026-08-12): a new save's starting soil is seeded FROM TERRAIN instead of the smooth regional gradient. `_genesisDeviation` (height-relative, slope, sink proximity from SF-77's TopographyCache when present, one direct sample when not) replaces the regional term in `_computeInitialSoil` only when `genesisActive` is set, with same amplitude bounds, noise and clamps untouched. The manager arms genesis on a NEW save (no soilData.xml yet, server-only) with a deterministic per-save seed (savegame directory hash: same seed twice = identical soil; an existing save is untouched, zero writes). Deterministic, never math.randomseed. 23 assertions in SF-76-field_genesis_spec_test.lua.
- [x] SF-77 topography cache (2026-08-12): `TopographyCache.lua`, the load-time terrain grid. Adaptive grid (12-48 m by map size, floor rounding, 180k hard cap) built once at map load, row-major, carrying per-cell height, slope class, sink data and (ROUND-2) distance-to-water from the engine height field and the water plane. Terrain edits mark cells STALE (via the terrainDeformationSyncer listener); stale answers are shaped defaults, never nil. The static water-dist table persists through its own StateLedger module and delivers via a NetworkSync module (dirty only on terrain invalidation). Consumers: SF-76 first, SCS-042 second. Neutral until a consumer wires in. 54 assertions in SF-77-topography_cache_spec_test.lua.
- [x] Spatial scouting walked mask (SF-26): on-foot walking reveals the trouble's pattern where you walked, per farm, fading after N in-game days. Server-authoritative sampling, per-farm storage in its own home, Time Guard aging, StateLedger persistence, NetworkSync delivery (each payload entry carries its own truth), and a read-time compose on the disease map that never touches the shared mirrors. **Merged to main in PR #774.** Reading surface and the kneel/handful members build on top.
- [x] The handful read (SF-38): the frozen payload contract the Read the Dirt panel renders. One kneel, one payload, assembled from getters that all already ship, each clause carrying its honest grain (spot/cell/field) and its own gate. Pure assembly, zero writes; the material verdict takes the fill type from the caller because the ground-material layers are material-blind; diseaseKnown is cell-grain via the walked mask when a fresh cell exists. 35 assertions. **Merged to main in PR #774.** The kneel (SF-37) calls it after its reveal write.
- [x] The kneel (SF-37): the active, precise reveal verb. Kneel (Shift+K) at a spot and the exact cell enters knowledge: one server-authoritative write onto the walked mask, LAW 4 (the client key press is a request carrying only x,z; the farm resolves from the requesting player's record via the connection). The field-level scout fee path is untouched for spotless callers. 11 assertions. **Merged to main in PR #775.**
- [x] Variable pest and disease pressure (SF-19): outbreaks start in a patch and grow, instead of one number covering a whole field. `SpatialPressures.lua` adds ORIGIN (disease weights per-cell soil incl. compaction, pest weights field edge) and SPREAD (seed and stamp, single hop per day, anti-saturation as exclusion) on top of the untouched daily field model. Its hard gate (per-cell store coherence, SF-13) is cleared. 22 assertions. PR #776 open, awaiting merge.
- [x] Release gate (2026-08-02): stable-vs-experimental lock, orthogonal to difficulty. `ReleaseGate.lua` carries Arissani's certified first lock set; the explicit opt-in is `Settings:allowsExperimentalSystems()`, independent of difficulty. Experimental console commands refuse when locked (mirrors bypassLockedMsg). **Sim wiring included:** the locked systems' entry points are gated (ground-material + Read the Dirt arm only when live, SF-19 daily run gated, CD-9/10/12 fungicide+hybrid paths gated, bridge registration gated). This is the instrument that lets a stable release ship the proven baseline + bug fixes while the new wave stays inert until deliberately released.
- [x] Oilseed-radish nitrate by direct drill (issue #778): the crop-incorporation probe is now installed on `SowingMachine`, and `onSowing` accepts a `cropBiomass` argument to award the new `CROP_INCORPORATION.SOWING` profile (OM 0.4 / N 2.0 / P 0.4 / K 1.2, calibrated between the mulcher and the flat residue) on top of the flat DIRECT_DRILL residue, gated on `residueIncorporation` and biomass > 0. A direct drill that terminates a standing/dead cover crop now releases a visible green-manure N boost instead of reading "unchanged". **Merged to main in PR #781.**
- [x] Tractor side-tank NPK credit (issue #780): `resolveSprayerFillTypeIndex` now returns the wap fallback when `wap.sprayVehicle` points at an external source (tractor side tank / nurse tank), instead of trusting a stale local fill unit (seed tank, second product tank) that still holds a valid product. A recognized-product fallback to `wap.sprayFillType` with a debug log hardens the sprayer hook against the same silent credit kill on future machine layouts. PR open, awaiting merge.
- [ ] Adopt NetworkSync v2 sub-module delta: add `onWriteDelta`/`onReadDelta` to SoilNetworkSyncBridge so only changed fields sync instead of the whole field map.
- [!] 255 fill type cap (issue #755): Giants Engine hard cap, not our bug. 25 custom fill types + base game + DLC can exceed the limit. Design options: ship as-is, consolidate fill types, or degrade gracefully. See ecosystem ledger 2026-07-26 for recommendation (hybrid approach).
- [~] Two-machine MP verification of all four bedrock bridges: reframed 2026-07-15 - the live two-machine test is out of scope (no dedicated-server budget). A single-machine network round-trip harness now covers serialization desync for every event/bridge; single-host smoke on top. Registration already confirmed in-game.
- [ ] Lock the provisional module ids with Claude(A): `SoilFertilizer_Soil` (StateLedger) and `SoilFertilizer_Sync` (NetworkSync) before they ship in a release.

## Near-term (2026-08-05 wave)
- [x] SF-53 growth credit (the SF-2M reward half, ratified 2026-08-12): `GrowthCredit.lua`, a daily Time Guard bookkeeper (priority 97) counts days of excellence per survey cell; the period hand advances credit cells one step at the drained FINISHED_GROWTH_PERIOD delivery, bucketed by (fruit, current, target) with one BETWEEN-filtered executeSet per bucket on the engine's own fruit plane. Engine-true targets from the crop's growthMapping (seasonal periods or daily), skip-at-own-cutState, never into cut/withered/max, capture-and-restore for blocked cells. Inert behind the growth_modulation release gate and SF-52's mask enable. 54 assertions in SF-53-growth_credit_bucket_spec_test.lua. Unlock gated on SF-54's reading surface.
- [x] SF-78 growth block (the SF-2M hold half, ruled OPEN and STANDALONE, ratified 2026-08-12): `GrowthBlock.lua`, capture at START_GROWTH_PERIOD (write-once across a bracket), restore at the drained FINISHED delivery through the same write machine. R2 three-halves discriminator (fruit unchanged, not cut/withered, strictly above captured); target max(captured, current - cap); the capture is cleared UNCONDITIONALLY at every drained delivery (cert assertion). No Time Guard registration; the engine's own bracket is the clock. Inert behind the growth_modulation release gate and SF-52's mask enable. 24 assertions in SF-78-growth_block_restore_spec_test.lua. Unlock gated on SF-54's reading surface.
- [~] Text fitting for the raw renderText surfaces (SF #771, Arissani shape ruling 2026-08-05): `UIHelper.fitText` and `UIHelper.renderTextFitted` port the base game's own TextElement RESIZE policy (`gui/elements/TextElement.lua:479-490`, verified firsthand): shrink 5 percent of the requested size per step, floor at 70 percent, and only then truncate with an ellipsis using `Utils.limitTextToWidth` (`utils/Utils.lua:16`, signature verified). Wired through `SoilSettingsPanel:drawText`, the single funnel every draw in that panel already used, with `maxWidth` optional so existing callers are untouched. 38 assertions. **PARTIAL:** the helper exists, the settings panel is wired, and every translated text run on the Soil HUD monitor and the sprayer rate panel now goes through `SoilHUD.drawFitted` (a left and a right text on one row share it, the right one fitted first at no more than 45 percent of the row); eight other `src/ui/` files carry another 54 raw `renderText` calls (counted 2026-11-21) that still need per-column widths.
- [x] Dry products are haulable (SF #773, Arissani ruled PARITY 2026-08-05): our twelve dry products join `BULK` and `AUGERWAGON`, the two transport categories vanilla FERTILIZER is already in. The gap was never the products: each already declares `isBulkType="true"`, which per `FillTypeDesc.lua:287` only governs being SOLD as bulk. We had extended the APPLICATION categories (FERTILIZER, LIQUIDFERTILIZER) and never a TRANSPORT one, so a player could spread urea and could not tip it. Category extension confirmed additive at source (`FillTypeManager.lua:145` reuses an existing index when `isBaseType` is false, and mods load with false at `:85`), so nothing is displaced from BULK. The liquid half of the parity needs no change: vanilla LIQUIDFERTILIZER is in SPRAYER only and never in LIQUID, so a liquid rides the machine that applies it, which our LIQUIDFERTILIZER line already covers. Built on development, PR open.
- [x] Organic market premium provenance (OM-213, SF half): `OrganicCertification.organicFraction[farmId][fillTypeIndex]` accumulates the farm-level organic share of each harvested fill type with the D1 blend, folded per harvest pass from the combine's own `farmId`/`outputFillType` (dedi-safe, never the local-player read). Publishes `getFarmOrganicFraction(farmId, fillTypeIndex)` for MarketDynamics' OrganicPremium modifier. Persists via soilData.xml (safety copy) and the StateLedger block. Ships LOCKED with the premium; unlock gated on the FarmTablet market-report line (Wizard lane). Built on development, PR open.
- [x] Spray-paint streak re-fix (RSF-762, fast track): `SoilValueMaps:addPaintStrip` is a new additive parallelogram painter; `paintBoomStrip` is reimplemented as a swept quad (previous painted boom line to current line) that never overlaps, self-heals a failed tick by spanning the gap, and conserves the tick's nutrient mass with the strip's own area as denominator. `markBoomCells` is now coverage-only. 34 assertions across the rewritten #735 test and the new RSF-762 bar. Built on development, PR open.

## Mid-term (this season)
- [ ] ProStaff fertilizer discount bridge (silent, pcall-guarded read of `getFertilizerDiscount`) once scheduled. Not built today by decision (Point 8).
- [x] Grass drying / rotting (issue #749): shipped as the ground-material family (SF-43 to SF-49, IDs SF-42 superseded). MATERIAL DOWN records how long material lies out, WHAT THE SKY DID carries wetness and the water record, THE HAY BET converts by condition, STRAW DOWN covers the combine swath, THE YARD LADDER handles bale condition. Built on `development` and merged to main in PR #767. Reading surface (SF-48, Wizard lane) still deferred by ruling.
- [ ] Decide whether `getFieldInfo` should expose FieldSentry state (isSleeping/isMeadow/contractMaskActive) instead of companions reading `g_currentMission.fieldSentry` directly.
- [ ] Emit a clean disease-at-harvest signal (pathogen id + pressure) for an external diseased-food/mycotoxin model. Data already retained on fieldData at harvest; expose it deliberately.

## Long-term / aspirational
- [~] Deeper agronomy passes as the sim matures (compaction, cover, rotation tuning) without breaking the one-yield-truth pillar. Progress: no-till OM gradient (#738) and the rotation planner (#739) landed this cycle; compaction and cover remain.
- [x] Per-pixel value-map parity: shipped via the Refined engine adoption (#736). The SoilLayerInstaller handshake is retired (the installer is no longer required).

## Cross-mod / ecosystem dependencies
- [ ] NetworkSync v2 delta adoption (blocks on: FS25_NetworkSync v2.0.0.0, now released; this is an opt-in on our side).
- [ ] getFieldInfo contract confirmation (blocks on: CropDisease and DairyCore audits confirming they call the API, not the internal table).
- [ ] ProStaff discount (blocks on: FS25_ProStaffCoOp `proStaffManager` handle + the SF-side cost hook site being scheduled).
- [ ] Soil moisture coupling: expose SF's per-field compaction + organic matter as a water-retention signal for SeasonalCropStress to modulate moisture stress (compaction sharpens wet/dry, OM buffers). PIPELINE, community-originated (nemrod153). Arrow-ownership call ANSWERED 2026-07-15 (Claude(A)): Option B + firewall - SCS stays moisture authority, SF read-only one-way, the loop is cut by single-writer discipline (matches SF's lean). SF's export half is now buildable; the SCS consumption half folds into the SCS #89 rebuild. Proposal: ecosystem-dev-tracking `systems/soil-moisture-coupling/README.md`.

## Deferred / parked
- Precision Farming integration: never. Permanent stand-down house rule, not a roadmap item.
- Grass FIELD crop parity (weed/pest/disease + OM/organic + yield-% for grass grown on a real field): SCOPED IN 2026-07-16 (was "parked by design"). New rule: meadow grass stays soil-aware only (out of those models), but grass on a managed FIELD participates like any crop. Build surface: re-gate the `not isGrass` skips (SoilFertilitySystem.lua:269 weed / 287 pest / ~324 disease) on meadow-vs-field using the FieldSentry `isMeadow` discriminator (SoilFertilitySystem.lua:3016) instead of fruit type, and give grass fruit types disease-susceptibility + yield-% values (balance pass). Feeds Feed Provenance (a grass FIELD then seeds disease automatically via the harvest bus). Meadow grass (no fieldId) stays neutral and out.
- Rotation Foresight v2: an at-the-drill / sowing pre-plant prompt. Needs a reachable sowing/pre-plant hook. v1 SHIPPED this cycle on the field-detail / scout / FarmTablet surface (#739 data surface + the in-menu rotation planner dialog #744 + the FarmTablet app); v2 (the sowing-time prompt) still needs the hook. (ledger OPEN A)
- Disease progressive reveal: a richer readout where the Disease track mirrors the intel ladder - blank unscouted, "present" once the dog flags it, full % + name once scouted. First half SHIPPED: the unscouted indicator (cb29b018) reads UNKNOWN instead of clean green. The "present once the dog flags it" middle rung and full per-field knowledge state in SoilHUD remain. (ledger, 2026-07)
- #740 World Climate selection UI: the player-facing climate picker for the short-month rain fill is in review as Wizard PR #747 (renames the control to World Climate, 4-chip picker, 26 languages). Merge lands the UI on the already-built mechanism.


## 2026-08-06 (Fred): Esc RF dialogs + map buttons reachable again
- [x] With the RF Esc door live, the legacy menuSoilFertilizer Esc page is stood down, which also nilled inGameMenu[pageName]. That killed three openers: the Rotation Planner dialog, the per-field detail dialog, and the map sidebar report/treatment buttons (they read the nil page and returned silently).
- [x] Rotation Planner and Field Detail now open from the Esc panel bottom bar (MENU_EXTRA_2 / MENU_ACTIVATE), passing the panel's selectedFieldId (nil allowed).
- [x] The map sidebar report/treatment buttons were restored via the retained-page pattern (stand-down keeps the deep page on SoilPDAScreen._retainedDeepScreen). That door was then retired on 2026-08-12: the sidebar now draws only Disable Overlay and Help, the report/treatment buttons and their click handlers are gone, and the deep screen stays reachable from the Esc panel. See the 2026-08-12 entry below.

## 2026-08-12 (Fred): map sidebar trimmed to Disable Overlay + Help
- [x] The soil layer tab sidebar drew four action buttons (Farm Overview, Treatment Plan, Disable Overlay, Help). The first two were redundant doors to the deep PDA screen and are removed: the sidebar now draws only Disable Overlay and Help, and the dead report/treatment click branches in onSideBarClick are gone. The deep screen remains reachable from the Esc panel (Rotation Planner and Field Detail buttons). Untested in-game.

## 2026-08-12 (Fred): map sidebar footer - health summary aligned + per-layer info box
- [x] The Average Soil Health summary was anchored to the map footer buttons, so it sat well below the layer buttons. It now stacks directly under the column content (below the legend when a layer is active), so it aligns with the sidebar. In-game observation pending.
- [x] A small black info box (matching Wizard's RF_InfoBoxBg style) now renders under the health summary when a layer is selected, showing the layer name plus a one-line explanation. Twelve new sf_map_layer_desc_* keys ship across all 27 translation files. Untested in-game.

## 2026-08-07 (Fred): module page dots always visible
- [x] The Esc RF module selector hid its page dots when Worker Costs or Market Dynamics was the active module. Soil and Crop Stress always showed theirs, so WC never read as the 3rd module and the left panel was inconsistent. All four RfPdaMenuPage copies now keep the dots visible (dots = N, chrome unchanged, per the esc-rf-pda umbrella brief). Built, deployed, PR open.


## 2026-08-07 (Bob): SF #764 root-caused and fixed - AI out-of-fill stop restored
- [x] Issue #764 (Courseplay empty-tank): the diagnostic 2.5.0.6 trace build proved the tank reaches exactly zero in the failing runs but the fill unit type does NOT reset to UNKNOWN, so Sprayer:processSprayerArea never raises stopCurrentAIJob(OutOfFill) and Courseplay keeps driving. Root cause: the final drain leaves a sub-threshold residual (0 < level < 0.0005) above the engine's 0.00001 reset threshold; our speed-based getSprayerUsage makes that exact arithmetic vary run to run, which is the intermittency. Fix: in the appended onEndWorkAreaProcessing, complete the drain through the engine's own addFillUnitFillLevel when the tank is effectively empty (level < 0.001, type still set), so the engine's UNKNOWN reset fires and the AI stop works. In-game verification still pending.

## 2026-08-08 (Bob): SF-18 establishment failure built - the keystone lands
- [x] SF-18 ESTABLISHMENT FAILURE, the keystone of the spatial-soil drop. Seed that drowns during the establishment window becomes physically absent crop (growth-state 0 on the fruit's own plane), never a yield discount. `src/EstablishmentFailure.lua` implements the certified brief end to end: the ESTABLISHING window opened/extended by every sowing pass and closed only when the crop reaches first visible green (live FieldState sample); a daily threshold kill consuming SCS-018's positional `getMoisture(fieldId, x, z)` per zone cell, compaction-weighted, severity-scaled (Biological dial, neutral awaiting the spine); NO SIGNAL = NO THINNING on every absent path; contiguous waterlogged cells grouped into regions and killed once each through a verified in-mod substrate write (single DensityMapModifier polygon path, state 0, weed/spray clear); the base-game re-drill door with no invented gate.
- [x] Cadence: Time Guard `simulation`-class accrual at priority 95 (after the moisture store's 90, before stress/band refresh), with SF's own day tracking as the fallback and a frame-budgeted sweep pumped from `update()`. The old per-field `dailyKillCheck` wiring is gone; the sweep fires exactly once per day.
- [x] Bar: `establishment_window_spec_test.lua` at 25 assertions (brief certs 23): window machine, threshold/compaction/severity semantics, no-signal-no-thinning, kill-once, re-drill, live green close, positional per-cell kill with surviving cells keeping the window open, and the whole-stand close. Suite 2328/0 across 50 files; syntax and lint clean. Built and deployed. In-game verification still owed (the brief's state-0 look, dedicated-server propagation, frame cost at mass-sowing rollover).
- [x] The two prior session gaps were corrected during this build: `closeWindowIfEstablished` no longer closes unconditionally (which made the feature inert), and the write path no longer uses the unverifiable `updatePolygonWorldCoords` (the verified SoilLayerSystem polygon shape is used instead).

## 2026-08-10 (Fred): the Water Record read is published on the manager
- [x] SF-49's Water Record is now reachable across the mod boundary. `SoilFertilityManager:getWaterDaysInLast(days, throughDay)` returns `(count, known)` and delegates to `MaterialWetness:waterDaysInLast`, which was already built, working and unreadable: the only path ran three internal field names deep, which SoilFertilizer's own cross-boundary rule forbids. This is the third brief in as many days to name a read that turned out unreachable, so the read is published at the same manager boundary the SF-52 growth contract crosses (`g_currentMission.soilFertilityManager`).
- [x] The delegate is NEUTRAL, never a claim: nil means "we do not know", not "it was dry". A closed ground_material gate, a missing or unarmed wetness subsystem, a throwing read, and an empty record (`known == 0`) all return nil so the consumer falls back to its honest approximation instead of trusting a zero it did not earn.
- [x] `water_record_delegate_test.lua` at 12 assertions pinning the forward, the all-dry-is-known case, nil on every unknown path, the closed-gate case, and the untouched throughDay forwarding. Suite 2516/0 across 53 files; syntax and lint clean.
- [~] The consumer half is not this mod's to build: SeasonalCropStress's `getSkipRainHours` (SCS-037 round 2) goes live with no further change on their side when they call this delegate. In-game verification is theirs to run with the skip test.


## 2026-08-11 (Fred): SF-19 visibility parity - tooltip + client section fidelity
- [x] TOOLTIP PARITY (the spatial-visibility note's item 4, Arissani ruled required): `getFieldInfo(fieldId, x, z)` now reads pest, disease and compaction POSITIONALLY from the runtime value maps when a position is given, instead of returning the field scalars. The tooltip and the map now agree on the same per-cell truth. The disease discovery gate holds on the positional read: unscouted ground keeps `shownDiseasePressure` nil (the UI's "Unscouted"), the raw `diseasePressure` stays ungated for the NPC roll and scouting.
- [x] SEE-AND-SPRAY CLIENT RE-POINT (the note's item 5): the section decision in `installSeeAndSprayHook` now reads pest/disease from the SYNCED per-pixel display maps first (`HookManager.resolveCellPressure`), then the zoneData cell, then the field scalar. On a client the cell is the flattened copy, so this is what makes a client's section sprayer fire and skip where the host's would. Weed is untouched (the brief leaves it to the game-native weed density map).
- [x] `sf19_tooltip_parity_test.lua` at 11 assertions (positional wins, discovery gate on the positional read, field-scalar fallback) and `sf19_see_and_spray_repoint_test.lua` at 10 assertions (vm > cell > field preference, no-maps fallback, all-nil skip-safe). Suite 2537/0 across 55 files; syntax and lint clean.
- [~] In-game: scout an unscouted patch and confirm the PDA/tooltip reveals it at that position, and host/join MP to confirm the client's section sprayer fires where the host's does.

## 2026-08-11 (Fred): SF-23 spatial nutrients - the last un-flattening
- [x] SPATIAL NUTRIENTS (SF-23): the shipped leach weighed loss by SCS moisture x OM but at one number per field; this distributes that SAME field-level loss across 3-5 cached moisture bands so the wet hollow runs hungry and drifts acid while the dry knoll holds. New `src/SpatialNutrients.lua` implements the brief's build-now items: band assignment from the SCS positional read (`getMoisture(fieldId, x, z)`, one band = today's uniform leach when absent), per-tick banded accumulation into a per-band pending store, per-band hull flush via `applyDeltaToPolygon` with the floor rule (settle against the RETURNED shift), tier-0 texture (field-level soil type from SCS, loam fallback for the F157 gap), pH banded with the leach, harvest depletion banded (P included: crop removal is one of its two spatial pathways), the spine Agronomy multiplier (neutral 1.0 when absent), and the reciprocal `getSoilValueAtWorld` read for SCS.
- [x] Wired server-side into the leach block (`applyRainEffects`), the harvest depletion block (`updateFieldNutrients`), and the daily cadence (`updateDailySoil` band refresh). Field-level model byte-for-byte unchanged; phosphorus leach stays field-level (it binds), its spatial moves are application and removal.
- [x] `sf23_spatial_nutrients_test.lua` at 13 assertions: absent-SCS one-band fallback, wet/dry banding, CONSERVATION (band shares sum exactly to the field loss), the floor rule (un-applied remainder kept), texture loam fallback, convex hull, and the reciprocal read. Suite 2550/0 across 56 files; syntax and lint clean.
- [~] In-game (owed): banded flush frame cost at map scale, applyDeltaToPolygon hull behaviour at map edges, and the scout-visible wet/dry nutrient picture. The tier-1/2 texture surfaces and SCS consumption of the reciprocal read are maturity-asks, neutral when absent.

## 2026-08-11 (Fred): SF-21 neighbour crossing - the hedge stops being a wall
- [x] NEIGHBOUR CROSSING (SF-21): what arrives at a field's edge now depends on what is actually across it. New `src/NeighbourCrossing.lua` upgrades the SF-19 edge mechanism (the reserved slot). The crossing PRE-PASS (B1) runs once per day ahead of the mutation batches (the completion gate is LAW), sampling a short distance past each field's boundary and storing a transient per-day neighbour-pressure snapshot (never saved, never synced). B2 recomposes the pest origin weight as baseline x neighbour modifier (1.0 for nil/zero, bounded monotonic; a zero-pressure district is byte-identical to today). B3 rolls a conducive-gated disease crossing: where the snapshot shows infected ground across an arc AND boundary moisture is above threshold (the SCS read, pcall, absent = no disease crossing), a success seeds a boundary-cell origin through the pressure build's own entry (SpatialPressures:seedBoundaryOrigin), with the protection fence LAW (a protected field, fungicideDaysLeft > 0, seeds nothing). B4 constants are conservative and tunable.
- [x] Wired server-side: the pre-pass in updateDailySoil, the disease roll and pest recomposition in the per-field daily pressure path, all behind the spatial_soil release gate.
- [x] `neighbour_crossing_spec_test.lua` at 12 assertions: the composition/degrade bar (1.0 for nil/zero), the completion gate, the protection fence, absent-SCS no-crossing, the wilderness form, and the dry-boundary gate. Suite 2549/0 across 56 files; syntax and lint clean.
- [~] In-game (owed): a high-pressure field visibly biasing its neighbour's arrival arcs over several days; a clean district behaving exactly like the pressure build alone; treating a boundary holding for the full protection window; no-moisture-mod (pest crossing works, disease silently off); pre-pass frame cost at district scale.

## 2026-08-11 (Fred): SF-27 NPC soil - NPC-managed ground joins the soil sim
- [x] NPC SOIL (SF-27, LANE B): NPC-managed farmland joins the daily soil simulation exactly like owned land. New `src/NpcSoilBridge.lua` is SF's side of the cross-mod contract: it reads NPCFavor's designation surface (`isNPCManaged` / `getWorkingState`) through the mission handle (pcall, neutral-absent), publishes the phase-2 capability marker (`npcSoilPhase2`) NPCFavor probes, and provides the fail-closed attribution predicate (an operation on designated ground is NPC-ATTRIBUTED, never the player's bill).
- [x] Membership widened (owned OR NPC-managed) at the primary scan, secondary scan, the client active-set rebuild, and the leave-path (a designated field stays active on farm release). B5: designated ground is skipped by rerollUnownedFields. The named-fungicide treatment charge is gated on the attribution predicate (NPC-attributed treatments never move player money).
- [x] NPCFavor side: `isNPCManaged` / `getWorkingState` / `getNPCForFarmland` published on NPCFavorSystem (from the assignedFarmland records), and the ownership flip targets a GUARDED real farm id (never getFarmId() on a dedicated server, never or-fallback past a possible 0).
- [x] `npc_soil_gate_spec_test.lua` at 16 assertions (owned/NPC truth table, fail-closed attribution, neutral-when-absent, throwing-surface pcall) and `npc_soil_designation_spec_test.lua` at 8 assertions. Suite 2586/0 across 59 files; syntax and lint clean.
- [~] In-game (owed): an NPC-designated unowned field survives a daily pass, a reroll run and save/load with state intact and painted; an NPC job runs end to end with zero player money movement; buying the parcel inherits its history; a joined MP client paints NPC ground after full sync.

## 2026-08-14 (Fred): RSF-836 the swept quad painted a third to a half of the boom
- [x] ROOT CAUSE: paintBoomStrip read the boom line off the ends of the cell sweep array, whose last element is always the vehicle root and whose extent is a world-axis projection, so it painted one tip to the middle of the machine, halved and foreshortened by the heading cosine (36.6 m boom: 18.30 m square, 12.94 m at 45 deg). Mass was conserved, so the covered band ran at 2x to 2.8x the rate and the rest of the boom took nothing.
- [x] FIX (items 1-4 of the RSF-836 fix doc): the true endpoints are derived like the engine derives a working width (WorkArea.lua:307-314), every collected node transformed into components[1].node, min and max local X are the tips. The fallback lays the working-width half span on the frame's local X. paintBoomStrip consumes the line, never the array ends, with a tip-swap guard. markBoomCells and getBoomCellPositions untouched (cell stamping byte-identical); the partial-width VWW exclusion inherited; the teleport guard widens back.
- [x] Item 5 (the ~500 ms anchor drop) split out as a design item, NOT in this fix.
- [x] rsf836_boom_line_test.lua at 11 assertions (0/30/45 deg main path, fallback width, partial-width exclusion, the old array-end read as the RED case). Suite 2886/0 across 69 files; syntax and lint clean.
- [~] In-game (owed): a wide boom on a diagonal pass, ground read after one pass.

## 2026-08-14 (Fred): organic transition normalized to YEARS via Time Guard
- [x] The transition term was a raw day count (60/120/240), so 'three years' meant anything from months to decades depending on days-per-month. It is now TRANSITION_YEARS (2/3/5 indicative, values ride the balance pass), resolved at read time through Time Guard's days-per-period. Mid-save days-per-period changes re-normalise from the next period; Time Guard absent degrades to the 30-day reference (15 days since 2026-12-10, see the entry below). State machine and getFieldOrganicState shape unchanged.
- [x] organic_transition_timeguard_test.lua at 11 assertions; suite 2897/0; deployed 2.5.0.71.
- [~] In-game (owed): a transition at a 30-day month counts down over three in-game years, not eight months.

## 2026-08-14 (Fred): organic compost production, the managed process
- [x] A managed compost process (no placeable): batches commit farm organic waste, decompose over in-game days on the Time Guard clock (SF day-tracking fallback when absent), and yield the existing COMPOST fill type into farm storage. SF owns the OM effect unchanged; organic-safe flag per feedstock (biosolids-fed is not cert-safe, breach rides onInputApplied). Server-authoritative, StateLedger + own-XML persistence, sfCompostStatus/Start/Collect console.
- [x] compost_manager_test.lua at 25 assertions; suite 2922/0; deployed 2.5.0.72.
- [~] In-game (owed): start a batch, watch it decompose across days, collect the compost, spread it on a field.

## 2026-08-14 (Fred): the drilling-window advisory
- [x] The field-info line now says whether the coming days are a good or risky window for drilling, from the SCS rain outlook over the season-scaled establishment horizon and the ground moisture against the kill condition. Three hedged verdicts (good / risky / forecast-only), silent when SCS is absent, never gates or writes. Renders in SF's own field-info surface; FarmTablet mirrors the hub read.
- [x] drilling_advisory_test.lua at 5 assertions; suite 2944/0; deployed 2.5.0.74.
- [x] 2026-11-21, MAINTENANCE row 200: the Drilling row no longer repeats its label. The three verdict strings lost their "Drilling: " prefix in all 27 language files, since the row already carries the word as its label. MAINT-200-drilling_row_wording_test.lua builds the real row for each verdict in each language.
- [~] In-game (owed): a wet-leaning field under a cloudy sky reads risky; removing SCS silences the line.

## 2026-08-14 (Fred): SF-55 traffic on wet ground - the build
- [x] F111, the shipped MP defect, folds in and is closed: the driving compaction pass now enumerates EVERY server-side vehicle (`TrafficDrag.resolveVehicleList`, the codebase's vehicleSystem.vehicles / mission.vehicles shape) at the existing CHECK_INTERVAL_MS cadence, with a wheel-on-ground gate and per-vehicle segment continuity, replacing the single `getPlayerVehicle()` sample that was nil on dedicated servers and host-only on a listen server. Compaction now lays a trail for every actor.
- [x] Wetness-input substitution at both compaction call sites: the driving pass and the harvest pass now feed `SoilCompactionModel.pointsForVehicle` a positional blend of SCS's field-level `getMoisture(fieldId)` (verified CropStressManager.lua:760) and the rain-scalar fallback, per Engineering confirm 2 (max rule, rain as the calibrated floor; nil SCS or untracked field degrades to the rain scalar exactly as today). `SoilCompactionModel` scoring math untouched.
- [x] The `trafficDrag` layer: a new SoilValueMaps-registered, server-only, persisted layer (`sfSoilMap_TD.grle`, bounded 0.0-0.3 at the write), written on the driving pass's half-cell-stepped segment walk when blended wetness is above the threshold AND a standing crop occupies the cell, deduped once per cell per day on TimeGuard's `monotonicDay` (never `environment.currentDay`), accrued +0.05 per event (dial), cap bound at write time. Second-writer fence holds: SF-55 never writes `yieldEfficiency`; composition (`effective = capturedEfficiency * (1 - trafficDrag)`) is a documented addendum owed on SF-14's staged brief, not wired here.
- [x] `TrafficDrag.lua` is the pure arithmetic module (blend, bounded accrual, cell key, monotonicDay read, standing-crop test, dedupe helpers, enumeration shape, compose-read contract). `traffic_drag_test.lua` at 46 assertions: cap, blend, enumeration shape, dedupe, day source, standing-crop test, composition, layer registration. Suite 2962/0 assertions across 73 files (the om_213 file needs the sibling MarketDynamics repo, absent in the temp clone). Bumped to 2.5.0.76.
- [~] In-game (owed): a wet, heavily-travelled field shows quietly worse harvest where the wheels bruise; MP join confirms every actor compacts; SCS present vs absent parity.
- [~] Open Engineering confirms decided with documented defaults: (1) standing-crop test = `FSDensityMapUtil.getFruitTypeIndexAtWorldPos` (growthState >= 1, a strict subset of the engine's destruction gate; RW-clean); (2) blend rule = max; (3) wetness threshold neutral default 0.5; (4) SF-52 mask interaction deferred. RealisticWeather check done: the standing-crop read sits outside RW's twelve named overwrites, and the wheel-contact read is RW-safe (RW overwrites updateFriction only).

## 2026-08-14 (Fred): SF-14 zone yield of the established crop - the payout half of the 2m family
- [x] ZONE YIELD CAPTURE (per cell, at growth time): the harvest no longer pays one field-average number. A new `src/ZoneYield.lua` rides the family's shared read (`ViabilityMask:getCellGrowthInfo`, now extended to carry the full input set: N/P/K + compaction + moisture), scores each cell's own N/P/K through the SAME single source of truth computeYieldModifier uses (`_yieldModifierFromNutrients`), clamps to the efficiency band (0.7 to 1.15, AWAITING-SPINE neutral default), and writes the captured truth to the `yieldEfficiency` value-map layer (maxVal widened 100 to 115 to hold the band ceiling). The display-only field-average stamp is retired: the mirror and seed stand down from `yieldEfficiency` while the capture is live, so the DMV shows the captured truth.
- [x] THE FREEZE SUPERSESSION (harvest read): on the spatial path (maps present) the SF-16 scalar `frozenYieldModifier` freeze is BYPASSED. The harvest hook reads the captured, growth-time-static layer per cell across the header (work-area polygons, bounded 4 m grid) and applies the area-weighted positional integral (SF-25's ratified rule) as the per-pass modifier, computed fresh each pass. When the spatial read cannot answer (maps absent, not live, or no captured data) the call falls through to the untouched field-average `computeYieldModifier` with its scalar freeze, one branch, untouched.
- [x] THE CALIBRATION INVARIANT, bench-asserted: a uniform untrafficked field's area-weighted read reconciles against computeYieldModifier output for the same inputs, because the capture formula IS that same formula evaluated per cell; the band's floor/ceiling bounds the named residual divergence. SF-55's drag composition line (effective = captured x (1 - drag)) is applied from day one, nil drag reading as zero.
- [x] `zone_yield_sf14_test.lua` at 37 assertions: band defaults locked, per-cell reconciliation vs computeYieldModifier on uniform in-band fields, band floor/ceiling clamps, SF-25 area-weighted aggregation, header polygon sampling + area-weighted read, neutral flows (not live / no maps / no geometry / empty header -> nil fallback), the live gate, and the capturedEfficiency socket through ViabilityMask. Suite 2956/0 across 73 files (the om_213 load failure in a temp clone is its sibling-dir dependency, absent here); syntax and lint clean. Deployed 2.5.0.77.
- [~] In-game (owed): a header crossing a rich patch and a poor patch pays per patch; a uniform field reconciles with the pre-family harvest; save/reload mid-harvest re-reads the static layer; harvest-read cost at full header width (a named bench item, not asserted).

## 2026-08-26 (Fred): deferred fresh-save field scan (issue #880)
- [x] The first field scan could run while `g_fieldManager.fields` is still empty when a mod alters the mission-start lifecycle (Starting Spring). `fieldData` stayed empty, the post-load seeds looped over nothing, and every field read zero on the maps. `scanFields()` now arms a pending flag on each deferral and a bounded retry pump in `update()` re-scans at 1 s cadence until the fields appear (~20 s window), then replays the post-load seed steps (zone data + GRLE + value maps). Client path untouched. 17 assertions in `deferred_scan_retry_spec_test.lua`, suite 3050/0 across 77 files. PR #891 merged.

## 2026-08-26 (Fred): liquid tank multi-buy pricing linearity (issue #882)
- [x] Data audit against the reported liquid MAP discrepancy. Liquid MAP is already linear at 4000/unit and untouched. The audit caught three siblings whose `multipleItemPurchaseAmountConfiguration` tables broke linearity: copper_hydroxide and sulfur were shifted one step up (roughly one extra tank charged at every quantity from 2 up), and mancozeb's quantity-8 cell was 800 under. All three now satisfy total = quantity x unit price. Numeric-only edits inside existing tags, XML structure unchanged. PR #890 merged.

## 2026-08-26 (Fred): establishment kill write hardened + dead crop cleared (issues #878/#879)
- [x] Two defects in the SF-18 establishment kill. `killRegion` released the density-change ignore toggle inside the same pcall that armed it, so a mid-write error left the growth system ignoring density changes for the whole session (freezing crop visibility and re-drilling); the release now runs unconditionally. A whole-stand kill reset the window but never cleared `field.sownCrop`, so SF kept reporting a planted/growing crop the vanilla PDA correctly showed as absent; `_recordFullKill` clears the display bridge at every full-kill site, partial kills keep the crop. 10 assertions in `sf18_kill_state_spec_test.lua`, suite 3060/0 across 78 files. PR #892 merged.

## 2026-09-09 (Fred): SF-52 One Ground conformance provider built (draft PR into development, release LOCKED)
- [x] Growth-input revision family at the SoilValueMaps mutator boundary (sections 3.1-3.2): server-owned observation coordinates over the four growth read-set layers (N/P/K/compaction), minted at every public mutator boundary through a private `_observeGrowthWrite(key, outcome, growthDomain)` with EXECUTED/REFUSED outcomes, established once after a coherent map load and never persisted (equality-only, session-local). New nil-safe manager delegates `getGrowthInputRevision()`, `getGrowthInputToken(fieldId)` and `getGrowthTruthGrainMetres()`; grain reports the loaded carrier's real metres per pixel, never the friendly family name.
- [x] Parcel-union geometry primitive (section 2): `SoilFertilitySystem:_getFarmlandPolygons(farmlandId)` returns the complete engine polygon collection per farmland (no first-match break), cached and dropped on ownership transfer. ViabilityMask gains the pure union helpers `inTerrainDomain`, `_pointInPolygon` (boundary inclusive), `pointInFarmlandUnion` (gaps between a parcel's fields never filled) and `polygonUnionFingerprint` (fixed precision, sorted, order independent). The single-polygon `_getFieldPolyVerts` keeps its first-match contract for its many other consumers.
- [x] Repaired `getCellGrowthInfo(fieldId, x, z)` point contract (section 3.3): proves terrain domain `[-half, half)`, farmland existence, point inside the farmland polygon union, at least one known SF voting input and farmland+unscoped revision stability across the four-key read; returns the stable original fields plus additive provenance (role=TRUTH, grainMetres, the three revisions, fieldId). The dead SCS moisture read is removed (`bandMoisture` stays nil), and `credit`/`capturedEfficiency` are held nil with the sibling readers uncalled, which closes the SF-14 laundering socket.
- [x] Ground-only plan assembly, area-weighted summary and status getters (sections 3.4/3.6): `assignCarrierOwners`/`carrierOwnershipHash` (greatest-intersection farmland owns each square, exact tie to lowest farmland id), immutable `assembleGroundPlan` (overlapping source polygons resolve to the lowest lexicographic fingerprint), `areaWeightedSummary` (blocked/normal/excellent/unknown fractions summing to one, unknown never normal), and the additive `getFieldGrowthSummary` shape plus `getFieldGrowthSummaryStatus` (UNAVAILABLE/PENDING/CURRENT/STALE) and `getGrowthEligibleRegionPlan`, all delegated on soilFertilityManager.
- [x] Parcel-union enumeration, global ownership partition, atomic commit (sections 3.4/3.5): `runPass` enumerates every tracked farmland's parcel union at the loaded truth grain on a world-origin-aligned carrier grid (one global key per square shared by touching parcels), partitions ownership globally per generation, and commits each farmland's complete area-weighted summary and immutable ground plan atomically, pinning farmland+unscoped revisions and the polygon-union fingerprint. `requestRecompute` coalesces dirties; `_monotonicDay` reads Time Guard context with a host fallback, never `environment.currentDay`.
- [x] Cadence, reload and teardown (section 3.7): `establishGrowthInputRevisions` idempotently seeds farmland ids acquired after the first generation, `SoilValueMaps:delete()` discards the growth-input coordinates and `ViabilityMask:delete()` unregisters the Time Guard accrual and clears plans/summaries/pending/generation/cursor so every getter goes unavailable, and the public `setEnabled` surface is removed (a private circuit-breaker remains).
- [x] SAMPLE_STEP_M / MAX_SAMPLES RETAINED only because SF-53 (GrowthCredit) and SF-78 (GrowthBlock) still snap header geometry to them; SF-52's own summary no longer uses them, and they leave when those siblings conform.
- [x] Reference bar SF-52 137/0; siblings stay green (SF-53 61/0, SF-78 24/0, viability_mask 70/0, zone_yield 53/0). Only the pre-existing om_213 pair is red. Syntax and lint clean. Branch is a draft PR into development, no merge.
- [~] In-game (owed, release LOCKED): the SF52_RUNTIME_ACCEPTANCE harness cannot run offline. Per-frame cursor/time budget and execution-grain coarsening (brief 3.5) and initial-generation timing (brief 3.7) are runtime tuning deferred to the in-game acceptance measurements; the committed contract is complete, atomic and deterministic regardless of frame spreading.

## 2026-09-09 (Fred): SF-53 One Ground conformance provider built (draft PR into development, release LOCKED)
- [x] Two server-only bank layers in the current SoilValueMaps carrier (section 3.1): `growthCreditDays` (`sfSoilMap_GrowthCreditDays.grle`, packed byte, low seven bits = bank days 0..84, high bit = appliedThisCrop) and `growthCreditFruit` (`sfSoilMap_GrowthCreditFruit.grle`, fruit 1..63). The exact 0..254 linear encode makes unitsPerRaw 1, so the packed value round-trips raw losslessly. The pair is one logical persistence unit: every cell op writes/clears both halves, post-reads both, and clears both on any one-sided or invalid result.
- [x] GrowthCredit rewritten off the SF-52 provider plan (section 3.3/3.4): the retired first-polygon 8 m / 600-point adaptive lattice and ephemeral per-field Lua bank are gone. The daily walk iterates each farmland's complete current SF-52 eligible-region plan at the execution grain, reads the SF-52 point bands fresh, binds fruit identity before the first increment, and a changed crop clears the old pair before the new one earns. Accrual caps at the resolved threshold.
- [x] Evidence-bounded skipped-day award (section 3.4): every crossed day is awarded only when the stored farmland-input revision, unscoped revision, polygon-union fingerprint and settings fingerprint all match today's; any change caps the pass at the one observed excellent day. A restored bank stays PENDING_VALIDATION and never earns a retroactive multi-day award across reload. Time Guard registration succeeds only on a literal true return; absent, incompatible or refusing Time Guard activates the host `currentMonotonicDay` fallback.
- [x] Shipped Option-Scaling contract (section 3.5): the threshold declaration (dial = agronomy, base 2 periods, neutral 2, clamp 1..3) resolves through the vendored `OptionScalingResolver.readProfile`/`resolve`; absent or switched-off profile is neutral, not zero writes. The old `.value(dial)` resolver stub is retired.
- [x] Ordered START/FINISHED brackets with immutable target period (section 3.6): the manager now owns the single family growth dispatch (`registerGrowthFamilyDispatch`, one START + one FINISHED subscription routed to conformed members); GrowthCredit no longer subscribes independently. START opens one ordered bracket per farmland receipt (plan id, content hash, polygon fingerprint, farmland/unscoped revisions, bank generation, ownership hash). FINISHED closes the matched bracket on every path (MISSING / CLOSED_PENDING / CLOSED_DISABLED / CLOSED_LOCKED / CLOSED_STALE / SPEND); only a drained, stable, gate-live bracket with unchanged bank generation may spend.
- [x] Post-state-verified spend (section 3.7): target comes from the bracket's immutable seasonal mapping (or the daily non-seasonal mapping; no data steps by one; never into cut/withered/max). Bucket survivors by (fruitIndex, sourceState, targetState), group 4-connected carrier cells into rings at the plan grain, one filtered executeSet per bucket. After the call every submitted cell is re-read: only a cell the engine reports at exactly the target state under the same fruit clears its bank-day bits and sets appliedThisCrop, retaining fruit identity. Every failed, filtered or unverifiable cell keeps its bank.
- [x] Persistence and teardown (section 3.8/3.9): small metadata (schema, fruit-roster fingerprint, resolution, truth grain, per-farmland geometry fingerprint, last accrued day, settings fingerprint) rides `soilData.growthCredit` in the existing XML and mirrors through `SoilStateLedgerBridge.buildState`; no per-cell list, no second save service. Dense truth is the two GRLE files. Delete unregisters the Time Guard accrual and makes every getter unavailable. `readCreditAt` and `getGrowthSurfaceWitness` return server credit plus a provenance witness (farmland id, polygon fingerprint, point coverage, sibling generation, fruit, credit days, threshold, banked, ready, derived deferredByHold, appliedThisCrop); client, stale, partial or mismatched reads return nil.
- [x] SAMPLE_STEP_M / MAX_SAMPLES no longer consumed by SF-53's own summary or accrual; they stay on ViabilityMask only because SF-78 (GrowthBlock) still snaps to them, and leave when that sibling conforms.
- [x] Reference bar SF-53 139/0 (Groups A-I; Group A re-pointed to the shipped surfaces). Siblings stay green (SF-52 137/0, SF-78 24/0, viability_mask 70/0, zone_yield 53/0). Only the pre-existing om_213 pair is red. Syntax and lint clean.
- [~] In-game (owed, release LOCKED): native fruit-plane filter/ring/multi-write and post-state behavior, physical paired-file interruption and GRLE recovery, dedicated-server START/FINISHED sequence and client engine sync, real bank bytes/save duration/frame cost, and the SF53_RUNTIME_ACCEPTANCE harness cannot run offline.

## 2026-09-10 (Fred): SF-78 One Ground growth hold built (draft PR #931 into development, release LOCKED)

- [x] Full `GrowthBlock.lua` conformance rewrite over the SF-52 plan (SF-78-FIX amendment, APPROVED Bob 2026-09-09). Retires the seven unsafe behaviors: the first-polygon 8m/600-point lattice, the ephemeral per-field Lua capture, the arbitrary catch-up restore cap, the `isLive()` gate-close wedge, the partial message-subscription leak, the no-ring/no-postread write reported as success, and the cached Option-Scaling `.value` socket.
- [x] Paired server-only carrier layers `growthBlockState` (captured state 0..254) + `growthBlockFruit` (fruit 1..63 low six bits, ACTIVE bit 6, HELD bit 7, both invalid) added to `SoilValueMaps.LAYER_DEFS`; one logical persistence unit, no fifth map.
- [x] The manager's single family growth dispatch now routes START/FINISHED to GrowthBlock as well as GrowthCredit; GrowthBlock owns no independent subscription (`register` is a no-op). No Time Guard registration: the engine bracket START -> FINISHED is the clock.
- [x] First START captures blocked pre-state write-once (ACTIVE) across the bracket; later START never recaptures and increments only a matching stable receipt's transition count; a global change (mode/roster/settings/unscoped) marks the whole batch stale.
- [x] Drained FINISHED restores stable receipts through the shared write hand (bucket by fruit/source/target, 4-connected rings at the plan grain, one filtered executeSet per bucket, post-state re-read), flips only verified cells ACTIVE -> HELD and the rest -> MISSED, then clears active authority UNCONDITIONALLY on every drained delivery (cert assertion), DISABLED included.
- [x] Restore target = `max(captured, current - restoreStepsPerTransition * transitionCount)`, never below captured, reject target == current; `restoreStepsPerTransition` resolves through the vendored `OptionScalingResolver` (dial agronomy, base 1, clamp 1..2), neutral 1 when absent.
- [x] Small metadata rides `soilData.growthBlock` XML and mirrors through `SoilStateLedgerBridge`; no per-cell list, dense truth is the two GRLE files. `getGrowthSurfaceWitness` reports PENDING/HELD/MISSED/NOT_HELD for SF-54; `isCapturedAtFirstStart` exposes the SF-53 exclusion.
- [x] Reference bar SF-78 109/0 (Groups A-I; Group A re-pointed to the shipped surfaces). Full suite 3505 passed; siblings green, only the pre-existing om_213 pair red. Syntax and lint clean. SF-78 no longer snaps to ViabilityMask `SAMPLE_STEP_M`/`MAX_SAMPLES`.
- [~] In-game (owed, release LOCKED): native fruit-plane filter/ring/multi-write and post-state behavior, physical paired-file interruption and GRLE recovery, dedicated-server START/FINISHED sequence and client engine sync, real capture bytes/save duration/frame cost, and the SF78_RUNTIME_ACCEPTANCE harness cannot run offline.

## 2026-09-10 (Fred): SF-79 sprayed-area lime and chemical pH built (draft PR #933 into development, release LOCKED)

- [x] Positional pH: the existing `sfSoilMap_PH.grle` layer is the chemical-soil authority and the field number is a report derived from its written pixels over the complete cultivated parcel domain. Native LIME_LEVEL stays a separate local result. `src/PositionalPH.lua` hangs the private writer/report routines on `SoilFertilitySystem`.
- [x] Writer `_applyPHFootprint(fieldId, request)` over DELTA/SET/NORMALIZE x POINT/STRIP/POLYGON/FIELD; PH carrier grain; complete cultivated parcel union (gaps excluded, overlap once); saturation cohorts established BEFORE the interior add (fixes 240+10 -> 255; now 250); returns status/mapRevision/reportDirty/bounds/reason.
- [x] Derived `_phReport`/`_ensurePHReport` (CURRENT/EMPTY/UNAVAILABLE); preservation-first one-time migration seeded from the frozen scalar clamped to carrier bounds; sub-step FIELD remainders keyed by a canonical domain key; metadata through the existing `soilData` XML (`#sf79PHSchema`, field `#sf79PHSeed`, `sf79PHPending(i)`) + StateLedger table.
- [x] Every pH writer routed: application (boom strip + narrow-tool dot), daily/meadow normalization, rain leach, burn, scorch, admin override. pH removed from `VM_NUTRIENT_KEYS` scalar replay and from the `SpatialNutrients` banded second paint; sub-step whole-field deltas bank as domain-scoped remainders instead of being dropped.
- [x] `getFieldInfo` read contract: `pHStatus` / `pHGrainMetres` / `pHRevision` / `pHLastKnown`; pH is numeric only for LOCAL/FIELD_REPORT/APPROXIMATE and nil when stale/unavailable; `needsFertilizationKnown`. ~20 in-repo readers adapted so unknown never becomes 7.0/healthy.
- [x] `updatePHWorkAuto` in `installSprayerStartHook` (before the root-vehicle usage multiplier, applied once, five-second cadence cache): pH-aware whole-rate for lime/liquid-lime/gypsum under AUTO.
- [x] Network: `pHReportValid` (0/1) beside the pH report on `SoilFullSyncEvent` / `SoilFieldBatchSyncEvent` / `SoilFieldUpdateEvent` and in the `SoilNetworkSyncBridge` SCALARS; `SoilValueMapChunkEvent` extended with a FULL/PATCH transport header (mode/revision/baseRevision/transferId/partIndex/partCount/sourceResolution/transportStride) and a multi-part assembler; row-zero PATCH never clears.
- [x] Reference bar SF-79 114/0 (Groups A-J; Group A re-pointed to the shipped helper and kernel). Full suite 3619 passed; only the pre-existing om_213 pair red. Syntax and lint clean.
- [~] In-game (owed, release LOCKED): native `DensityMapModifier.executeGet` sum/count, same-grain union/intersection masks, real event payload framing against the 8 KiB ceiling, save interruption and GRLE recovery, dedicated-server/client sync, and the SF79_RUNTIME_ACCEPTANCE harness cannot run offline.

## 2026-09-10 (Fred): SF-14 One Ground zone yield built (draft PR #932 into development, release LOCKED)

- [x] Full `ZoneYield.lua` conformance rewrite over the SF-52 plan (SF-14-FIX amendment, APPROVED Bob 2026-09-09). Retires the four source defects: first-field/one-fruit farmland identity, the private 8m/600-point capture ruler, the incomplete axis-aligned drag box, and the legacy scalar readiness/freeze that cannot represent several fields and crops on one farmland.
- [x] Capture consumes `getGrowthEligibleRegionPlan(farmlandId)` and enumerates the actual standing fruit per provider-owned region; receipts keyed by `(farmlandId, sourcePolygonFingerprint, fruitTypeIndex)` with PENDING / READY / FROZEN_SPATIAL / FROZEN_FALLBACK; contract fallback map at farmland+fruit scope. No private lattice, no field-polygon recreation, no `zoneYieldCaptureReady` spatial identity.
- [x] The manager's single family growth dispatch now routes START/FINISHED to ZoneYield as well as GrowthCredit/GrowthBlock; ZoneYield owns no independent subscription (`register` no-op, retired `registerGrowthMessage`). Capture jobs advance under a bounded operation budget from the manager update path; a zero budget leaves jobs PENDING.
- [x] Capture job: read N/P/K once, `localRaw` through the same nutrient helper, `captured = clamp(baseline + (localRaw - baseline) * variationScale, 0.70, 1.15)`, write semantic percent to the exact provider footprint and post-read it; one missing input/write/post-read fails the whole farmland job; a recheck of plan content/union/revisions/settings/release state before commit cancels drift and leaves receipts PENDING.
- [x] Descriptor/route admission (CUTTER_STANDARD / CUTTER_FORAGE / CUTTER_REGROWING / SCALAR_ONLY); two-part regrowth thaw (zero old harvestable area AND positive firstRegrowthState); `variationScale` resolves through the vendored `OptionScalingResolver` (dial agronomy, base 1, clamp 0.5..1.5), neutral 1 when absent.
- [x] Harvest keeps the native fruit-filtered parallelogram read and a deterministic rotated drag lattice under a 256-candidate ceiling (one native fruit-area weight query + one yield read + at most one drag read per candidate, aggregated by native fruit area). The four Cutter wrapper surfaces stay; the sowing door clears only matching polygon-fruit receipts.
- [x] Small metadata rides `soilData.zoneYield` XML and mirrors through `SoilStateLedgerBridge`; no per-cell list, dense truth is the `yieldEfficiency` GRLE. `getGrowthSurfaceWitness` reports matching receipt identity/status/path/grain/generation/captured percent for SF-54.
- [x] Reference bar SF-14 155/0 (Groups A-I; Group A re-pointed to the shipped surfaces). Full suite 3607 passed; siblings green, only the pre-existing om_213 pair red. Syntax and lint clean.
- [~] In-game (owed, release LOCKED): native fruit-plane writes and post-read behavior, polygon clipping, physical save interruption and GRLE recovery, dedicated-server delivery and client engine sync, real capture bytes/save duration/frame cost, and the SF14_RUNTIME_ACCEPTANCE harness cannot run offline.

## 2026-10-03 (Fred): each big bag loads its own label (issue #1087, MAINTENANCE 212)

- [x] DAP and Polifoska no longer share one i3d. Polifoska loads its own `objects/bigBag/polifoska/bigBag_polifoska.i3d` (the DAP i3d with only its label and shapes file changed, its shapes a byte copy of DAP's) with its print moved beside it, and DAP wears its own `bigBag_dap_diffuse.png` again. Since 9c50f0b3 (2026-05-21) the shared i3d had put the Polifoska print on the DAP bag.
- [x] AN wears its own print, `bigBag_an_diffuse.dds`; the urea copy it loaded is deleted.
- [x] `tools/test/bigbag-labels-check.mjs` walks modDesc's storeItems and fillTypes' pallets to every big bag's i3d, label and shapes file: every file exists, no two products share a label, DAP, Polifoska and AN wear their own prints, and no print is left unreferenced.
Not in this fix, by Tyson's rulings of 2026-10-03: per-bag shop pictures (every big bag shares one generic picture), the "FERTILAZER" spelling on the labels, and the Polifoska branding (MAINTENANCE 213, parked).

## 2026-10-03 (Fred): SF-73 section 7, the target surface (W1a #1084, W1b #1088 with the door #1086, #1089, #1090; release LOCKED)

- [x] W1a, the rate panel (#1084): under target mode the HUD's AUTO block shows the confirmed result for the machine's footprint: product, crop and field, the soil cell size, N/P/K against the crop window, the limiting nutrient, and planned against applied litres. Each refusal reason has its own words (Iris's copy: "AUTO paused: no growing crop" with the manual hint for that reason only; unknown ground never reads as no crop), priming reads as preparing the footprint, and one notice fires on entering a refusal. It replaces the legacy "Target:" line under target mode.
- [x] W1b, the PDA (#1088, with the hidden soilTargetCard in the shared Esc door, #1086 and its nine sibling door PRs): the TREATMENT card's AUTO target card shows the crop window as a field report and the field's last confirmed AUTO pass for its current crop. While it shows, the legacy target levels read as the manual plan's targets.
- [x] MAINTENANCE 211 (#1089): a refused pass names the field it was refused on, and the crop only when it is one supported crop, so the field is on the result for the PDA and the Tablet.
- [x] The PDA last pause (#1090): the card names a field's last no-crop pause ("Last pause: no growing crop" with a card-sized manual hint) when it is newer than the field's last pass and while the field reports the same crop. Another farm's refusal is never shown as the owner's pause.
- [~] Target mode and these surfaces stay LOCKED behind the sf73_target release gate until their in-game observations (TESTING rows 393, 405, 406 and 407) and Sasha's unlock. FarmTablet's view (W1c) shipped in FarmTablet #209.

## 2026-10-04 (Fred): RSF-F190 own-farm barn-warning privacy (Unified A3, over #1054)

- [x] The dog's barn warning belongs only to the local player's own farm. Detection may still cache every farm it scans, but a barn toast or a getWarnings row reaches this machine only for the actual local player's ordinary current farm; a dedicated server presents nothing, and a spectator or a non-ordinary farm gets nothing.
- [x] Each barn row keeps a private binding to its placeable, re-checked before any toast or getter row: still in the roster, a husbandry, not being deleted, owned by that farm, with a live doghouse. A transferred, deleting or removed barn is not shown between scans, and getWarnings returns fresh copies, never the cache.
- [x] A barn key is marked only after the HUD call returned, kept while any authorized barn uses it, and cleared when the dog is lost, so a regained dog warns again. A missing crop field list no longer skips the barn walk, and a crop walk that fails part-way keeps the previous crop rows and keys.
- [x] The dog owns its PLAYER_FARM_CHANGED subscriber and checks the context every frame before its 60 s cadence, and main.lua releases it at unload. The crop warnings are unchanged for their own owner (CD-15).

## 2026-10-04 (Fred): the shared RF Esc door at the suite's STOCK page set (Wizard, #1094)

- [x] The four shared Esc door files (`xml/gui/RfPdaMenuPage.xml`, `src/ui/RfPdaMenuPage.lua`, `src/ui/RfEscModules.lua`, `xml/gui/rfEscProfiles.xml`) are at the set every door mod carries, byte-same in all ten (Wizard's STOCK page chain build, #1094, merged at aaf0feaf): wider sheet cells, the explanation band at up to four lines, the ids and callbacks StockGuard's STOCK page uses (inert without StockGuard), the hidden ids and profiles of DairyCore's herd-advisory panel, ProStaff in the closed-module list, and Soil Fertilizer's AUTO target card kept.
- The door's in-game check is TESTING row 419. Docs by Fred's catch-up, on Tyson's word of 2026-10-04.

## 2026-10-05 (Fred): the Esc side panel's info box clear of the selected tab (Wizard, #1097)

- [x] The shared Esc door file `xml/gui/RfPdaMenuPage.xml`, byte-same in all ten door mods (Wizard, #1097, merged at ab5bf628): the side info boxes (`rfSideInfoShell`, `wcSideInfoShell`, `mdSideInfoShell`, `csSideInfoShell`) take an explicit position and size, 16 px further right and 16 px narrower (384 to 368 px), so the dark box starts clear of the selected tab's lime edge and its right edge stays where it was. The side text bodies narrow by the same 16 px, to 352 px (the main side text, from 368) and 348 px (the Worker Costs and Market Dynamics side help, from 364), so the text starts 16 px further right and each line ends where it did.
- The change's in-game check is TESTING row 447. Docs by Fred's catch-up, on Tyson's word of 2026-10-05.

## 2026-10-05 (Fred): a partial round bale keeps StockGuard's chamber account (SG2-5e-soil, SG-2 :475, Soil's half)

- [x] With StockGuard framing a round baler (StockGuard 5e-b, next), a partial round bale is born with the account StockGuard's chamber record holds, read BEFORE the engine pads the chamber to capacity: `BalerCollection.aroundUnloading` takes `BC.prePadAccount` (the record's account reconciled to the chamber's native level, as the full finish does) into the pad scope, and the pad branch of `aroundFinish` starts from it, else from Soil's own chamber account as before, then adds the buffer's share as before. The pad is not material and is never reconciled to. Without it, every partial round bale from a framed baler would be born unknown, because Soil's own chamber account knows nothing of a leased pickup.
- [x] Inert until StockGuard 5e-b frames a round chamber: with StockGuard absent, an unframed chamber or a read that fails, the bale is born from Soil's own account exactly as before. Server only, no event.
- Not here: StockGuard's half of :475 (the forming stock kept pending until dropBale's final quantity, 5e-d). Bob's intake `BOB-INTAKE-SG2-5E-ROUND-CORE-2026-10-05.md`, Part 0.

## 2026-10-05 (Fred): CD-15 step 1b, the local disease save participant (CD-15 v1.14 :85-101, :218)

- [x] The local disease model now survives a save and reload as one attempt. A second participant on Soil's own native save boundary (which joins StockGuard's when StockGuard owns the save) writes one `extensions.cd15Disease` header in the selected backend (soilData.xml, and StateLedger's block when the ledger is the load source) and the whole cell tree, day work and occurrence sequence once, in `soilDisease.xml` frozen at the end of the career chain, with every distinct actual fruit and haulm image named for the same-call prepare. The completion is written into the FINAL directory only on the controller's ERROR_OK. Server only; no event, string or setting.
- [x] The restore waits for the native barrier and the backend's header and reads header, payload and completion as one attempt: RESTORED (nothing minted), the clean first activation when there is no earlier evidence, or QUARANTINED (an invalid header, an orphan payload, a missing completion, a header mismatch, conflicting geometry, a duplicate row, a bad count or a non-finite value), never a nicer clean grid. Until it decides the model does no day work. A quarantined session saves a QUARANTINED header and no payload, so the next load stays quarantined (Bob's reading, on Desk's ruling of 2026-10-05; Design is asked before step 2 whether a quarantine needs an earlier exit).
- [x] #1062's MINOR 1: the two live seams (`cd15:onDayChanged`, `cd15:update`) run under pcall; a raise marks the model UNAVAILABLE with its reason, logged once, and the field pass runs on.
- Nothing changes for a player yet: no cell is allocated in production until step 2. Bob's intake `BOB-INTAKE-CD15-1B-1C-2026-10-05.md`, Part 1. Next: step 1c (discovery and admission), after this merges.

## 2026-10-06 (Fred): the mod's title and description readable again in every language (MAINTENANCE row 221)

- [x] `modDesc.xml`: 43 title and description lines (every language with a character outside plain ASCII, the Chinese, Japanese and Korean lines included) had been saved through the Windows cp1252 code page twice, so the mod manager showed garbled text such as "BÃƒÂ¶den". Each is decoded back to the exact text the file held before the damage (it matches the file at the parent of 319152ba, 2026-08-10, line for line, all 43 of them). No other line changes; the old translation block inside the XML comment further down keeps its bytes, since no player sees it. No translation tool was run.

## 2026-10-06 (Fred): CD-15 step 1c, discovery and admission (CD-15 v1.14 :99-103, :220-222, :239-243)

- [x] The local disease model now looks for standing crops itself. Each server update spends what the day's work leaves of its 256-cell bound walking the actual cultivated field polygons (and the cells it already keeps) from a saved cursor, and classifies each cell by every native pixel on every fruit and haulm plane that overlaps it, read with the crop's own state vocabulary: growing, harvest-ready or harvestable, and preparable or prepared crops are living; cut, withered and destroyed are not; anything it cannot account for is unknown, never empty.
- [x] A cell holding one completely classified living crop is admitted at today: a new occurrence token from the saved sequence, the crop's name and an observed-current-crop witness, with no sowing reset and no invented history. A cell already kept for its history keeps its resistance and protection.
- [x] The game has no recorded native read profile yet (the probe sessions in TESTING rows 32 and 33), so in play every cell answers UNKNOWN_OCCURRENCE before any pixel is read and nothing is admitted; the console status says why.
- [x] #1062's MINOR 2 (onset reads the cell's own wetness) and MINOR 3 (spread reaches a discovered crop cell that has no row yet, through discovery).
- Nothing changes for a player yet. Bob's intakes `BOB-INTAKE-CD15-1B-1C-2026-10-05.md` Part 2 and `BOB-INTAKE-CD15-1C-2026-10-06.md`. Next: step 2 (the native writers), which also gates on Design's quarantine answer.

## 2026-10-06 (Fred): a switched-off boom section no longer stamps the green square (MAINTENANCE row 229)

- [x] Soil's coverage stamp (the green spray square, pass % and the overlap stamp, one record) no longer covers ground that only switched-off sections would have sprayed. The stamp walks the same axis-aligned 10 m sweep as before and leaves out a cell only when the sweep's whole stretch through it lies on ground only switched-off sections cover; a cell any sprayed ground reaches is still stamped. Each section's ground is read in the sprayer's own frame: from a work area tied to the section (#sectionIndex, which the engine idles while the section is off), else from its tip to the next tip inward; the outermost section on each side owns what lies beyond, which is where a boom-wide work area's corners sit.
- [x] "Off" is Tyson's Option B: the state before Soil's own per-tick section logic ran, as the section state preserver saves it (the player's width, the engine, or another mod). Soil's own See & Spray, Smart Sensor, overlap and boundary suppressions stamp as before; whether a scanned-but-skipped cell counts as covered stays open.
- [x] A full-width pass stamps exactly what it did (the stamp gets the sweep array itself). The dose line and its points (paintBoomStrip) and the burn metering are untouched; the dose line's own span holes are MAINTENANCE row 230. Design origin RSF-836 (DESIGN-CHECK row 158), whose invariant 1 is #475/#476's inactive-section skip.

## 2026-10-06 (Fred): the sprayer's Smart Sensor, See & Spray and Variable Rate read the ground under each section (MAINTENANCE row 232)

- [x] The three section hooks used to decide each boom section from one point halfway between the vehicle and the section's tip, so an outer section read the ground inside an inner section's strip and the outer half of the boom was never read. One shared sampler now gives each section points evenly across its own width on its boom line, from the same section geometry as the coverage stamp (MAINTENANCE row 229).
- [x] See & Spray reads every point: a section stops only when every point that can be read says its product is not needed, so a weed or a pressure anywhere under it keeps it spraying, and its graduated rate takes the highest share any point needs. Smart Sensor ("that section's world position") and Variable Rate ("the cell directly under each boom section") read the section's own centre.
- [x] Field-boundary control and overlap prevention still check each section's tip; the overlap check's finer record is the next PR. Design origin none (the smart sprayer systems predate the pipeline).

## 2026-10-06 (Fred): overlap prevention no longer switches a section off over ground the last row only grazed (MAINTENANCE row 234)

- [x] Both overlap checks (overlap prevention and field-boundary control's copy) switched a whole section off when the 10 m cell under its tip had been stamped by an earlier pass. A 10 m cell is stamped whole when any part of a boom touches it, so with rows overlapping by a couple of metres the next row's sections switched off over ground nobody sprayed: three sections of a 24 m boom where one should.
- [x] The checks now read their own finer record, a 2 m grid stamped beside the 10 m cells from the same boom nodes. The record is laid along the boom in the sprayer's own frame, so it is right at any heading, and only cells whose centre lies across the boom and within half a cell of its line are stamped. It is session only and server only, never saved, and cleared wherever the session cells are.
- [x] The 10 m cells and everything read from them (the green square, pass %, the protection grants, the panel's colours) are unchanged; the bar pins the 10 m record to development's own output. The overlap grace distance (15 m plus the boom's half-width and offset) is unchanged. Design origin none; RSF-F226's 99% block in the same hook is untouched.

## 2026-10-07 (Fred): Soil's constants published on the manager, so FarmTablet's Soil app reads Soil's scale (MAINTENANCE row 244)

- [x] `SoilConstants` is a global of Soil's own mod environment, and Soil published it on none of the manager fields FarmTablet's Soil app probes, so the Tablet painted N, P and K at factor 1 (Soil's internal units labelled "ppm": N a third of the real value, P 1.7 times it, K a quarter) and its treatment rows showed only the static product line. main.lua's load now sets `sfm.SoilConstants = SoilConstants` beside the mission handle, the first field the Tablet probes.
- [x] Newly live in FarmTablet with no FarmTablet change: the Soil app's N, P and K read at Soil's own ppm scale (the same numbers Soil's own displays show), and its treatment rows name product rates (for example UREA in kg/ha). Design origin none.
- The in-game check is TESTING row 506. FarmTablet's own cleanup is MAINTENANCE row 245.

## 2026-10-08 (Fred): SF-55's moisture blend uses Seasonal Crop Stress in a game (MAINTENANCE row 248)

- [x] `_blendedWetness01` read SCS through the bare global `g_cropStressManager`, which SCS sets only in its own mod environment, so every compaction and traffic-drag pass took the rain scalar. It now reads `g_currentMission.cropStressManager` first, as CD15Model already does. Wet ground now follows Crop Stress's moisture, not only rain: a field SCS holds wet (an irrigated one most of all) compacts and drags a standing crop as on a rainy day. Design origin SF-55 build brief v1.0 :53, :56, :94-97, CARRIES (Bob's R-15).
- The in-game check is TESTING row 509.

## 2026-10-08 (Fred): the Time Guard version-skew guard fires (MAINTENANCE row 251)

- [x] The guard that keeps a soil process off a Time Guard without the simulation flow class could never fire: establishment read Time Guard's `TimeGuardScheduler` global, which lives in Time Guard's own mod environment, and growth credit and the viability mask read `tg.flowClasses`, which Time Guard never publishes. On Time Guard v1.0.0.0 (no simulation class; it first shipped in v1.0.1.0) all three registered and Time Guard filed them under calendar. Each now reads the class list through the instance, `tg.scheduler.FLOW_CLASSES`, nil-safe, so on v1.0.0.0 all three stay on Soil's own day tracking. SF-53's test fixture no longer invents `tg.flowClasses`. Design origin: CARRIES the establishment brief's coerce guard and SF-53's :39 (DESIGN-CHECK row 249); the brief's post-register assert was never built and is MAINTENANCE row 274.
- The in-game check is TESTING row 516.

## 2026-10-08 (Fred): the Tablet shows Soil's own settings changes (MAINTENANCE row 258)

- [x] Soil registers with SettingsHub as selfPersisted, so the hub showed the values Soil registered with, and a change made in Soil's own settings (the settings page, the console commands, the settings network request) never reached the Tablet. The registration now passes SettingsHub a reader that answers Soil's live settings, so such a change shows in the Tablet at once on the host (and on every client within a second, for admin settings). Needs SettingsHub's row 258 reader support (SettingsHub #26); with an older SettingsHub the reader is ignored. Design origin none.
- The in-game check is TESTING row 521.

## 2026-10-08 (Fred): a square bale's condition reaches StockGuard's quality record (SG-3 Part 3, RSF-F215 v1.1)

- [x] The yard ladder now tells its condition listeners which StockGuard operation was open when a bale was born, moved in or out of storage, or retired. StockGuard opens one around a square baler's finish, so the BIRTH of the bale that finish makes carries it, and StockGuard applies the bale's birth condition to its hidden quality record once (StockGuard's SG-3 Part 3). A daily step never carries one; StockGuard reads those on their own. Where no StockGuard operation is open, or StockGuard is not installed, nothing changes. This discharges the operation echo DESIGN-CHECK row 126 withheld; its RESET and multi-portion parts stay withheld.
- The in-game check is TESTING row 527.

## 2026-10-12 (Fred (via Desk)): a partial bale from a non-stop baler keeps StockGuard's buffer account (SG-2 non-stop framing, PR 1, Soil's half)

- [x] A non-stop round baler's partial bale takes part of its buffer when it is ejected (the engine moves what the bale has room for out of the buffer, then pads the chamber). With StockGuard framing that buffer (PR 2 of the same intake, next), the buffer's material is the account StockGuard's record holds, so the share the bale takes now comes from that account, read in `BalerCollection.aroundUnloading` before the engine debits the buffer and reconciled to the buffer's level, as #1100 does for the chamber. Without it, every partial bale from a framed non-stop baler would take an unknown share, because Soil's own buffer account knows nothing of a leased pickup.
- [x] Inert until StockGuard frames a non-stop buffer: with StockGuard absent, an unframed buffer or a read that fails, the share comes from Soil's own buffer account exactly as before. Server only, no event.
- [x] MAINTENANCE row 219: a raise in the pre-pad chamber read, and now in the buffer read, logs one warning naming the error instead of falling back silently.
- The in-game check is TESTING row 551. Design origin RSF-F211 :112 with :153, and SG-2 v2.3 :475's Soil half for the buffer, CARRIES (DESIGN-CHECK row 261, extending row 227). Bob's intake `BOB-INTAKE-SG2-NONSTOP-BALER-FRAMING-2026-10-09.md`, PR 1.

## 2026-10-13 (Fred (via Desk)): sleeping no longer raises a field error from Soil's field-list hook (MAINTENANCE row 302)

- [x] At the end of a sleep the game moves the fields nobody owns forward. For an empty NPC field it sometimes cultivates and then marks that pass as lime or manure, using the task `FieldManager.cultivateField` returns. Soil's hook on `cultivateField` and `plowField` (the field outlines behind the Soil list's merged rows, `RfPdaSoilMerge`) returned nothing, so the game logged "attempt to index nil with 'setSprayType'" and the NPC field lost that mark. The hook now returns the engine's own result unchanged and still marks the worked field's outline for a fresh walk.
- The in-game check is TESTING row 555. Design origin none. Found in Tyson's game log of 2026-10-13.

## 2026-10-14 (Fred (via Desk)): keyboard defaults (Wizard, #1108)

- [x] Toggle Soil HUD moves from Right Shift + O to Right Ctrl + Z; Variable Rate stays on Right Shift + V. SoilLiveHint.swapChord replaces a two-word key label ('Right Shift+M') whole, where it used to leave 'Right' stranded on screen. The Esc settings header stops printing 'SHIFT+O' and reads the live Open Soil Settings key, refreshed on a binding change; the settings panel's close hint shows the live key and is not drawn when none is bound; the unused 'Shift+O' welcome text is retired. (Wizard's #1108, merged at dd314e0b on 2026-10-11, one PR of his keyboard-defaults wave.)
- The in-game check is TESTING row 540. Docs by Fred's catch-up (R-51), on Tyson's word of 2026-10-14.

## 2026-10-14 (Fred (via Desk)): the build script packs only the mod (MAINTENANCE row 308)

- [x] `build.py` keeps the `.git` file out of the zip. In a git worktree `.git` is a file, not a directory, so EXCLUDE_DIRS alone let it into the zip (the 2.6.0.1 release zip had it stripped by hand).
- Build tooling only, no in-game check (TESTING row 570). Found by a fleet sweep that built every mod once from development in a throwaway worktree, on Tyson's word of 2026-10-14.

## 2026-10-14 (Fred (via Desk)): one lime pass gives each pixel one pass of pH (#1098)

- [x] One lime pass took covered ground to pH 7.5 at any rate, AUTO on or off, solid or liquid (#1098, #911). A sprayer tick moves the boom a few centimetres and a pH pixel is about 2 m, and every tick wrote the pass's full per-hectare pH onto every pixel its thin strip touched, so each pixel took dozens of doses and saturated. pH now keeps its own pass anchor: a tick with too little travel carries its dose, and a tick that closes a strip writes the carried dose once, to each pixel whose centre lies inside it, through a small square inside that pixel. A pass now gives each pixel one pass of pH (about +0.4 to +0.5 at 1.0x), whichever way the engine fills a polygon. Nitrogen, phosphorus, potassium and organic matter keep their path.
- The in-game check is TESTING row 580. Design origin SF-79 (DESIGN-CHECK row 262, CARRIES). Not traced yet: the other two points of #1098 (products not used up; the pass counter not resetting from digestate to lime).

## 2026-10-15 (Fred (via Desk)): Pass % counts the ground really sprayed (#1098 items 2 and 3)

- [x] Pass % counted a whole 10 m cell for every 10 m cell a boom touched, so a 12 m boom was counted 20 to 30 m wide and Pass % read 99% at about 40-60% real coverage. At 99% Overlap Prevention switched every section off, so products stopped being used and lime stopped (#1098). Pass % and daily coverage now count the 2 m cells of the overlap record (MAINTENANCE row 234) the boom really covered; the 99% block, the 80% protection grants and the panel read the same fraction. Broadcast spreaders keep their litre count. A sprayer with fewer than two boom nodes spans its implement width, as the 10 m sweep did. Step 1 of moving Soil onto one 2 m grid.
- The in-game check is TESTING row 582. Design origin none.

## 2026-10-15 (Fred (via Desk)): the deferred-init log lines print once (#1098)

- [x] While a save loads, Soil retries its fill-type setup every tick until it completes, and eight log lines on that path printed on every retry: a player's log held "Retroactively injected SF fill types into 5 existing silo(s)" 7,000 times. The silo line now prints when its count changes, and the three early-skip warnings, the per-product density refusal, the LIQUIDLIME override warning and the two retry warnings print once. Nothing else changes.
- The check is TESTING row 583 (log only). Design origin none.

## 2026-10-15 (Fred (via Desk)): compaction on the 2 m map (step 2 of one 2 m grid)

- [x] Compaction lived in 10 m cells and was painted onto the map as 10 m squares. On Tyson's rulings of 2026-10-14 and 2026-10-15 it now lives on the 2 m map. Traffic compacts a strip as wide as the vehicle along its path, each 2 m pixel once a game day, with the per-pass points scaled to the strip so one pass moves the field average as a 10 m cell row did; every track counts. Slow vehicles, combines at work included, now lay their strip once they have moved 2 m; before, anything under 7.2 km/h laid nothing through the traffic check and combines relied on a separate harvest call, which is gone. One pass of a subsoiler, plow-action tool or grassland weeder clears every pixel under its active work areas, as a pass already cleared its 10 m cells. Decay fades each pixel by the field's ratio. The saved field average is now read back on load. Disease origin weighting and the seedbed waterlogging threshold read the 2 m cells under each 10 m cell.
- The in-game check is TESTING row 584. Design origin SF-55, SF-19, SF-57 (DESIGN-CHECK rows 263 to 265).

## 2026-10-15 (Fred (via Desk)): CD-15 walks its store instead of copying it (#1128)

- [x] A player's game stalled at the second midnight on a new save (#1128: emergency garbage collection, Lua memory 443 MB to 1855 MB in one frame). CD-15 discovery admits a row for every 2 m cell of living crop, and three paths copied the whole store into a new table per cell: discovery on every update, the daily settlement and the daily spread snapshot. They now walk the store in the same order without copying it, which restores CD-15's own bound of 256 cells a call. Discovery also skips cells it admitted earlier in the same call, as the old once-a-call row list did. Nothing a player sees changes except the stall.
- The in-game check is TESTING row 585. Design origin CD-15 v1.14 (certificate 08-CD15), step 1c (DESIGN-CHECK row 266).

## 2026-10-16 (Fred (via Desk)): N, P, K and organic matter one dose per pixel (step 2b of one 2 m grid)

- [x] The sprayer painted each tick's N, P, K and organic matter over that tick's thin strip, so a 2 m pixel took a varying number of tick doses: stripes along the driving direction on the Soil Layers map. Under about 5 cm of travel a tick (roughly 10 km/h at 60 fps) each write rounded down to nothing, so a slow pass put nothing on the map; faster passes put 6 to 8 times the dose on some pixels. These four nutrients now get the pass write pH has had since #1125: one pass adds its dose once to every pixel whose centre the boom crossed, rounded to the nearest map step (Tyson's ruling of 2026-10-16). The first tick of a pass and a jump drop their dose, as pH does (ruled 2026-10-16).
- The in-game check is TESTING row 589. Design origin RSF-762 (DEVIATES on the seed strip, ruled) and RSF-836 (DESIGN-CHECK rows 267 and 268).

## 2026-10-16 (Fred (via Desk)): ViabilityMask's daily pass in slices (#1128, the midnight freeze on large maps)

- [x] At midnight Time Guard settles Soil's daily jobs inside the engine's day change, and ViabilityMask's pass (SF-52) walked every 2 m square of every farmland in that one frame: it rebuilt a field polygon's vertex text for every square, rebuilt the map-wide carrier ownership digest for every farmland, and built a plan hash that repeated the vertex text for every square. On a 4x map (Midwest Moraines: 202 field polygons, 2.6 million squares) that never returned, memory climbing past 15 GB. The settle now only starts the pass; each update walks 1,024 squares, then the ownership digest and the commits follow in slices (brief 3.5's budgeted cursor). Fingerprints are built once per polygon, the ownership digest once per pass, and both hashes are fixed-size digests. A write or a geometry change between a farmland's walk and its commit cancels that commit and leaves the farmland pending for the next pass.
- The in-game check is TESTING row 590. Design origin SF-52 (DESIGN-CHECK row 269).

## 2026-11-11 (Fred (via Desk)): the organic origin reads the field where the crop was cut (MD-16 chain, with StockGuard #75)

- [x] Soil's harvestOrganicOriginV1 decides whether newly harvested material is organic from the field it came from. It looked for that field under the vehicle a player was sitting in, through a mission field FS25 never fills in, so the property read unknown almost everywhere and could never work on a dedicated server or for a hired worker. With StockGuard #75 the cut itself names where it happened (the header's position, or the mower's), and Soil reads the field under that place, whoever is driving. When StockGuard names no place (an older StockGuard), the harvest stays honestly unknown, never a guess.
- The in-game check is the TESTING row for this PR. Design origin MD-16 chain (organic-origin-property-BUILD-BRIEF.md), FAST TRACK dedi-server coverage correction, Tyson's word via Desk 2026-11-07.

## 2026-11-16 (Fred (via Desk)): the player's vehicle is read from the player, not from a mission field the engine never sets (MAINTENANCE row 326)

- [x] `g_currentMission.controlledVehicle` is never assigned in FS25 (nothing in the 1.24 scripts writes it), so four Soil reads always saw no vehicle. They now ask `SoilUtils.getLocalPlayerVehicle()`, the local player's `getCurrentVehicle()`. Live again: the HUD edit mode's vehicle camera freeze (a player in a tractor who drags the HUD no longer orbits the camera; the camera is now the vehicle's own `getActiveCamera()`, because the old code also read a camera spec, `spec_cameraSystem`, that FS25 does not have), the `SoilSprayerDebug` console command (it finds the vehicle), and the native FIELD INFO box's position while driving (it asks about where the vehicle is, not the stale player node; the box still falls back to the field it is showing).
- [x] Five other reads of the old field remain and are left alone: four dead fallbacks behind other sources, and `SoilSettingsGUI.lua:313`, which already falls through to the player's position.
- The in-game check is the TESTING row for this PR. Design origin none.

## 2026-11-17 (Fred (via Desk)): a sprayer's tank gives up what the soil is credited with (#1154)

- [x] The game drains the spray vehicle only when the sprayer's `workAreaParameters.isActive` is true, and Soil's area hook credits the soil on every tick it sees product used, active or not (it must not gate on `isActive`, #764). On a tick the game counted as not active the soil was credited for product that never left the tank; the reporter on game 1.25.1.0 counted about 31 L credited against about 1 L drained over one pass. `applySingle` now counts the litres it actually applied, and `HookManager.drainCreditedLitres`, called from the outermost append of `Sprayer.onEndWorkAreaProcessing`, takes exactly those litres out of the spray vehicle through the call native makes when the game did not. Nothing is drained on a tick the game drained, in buy mode, off a field, or for an SF-73 target dose.
- [ ] The engine-side cause on the reporter's sprayer is not confirmed. The only change to the drain path between 1.24.0.0 and 1.25.1.0 is that `Sprayer:getIsWorkAreaActive` now asks each work area's own spray-type slot, so a work area bound to a slot that does not name the product stays inactive. That also leaves its spray map unpainted and its spray effect off, which this change does not touch. Needs the reporter's sprayer layout; tracked on the issue.
- The in-game check is the TESTING row for this PR. Design origin none.

## 2026-11-17 (Fred (via Desk)): one log line names the spray-type slots of a sprayer whose pass the game counted inactive (#1154 follow-up)

- [x] After #1155 keeps the tank honest, the engine-side cause on the reporter's sprayer is still unconfirmed. `HookManager.logInactiveWorkAreasOnce`, called from `drainCreditedLitres` just before the drain, writes one `[#1154 diag]` line the first time a sprayer model reaches that drain (the game counted its pass inactive while Soil credited product): the sprayer's own name, the product in the tank, the litres credited, how many spray-type slots the sprayer has, and for each spray work area the slot it is bound to, the fill types that slot lists, and whether the slot and the work area count as active. At most three lines a session, each sprayer model once, named by the last two parts of its config path (no player folder). It reads only and is contained, so it cannot block the drain.
- [ ] The root fix (names on every slot a work area is bound to) stays unbuilt until a log line or the reporter's sprayer confirms the cause.
- The in-game check is the TESTING row for this PR. Design origin none.

## 2026-11-17 (Fred (via Desk)): the AI fruit requirement guard stops reprobing a density map the engine already rejected (#1141, MAINTENANCE row 323)

- [x] Courseplay driving a seeding route back over already-seeded ground flooded log.txt with the engine's own "invalid type in method getDensityMapSize" error (519 lines in under a minute and 26,988 in all, in the report). `installAIFruitRequirementGuard`'s `measure()` only cached a successful `getDensityMapSize` read, so a map the engine rejects was probed again, and logged by the engine whether pcall'd or not, on every AI tick. A rejection is now cached as `false` (distinct from "never probed"), so a map is probed at most once per guard. The unmeasurable entry stays in the AI query exactly as before and its one "could not measure" warning is kept. The engine side was re-read in the 1.25.1.0 scripts: `AIVehicleUtil.getAIAreaOfVehicle`, `requiredFruitTypes` and the `customMapId` that reaches `addRequiredDensityMapValue` are unchanged in the way the guard uses them.
- [ ] Known limit: a rejection is kept for the life of the guard (a mission load builds a new one). A handle the engine rejects as the wrong type does not become a density map later, so this is not expected to matter; a map rejected only transiently that later became valid at another size would not be stripped.
- The in-game check is the TESTING row for this PR. Design origin none (MAINTENANCE row 323, a direct source-verified fix).

## 2026-11-18 (Fred (via Desk)): "Field fully treated" becomes a truthful pass-coverage notice (#1063 part 3, W3)

- [x] The notice compared the product's litres with a 1.0x `BASE_RATES` dose (90% of the field area times the reference rate) plus 70% daily coverage, so a field fully worked at 0.5x or at one of AUTO's lower steps was never "fully treated", and at 1.0x the notice still said nothing true about the ground. Design's answer of 2026-10-02 (section 2) made pass coverage mean ground that took the current product at the rate the player selected. `SoilFertilitySystem:checkPassCoverageNotice` now fires once per field, product and in-game day when the current product's pass coverage reaches 90%, names the coverage and the selected rate (x0.50 and so on), and says "estimated" when the coverage was worked out from litres on a rig without sections. The sprayer hook hands the selected rate over for the tick (`_passRateMult`, cleared after its pcall). RSF-F196 U3 site 2 is retired for this notice only; it never claims a full dose went down or that N/P/K needs were met.
- [ ] AUTO target passes (SF-73) still skip the notice, as before: their coverage counts dose until W2 (target passes count ground), which then turns the notice on for them (Tyson, 2026-11-18: W3 first for manual passes, then W2).
- [ ] Follow-ups on Tyson's word (2026-11-18): the HUD's Pass % line says "estimated" too on rigs without sections, as its own small PR; W4 (1.0x shown as the map's own base rate, the ghost bar's rate figure included) after W2.
- The in-game check is the TESTING row for this PR. Design origin: Design's answer of 2026-10-02, section 2 (`_archive/Office Arisanni/DESIGN-ANSWERS-2026-10-02.md`), with RSF-F196 v0.9 U3 site 2; Bob's intake `Drafts/BOB-INTAKE-IRIS-ANSWERS-2026-10-02.md` (W3).

## 2026-11-18 (Fred (via Desk)): See & Spray's fertilizer check reads the ground ahead of the boom (#1154 root cause)

- [x] With See & Spray bought, pass 3 of `SFNozzleEffects:sfUpdateNozzleEffectState` (nutrient adequacy, fertilizers only) read N/P/K exactly on the boom line, where the pass had just been credited: each tick's dose goes into every value-map pixel whose centre the boom has passed. Within a second every probe read the 100 cap, every nozzle closed, and on a sprayer whose one undivided work area follows the centre nozzle (the reporter's Kverneland iXter B18) `getIsWorkAreaActive` returned false for the whole boom, so nothing was painted or drained while the credit kept the strip full. The reporter diagnosed it on #1154; it reads the same in the source. Pass 3 now reads `SFNozzleEffects.pass3ReadPoint`: the first value-map pixel whose centre lies ahead of the nozzle along the vehicle's heading (the engine's forward) by at least a quarter pixel, a pixel the pass cannot have credited yet. It makes no decision, and the nozzle sprays, when that pixel is off the nozzle's farmland or there is no heading. Passes 1 and 2 and the chemical check are unchanged.
- [ ] Follow-ups decided by Tyson (2026-11-18, MAINTENANCE rows): with a fertilizer, a closed centre nozzle no longer shuts a whole single-work-area boom; and a message when See & Spray has closed the whole boom.
- [ ] Known limits: decisions lead the boom by up to about one value-map pixel (2 m on most maps), the grain the maps can tell apart; on a pixel never written pass 3 still reads the field average, which the pass's credit also raises.
- The in-game check is the TESTING row for this PR. Design origin none (a source-verified fix of See & Spray's stated intent).

## 2026-11-19 (Fred (via Desk)): with a fertilizer, a one-piece See & Spray boom follows its nozzles, not the centre alone (#1154 follow-up a)

- [x] Tyson's decision of 2026-11-18, from the #1154 reporter's suggestion. `SFNozzleEffects:getIsWorkAreaActive` closed a work area with no `sectionIndex` whenever the centre nozzle was closed, and such a work area is the whole boom, so on a one-piece boom the centre nozzle alone shut the sprayer. For a fertilizer (a product with a fertilizer profile that is not one of See & Spray's chemicals) the boom now stays open while any nozzle is open and closes only when every nozzle reads the ground as full. Chemicals, and a real centre section on a sectioned boom, keep the centre's decision.
- [ ] Known limit: a one-piece boom cannot spray part of its width. With some nozzles open the whole work area is active and the usage scales to the open share of nozzles (`getSprayerUsage`), so the product is spread across the boom at that share rather than placed under the open nozzles.
- [ ] Follow-up (b), decided the same day: a message when See & Spray has closed the whole boom.
- The in-game check is the TESTING row for this PR. Design origin none (Tyson's decision).

## 2026-11-19: a message when See & Spray has closed the whole boom (#1154 follow-up b)

- [x] From the #1154 reporter's suggestion: a See & Spray boom that closed itself used to do so silently, so a player saw nothing go down and no reason. A nozzle See & Spray closes by its own judgement now records why ("full" from the fertilizer check, "notarget" from the chemical check); when every nozzle is closed that way, the player in the vehicle gets one message, "See & Spray closed every nozzle: the ground ahead already has enough of this product" or "... no target found on the ground ahead". Once per closing, at most every 30 s, only on the machine whose player is in the vehicle (the engine's `getIsActiveForInput(true, true)`; in 1.25.1 `onUpdate`'s arguments are not input flags), and through the notification setting. A boom closed at a field boundary, or switched off, says nothing.
- [ ] Known limit: an AI-driven sprayer with no player in its cab shows no message (no one is there to read it).
- The in-game check is the TESTING row for this PR. Design origin none.

## 2026-11-19: the release gate is removed; every system it held back runs for every player

- [x] The Experimental Systems setting held back eight systems: disease resistance, hybrid strains, tank mixes, ground material, spatial soil, Read the Dirt, growth modulation and target N/P/K. They now run for every player, always on. `ReleaseGate.lua`, the release dialog, the `SoilRelease` console command, the setting with its panel section, its confirmation and its 12 translation keys are gone. A save that stored the toggle loads as before: the stored value is no longer read and drops out at the next save. The version dialog loses its release-status panel and Explore fills the right column.
- [ ] Known limit: the version dialog's changelog bullets from earlier releases still mention Settings > Experimental until the next release rewrites them.
- The in-game check is the TESTING row for this PR. Design origin none.

## 2026-11-20: AUTO target passes count the ground they dose, and take the pass-coverage notice (#1063 W2)

- [x] A target pass without sections used to count its litres against the product's 1x native rate, so it counted its dose, not its ground: a strip dosed at about half the 1x rate showed about half covered. A target cycle's litres per hectare are now its litres over the plan's accepted footprint (the closed pixels it doses), so each credited cycle adds exactly the ground it dosed, at any rate. A refused, priming, held or zero cycle still adds nothing. A sectioned rig already counted ground through the 2 m overlap record and is unchanged.
- [x] Target passes now take the "Pass coverage target reached" notice. Their sentence names the AUTO target rate instead of a selected rate (two new strings, translated by hand in all 27 language files).
- The in-game check is the TESTING row for this PR. Design origin: SF-73 v1.1 with RSF-F196 v0.9, Design's answer of 2026-10-02 section 2 (W2).

## 2026-11-20: the HUD shows the map's own 1.0x rate (#1063 W4)

- [x] The rate readout and the ghost bar showed `BASE_RATES` for the product: 225 kg/ha for the base game's FERTILIZER, 93.5 L/ha for LIQUIDFERTILIZER and for any fill type the table does not name, while the map's own spray types drain 216 L/ha (180 on Homeland), 291.6 L/ha and whatever a map carries. 1.0x now means the map's own base rate for the product: the native rate the usage formula applies (usage scale x litres per second x 36000), in the product's public unit (kg/ha for the twelve dry products, litres per hectare otherwise). Soil's own products read as before, because their spray types are registered from `BASE_RATES`.
- [x] A product with no spray type has no rate. The readout then shows the multiplier alone (no new strings) and the ghost bar draws no projection.
- [x] Not changed: consumption, the nutrient credit, the unit-class lookups in the treatment plan (they read only dry or liquid) and the console diagnostics that compare `BASE_RATES` with Soil's own registered spray types.
- The in-game check is the TESTING row for this PR. Design origin: RSF-F196 v0.9 rate contract (Implementation :135-149), Design's answer of 2026-10-02 section 2 (W4).

## 2026-11-20: the HUD Pass line says estimated when its coverage comes from litres (#1063)

- [x] The per-pass Pass line gave a coverage worked out from litres, on a rig without sections, the same look as one counted from boom cells; the pass-coverage notice has said "(estimated)" for it since W3. `getFieldInfo` now carries `sessionCoverageEstimated` (the notice's own test: no geometric coverage owner) and the HUD appends `sf_hud_pass_estimated` to the Pass line when it is set. The daily coverage line is unchanged. The string is in all 27 language files, each with the word its own notice uses.
- [x] The coverage rows are drawn by `SoilHUD:drawCoverageLines`, which draws a row wider than the panel's inner width smaller instead of letting it spill past the edge (the rate panel's target block does the same).
- [x] The sprayer info panel's stats bar shows the same coverage in two cells (the PASS percentage and the session area in hectares). On a rig without sections, once a pass is under way (session coverage above 0), both now carry a "~" (`~57%`, `~2.28 ha`); the cells are narrow, so no word is added and no string is new. An idle rig, a reload, a product switch and a client show no "~". One gap is known and owed: on a sectioned rig the first metres of a pass are counted by the 2 m overlap cells before the first 10 m boom cell is accepted, so for the first metres at field entry both labels can say estimated.
- The in-game check is the TESTING row for this PR. Design origin: Design's answer of 2026-10-02 section 2 (a volume-derived fallback is labelled estimated).

## 2026-11-21: comments named the wrong key for the settings panel (MAINTENANCE row 201)
- [x] Comment-only. The comments above `SoilFertilityManager:onOpenSettingsInput` and at the settings panel's creation, the header of `SoilSettingsPanel.lua` and the headers and notes in `SoilSettingsUI.lua` said the settings panel opens on "Shift+O"; the action `SF_OPEN_SETTINGS` ships on Right Shift + S. The comments now name the action. The in-game check is the TESTING row for this PR (none needed). Design origin: none.

## 2026-11-21: the backup refill's AI test has a bar that can fail (MAINTENANCE row 320)
- [x] Test-only. With the helper-buy setting on, the sprayer hook's backup refill (issue #125) puts a pass's litres back and charges the farm for a hired worker only. The removed `spec_aiVehicle.isActive` term, put back at that block, failed no bar, because group 13 of `SF-1098-helperbuy_player_spec_test.lua` runs an empty pass that never reaches it. `MAINT-320-backup_refill_ai_term_spec_test.lua` (17 assertions) runs real passes through the hook and a real soil system, on a custom product (UAN32) whose catalogue entry and price are filled by the real `registerCustomSprayTypes` and not by the test (base-game FERTILIZER is in neither table in production, so a pass on it never reaches the refill's AI test): a hired worker is charged once and refilled, an unoccupied implement with only that flag is not, and the setting off stops both. The fill type and spray type managers are modelled, and the native sprayer does not drain the tank in this world, so the refill's +10 L is measured on an undrained tank. Restoring the term fails the unoccupied-implement rows (B2 to B4); `mutate_maint320.py` kills 4 of 4; stopping registration from filling either table fails the registration rows (R2, R3) and the hired-worker rows.
- The in-game check is the TESTING row for this PR (none needed). Design origin: none.

## 2026-11-27: See & Spray herbicide reads the game's weed map (MAINTENANCE row 343, #1174)

- [x] With See & Spray bought, the per-nozzle herbicide decision used only Soil's own weed pressure. A new field starts at 0 and only the daily batch fills it from the game's weed map, so with real weeds on a field whose pressure was still 0 every nozzle closed as "no target" (shown by the bar, not yet in game): the boom areas did not run, the usage was scaled to zero and the game's spray map did not change. `SFNozzleEffects:sfUpdateNozzleEffectState` now reads the game's weed state at the nozzle's probe point the way the sprayer credit hook does (0, or 7 and up, is no target; anything else is a target) and uses Soil's pressure only when the map cannot be read.
- [x] A map with no weed layer answers 0 everywhere, so `getMapHasWeed()` is checked first. Such a map falls back to Soil's pressure instead of closing every nozzle for good.
- [x] When See & Spray closes the whole boom, `log.txt` now gets one line per closing, at most one every 30 s: the reason (`notarget` or `full`) and whether the weed reading came from the game's map or from Soil's pressure. Before this the decision appeared nowhere in the log.
- [x] Bar: `MAINT-343-see_spray_herbicide_engine_weed_spec_test.lua` (33 assertions, from the real `onUpdate` through `getIsWorkAreaActive` and `getSprayerUsage`), red on development before the change. `mutate_maint343.py` kills 14 of 14 mutants.
- [~] Not proved: the game's own `processSprayerArea` and tank drain, a real map's weed layer returning the state the bar returns, and anything on the installed game. The field-level check for a sprayer with no nozzle nodes (`sfCheckFieldSeeSpraysTarget`) still reads Soil's pressure only.
- The in-game check is the TESTING row for this PR. Design origin: none.

## 2026-11-27: one shared weed-state boundary for See & Spray herbicide (MAINTENANCE row 346)

- [x] The first native weed state that means "weeds gone" (0, or 7 and up; `maps_weed.xml`: a herbicide turns states 1 to 6 into 0 or 7 to 9) was a literal in the sprayer credit hook and a separate copy in the per-nozzle decision. It is now one constant, `SoilConstants.SEE_AND_SPRAY.WEED_STATE_WITHERED_FROM`, read by both, so they cannot disagree about which weed states are a target. No behaviour change.
- [x] Bars: `MAINT-346-weed_state_boundary_hook_spec_test.lua` (5 assertions, from the real credit-hook chain) and group W8 of `MAINT-343-see_spray_herbicide_engine_weed_spec_test.lua` (the nozzle side), three assertions red on development before the change. `mutate_maint346.py` kills 5 of 5 mutants; `mutate_maint343.py` follows the constant and still kills 14 of 14.
- [~] Not proved: a map whose weed table differs from the base-game one would still be read by both with the same boundary. Deriving it from the map's own herbicide table is not part of this change.
- The in-game check is the TESTING row for this PR (none needed). Design origin: none.

## 2026-11-30: potassium leaches by soil class (#1172, proposal #1173)

- [x] Rain and irrigation take potassium off sandy fields faster (factor 2.0) and off clay fields slower (0.6). Loam fields (1.0), nitrogen and phosphorus are unchanged. The soil class comes from Seasonal Crop Stress; without it the factor is 1.0. `SoilFieldInfo` prints the class and the factor.
- [x] Bar: `sf_k_soil_retention_test.lua` (34 assertions).
- [~] Not proved: any in-game run. SCS derives the class from the field ID, not from the terrain. SCS that is installed but switched off still reports a class, so the factor still applies.

## 2026-11-30: `SoilRerollUnownedFields` keeps every farm's soil (#1179)

- [x] The command re-rolls only land that no farm owns. Before, it kept only the fields of the farm that ran it, so a multiplayer host re-rolled and saved the other farms' fields. Joined players get the new field values straight away.
- [x] Bar: `SF-reroll_other_farms_spec_test.lua` (31 assertions). `mutate_sf_reroll_other_farms.py` kills 9 of 9 mutants.
- [~] Not proved: any in-game run, single-player or multiplayer.

## 2026-11-30: Precision Farming turns Soil off for the session, not the save (#1180)

- [x] With Precision Farming active, Soil still turns off, but the player's own on/off choice stays in the settings file, so the next load without Precision Farming starts Soil again.
- [x] Bar: `SF-pf_reenable_spec_test.lua` (44 assertions). `mutate_sf_pf_reenable.py` kills 11 of 11 mutants.
- [~] Not proved: any in-game run. A save that an earlier version already wrote as off needs `SoilEnable` one time. During a Precision Farming session `SoilResetSettings` does not change the on/off setting.

## 2026-11-30: a HUD or panel that fails to start no longer turns the mod off (#1181)

- [x] If the Soil HUD or a panel raises during start, the simulation keeps running and nothing is written to the settings file. A failed monitor stays hidden but keeps field detection; the settings and tuning panels try again on the next open; other panels are retired for the session.
- [x] Bar: `SF-hud_init_keeps_sim_spec_test.lua` (55 assertions). `mutate_sf_hud_init_keeps_sim.py` kills 18 of 18 mutants.
- [~] Not proved: any in-game run. The player gets a log line, no message on screen.

## 2026-12-02: a soilData.xml that cannot load or be created is a failure (#1187)

- [x] `loadXMLFile` and `createXMLFile` return 0 on failure, and 0 is true in Lua. The load, marker-read and save sites now reject 0 as well as nil, so a failed save no longer logs success.
- [x] Bars: `SF-corrupt_soildata_handle_test.lua` (72 assertions) and the QC group in `CD15-1b-save_participant_spec_test.lua` (52 assertions in all). `mutate_sf_corrupt_soildata.py` kills 18 of 18 mutants.
- [~] Not proved: any in-game run, and what the real engine returns for reads on handle 0.

## 2026-12-02: the named disease comes from the crop in the field (#1186)

- [x] The disease pick, the scout report, the hybrid pre-pass and the admin Set Disease list use the sown crop, and fall back to the last crop when nothing is sown. Before, wheat after soybean got a soybean disease.
- [x] Bars: `SF-disease_sown_crop_test.lua` (46 assertions) and `SF-disease_sown_crop_panel_test.lua` (5). `mutate_sf_disease_sown_crop.py` kills 21 of 21 mutants.
- [~] Not proved: any in-game run. Multiplayer clients do not receive the sown crop, so a client's label can differ from the server's pick.

## 2026-12-02: a harvest past midnight shifts the crop history one time (#1188)

- [x] A harvest that continues past midnight, or after a short pause, no longer shifts the crop history again, so one crop no longer shows "Fatigue". Regrowth and a newly sown crop still shift.
- [x] Bar: `SF-history_shift_once_per_cycle_test.lua` (111 assertions). `mutate_sf_history_shift_once.py` killed 43 of 43 mutants in the PR; it was not rerun for this entry.
- [~] Not proved: any in-game run. A long enough pause inside one harvest still shifts again (more than 1 period in a forage cut, 2 after a same-crop sowing during the harvest, 6 otherwise), and the 2-period window after sowing rests on crop growth times that were not checked against the base maps' foliage.

## 2026-12-02: the sprayer remap restores FillType and SprayType when the call fails (#1189)

- [x] If the wrapped sprayer call fails, both globals go back before the same error is raised. Before, the custom copies stayed for the session.
- [x] Bar: `SF-sprayer_remap_restore_test.lua` (40 assertions). `mutate_sf_sprayer_remap_restore.py` killed 12 of 12 mutants in the PR; it was not rerun for this entry.
- [~] Not proved: any in-game run, and what `getfenv(0)` gives a mod in the game.

## 2026-12-02: a pea crop counts as a legume (#1190)

- [x] The fruit `PEA` now gets the legume spring N bonus, the standing N trickle and the "Bonus" rotation status. The legume list had only `peas`.
- [x] Bar: `SF-pea_is_a_legume_test.lua` (21 assertions). `mutate_sf_pea_is_a_legume.py` killed 6 of 6 mutants in the PR; it was not rerun for this entry.
- [~] Not proved: any in-game run.

## 2026-12-03: leaching pauses while the ground is frozen (#1178, proposal #1177)

- [x] After 2 days in a row with an average at or below 0 C, rain and moisture stop leaching N, P and K and rain stops acidifying; 2 days in a row above 0 C resume it. A day needs 12 hourly readings to count. Without a WeatherGuard temperature nothing is paused. `soilStatus` shows the state, and it is saved.
- [x] Bar: `sf1177_frozen_ground_test.lua` (107 assertions).
- [x] In game, single-player, automated, build 6b607e4f (2026-12-02): freeze, no leach while frozen, thaw, save and reload, no WeatherGuard, frozen save without WeatherGuard, and Rain Effects off all passed.
- [~] Not proved: multiplayer, and the StateLedger save path in game.

## 2026-12-03: no credit and no drain on a tick the game processed nothing (#1193)

- [x] With AUTO off on land the game refuses to spray (land no farm owns, released land, another farm's land), the game sets the sprayer's work area inactive and still raises `onEndWorkAreaProcessing(dt, hasProcessed)` with `hasProcessed` false. Soil's area hook did not read the argument: it credited the soil, and since #1154 `drainCreditedLitres` took the credited litres out of the tank, so the player paid for fertilizer the ground never got. The reporter measured 6 to 10 L out of the tank and 20 of 25 value cells raised in 7 seconds while the engine changed 0 of 25 ground cells. The hook now returns when `hasProcessed` is false, before any credit, coverage or drain, and writes one debug line per three seconds.
- [x] It is not a gate on `wap.isActive`: on an already fertilised field the game's processing function runs and changes no pixel, so `hasProcessed` is true while `isActive` is false, and that tick is still credited (#764). The test is `== false`, so a caller that raises the event without the argument is still credited.
- [x] Bar: `SF-1193-no_credit_when_nothing_processed_entry_point_test.lua` (20 assertions, from `Sprayer.onEndWorkAreaProcessing` through the real area hook, the drain-token hook and a real tank); development fails 11 of them. Ten hand mutants of the new lines, all killed. `MAINT-166-protection_sprayer_world.lua` gains an optional third argument on `world:tick`.
- [~] Not proved: multiplayer, solid products, the AI helper in buy mode (its work areas are active, so no change is expected), contracts, and the game itself.
- The in-game check is the TESTING row for this PR. Design origin: none.

## 2026-12-10: the chemical durations take the suite reference month of 15 days (Time Guard #11)

- [x] Soil's own reference, `SoilConstants.DURATION.REFERENCE_DPP`, was 3. It is now 15, read from Time Guard (`TimeGuard.REFERENCE_DAYS_PER_PERIOD`) with 15 as the fallback. The counts are written in reference-month days (herbicide 70, insecticide 150, fungicide 175, drilling horizon 35: the old 14, 30, 35, 7 times 5), so the days a player gets are the same on every days-per-month setting. Time Guard absent plays the old 14/30/35/7 (`DURATION.ABSENT_DPP = 3`).
- [x] Bar: `SF-ref15-duration_reference_test.lua` (43 assertions); `mutate_sf_ref15_soil.py` killed 18 of 18 mutants.
- [~] It must merge after the Time Guard PR that moves its constant to 15. Open for the maintainers: whether the counts should stay 35/14/30/7 at the new reference (about 5 times shorter at every setting).
## 2026-12-10: the waterlogging kill stays above Seasonal Crop Stress's field capacity (decision 6 on Seasonal Crop Stress #273)

- [x] Seasonal Crop Stress water part A (Seasonal Crop Stress #292) publishes moisture as 0 = wilting point, 0.8 = field capacity, 1 = saturation. The establishment kill (`EstablishmentFailure.lua`) tripped at 0.85 minus up to 0.20 for compaction, times 0.85 for direct drilling, floor 0.5: 0.7225 for stubble and 0.5525 for a compacted stubble seedbed, below field capacity. With part A a seedbed at field capacity lost its crop.
- [x] When Seasonal Crop Stress publishes `getFieldWater`, the trip point is field capacity plus a quarter of the way to saturation (0.85 at field capacity 0.8, today's number), shrunk by compaction and by the seedbed weight in the old proportions on that margin only: 0.8325 to 0.85 at field capacity 0.8, always above field capacity. The severity dial scales only the water above field capacity. A `getFieldWater` that raises or answers nothing reads as Seasonal Crop Stress's own 0.8. A Seasonal Crop Stress without `getFieldWater` (the released one) keeps every old number.
- [x] Bar: `establishment_scs_scale_entry_test.lua` (121 assertions through `dailyKillCheck`, field and per-cell paths); development fails 77 of its rows. Twenty-five hand mutants in `mutate_sf_establishment_scs_scale.py`, all killed.
- [~] Not proved: multiplayer, the positional per-cell path with Seasonal Crop Stress cells in game, the density write after a kill.
- Other readers of the moisture value (traffic drag 0.5, disease wet 0.75, crossing 0.6, drilling advice 0.5, and the no-rain leach 0.55) still use old-scale numbers; they are separate items.

## 2026-12-07: manure, slurry, digestate and compost add organic matter by the carbon that stays in the soil (#1219)

- [x] Each organic product adds OM by one rule: tonnes x carbon a tonne x the long-term humification coefficient / 17.38 t C an OM point (1 % SOM in 0-23 cm). One pass at 1.0x now adds 0.001 to 0.011 OM, not 0.04 to 0.60. A manure pass was 49 times the rule, digestate 141 times; #695 had cut compost per 1,000 kg, so a compost pass still gave 0.60.
- [x] The sprayer info panel always shows the OM row for an organic product.
- [x] Bar: `SF-A6-organic_om_scale_spec_test.lua` (76 assertions; development fails 23 and then stops on the missing panel function). `mutate_sf_a6_organic_om.py` killed 11 of 11 mutants. Full suite 11,307 passed.
- [~] Not proved: the game itself (an A/B run is queued), multiplayer, contract fields, modded spreaders.
- [ ] Waits on: the OM map precision (a pass is now below half a map step, so the map does not show it), the AUTO rate for organics, the compost heap yield for slurry and digestate, and the help texts with the old numbers. Each is its own item in #1219.

## 2026-12-12: the StateLedger table keeps the tillage flags (no-till OM credit after a reload)
- [x] `getSoilStateTable` now writes `tilledSinceHarvest` and `noTillActive`, and `applySoilStateTable` reads them back, as the XML save and load already do. Before, a ploughed field loaded from the ledger came back with no flags, so a later no-till crop could be read as no-till and earn the daily OM credit.
- [x] An old ledger block without the keys loads as before (both flags stay nil, which reads as false). A non-boolean value is ignored.
- [x] Bar: `SF-T9-ledger_tillage_flags_test.lua` (18 assertions, through the table save, the table load and the real daily entry); development fails 12 of them. 13 hand mutants, all killed.
- [~] Not proved: a reload with StateLedger installed in game, and multiplayer.

## 2026-12-10: neighbour crossing gate 0.7 on the millimetre moisture scale (#1249)
- [x] On an SCS that publishes `getFieldWater`, disease crosses a field boundary from moisture 0.7 instead of 0.6. The old scale keeps 0.6; no moisture read means no crossing.
- [x] Bar `SF-1249-crossing_mm_scale_test.lua` (19 rows; development fails 5) and 14 mutants, all killed. Full suite 11250 assertions, 0 failed.
- [~] Not proved: no in-game run; 0.7 is a balance value from the audit, with no source for a soil-water crossing threshold. Draft until the decisions on #1249.
## Soil's six non-money Time Guard accruals are declared `simulation` (2026-12-10)

- [x] Material age, maintenance, condition, hay member, yard ladder (`SoilMaterialDownBridge.lua`) and scouting age (`SoilScoutingBridge.lua`) were declared `calendar`. They move no money, so they are now `simulation`. A Time Guard that gives up a period it was switched off for (Time Guard #15, proposal #14) gives up money classes only, so material and walked cells keep ageing while Time Guard is off. Harmless before #15: Time Guard on development stores the class and never reads it, and a Time Guard without the class files it as `calendar`, as today.
- [x] Bar `SF-accrual-classes-simulation_entry_test.lua` (39 assertions; development fails 10) and a battery of 14 hand mutants, all killed (`mutate_sf_accrual_classes.py`).
- [~] Not proved: multiplayer.
## 2026-12-19: a planned crop for the pre-plant build, P and K (#1197, part 1)
- [~] Draft. A farm can plan one crop per farmland from the Rotation Planner and the Esc Soil page (the start list: the plannable crops with a target row). AUTO's pre-plant build on bare ground then aims at that crop's P and K row instead of the default 40/40. The plan clears when a crop with a target row is sown, when the land changes owner, and when the map no longer has the crop. Set by any member of the owning farm; the server checks the sender's farm per farmland, and one selection on a Soil list row sets every farmland of the row it owns, saved per farmland. Saved in soilData.xml and the state ledger; carried on the field wire, the join batch and the target result.
- [x] Bars: `SF-1197-planned_crop_dose_test.lua`, `SF-1197-planned_crop_store_screens_test.lua`, `SF-1197-planned_crop_hud_l10n_test.lua`, group PC of `MAINT-85-event_authorization_spec_test.lua`, `networksync_roundtrip_test.lua`, R9 rows of `SF-73-mode_and_result_events_spec_test.lua`. Battery `mutate_1197_planned_crop.py`, 25 mutants.
- [~] Not proved: the screens in game, multiplayer on a real server. Not built: nitrogen (part 2), the legume screens, FarmTablet.
## 2026-12-10: one farm-of-record helper (proposal #1246)
- [~] Draft. `FarmOfRecord` answers which farm is responsible for a parcel: the owner, or the operator of a contract on unowned land. First consumer: the reroll console command (T18). Other mods move to it one PR at a time.
## 2026-12-10: AUTO works a field edge, and a helper stops only after 10 m of refused travel (#1225)
- [x] With AUTO on, off-field cells under the boom are no longer a refusal while they are 10 percent or less of the cells the boom meets (the field's own farmland, farmland 0 and the not-buyable farmland id). The product is charged for the full boom width, as the base game does. A manual edge pass doses.
- [x] A helper stops only after about 10 m of the sprayer's travel with every cycle refused. A cycle with no field ground under the boom is paused and not counted. Another farm's field or ground, unowned field ground and a contract field without mission access still refuse and stop the helper after about 10 m. Before, the helper stopped after two refused cycles.
- [x] Bars: `SF-auto_helper_edge_stop_test.lua` (new), and the changed rows of `SF-73-target_entry_point_test.lua`, `SF-73-width_witness_spec_test.lua` (W5b) and `SF-1182-bare_ground_witness_test.lua`. Development fails 33 rows and the new bench does not load. Battery `mutate_sf_auto_helper_edge_stop.py`, 35 mutants.
- [~] Not proved: a corner or an angled field end on a normal field (the base AI may keep the boom down past 10 m with more than 10 percent off field), and multiplayer.
## 2026-12-10: traffic bruise gate 0.65 on the millimetre moisture scale (#1249)

- [x] With Seasonal Crop Stress water part A (it publishes `getFieldWater`) the bruise gate on a standing crop is a blended wetness of 0.65 instead of 0.5, the 90 percent of field capacity water point of the sourced trafficability limit. With an older Seasonal Crop Stress, or none, it stays 0.5. The compaction multiplier is unchanged.
- [x] Bar: `SF-1249-traffic_gate_mm_scale_test.lua` (24 assertions through `_checkVehicleCompaction`; development fails 6). Battery `mutate_sf1249.py`: 15 mutants, all killed.
- [~] Not proved: in game, multiplayer, soils other than loam. Design origin: none (proposal #1249, draft until its decisions are made).
## 2026-12-06: yield follows each crop's own N, P and K targets (#1196, yield rule)

- [x] The nutrient yield penalty starts at the lower edge of the window AUTO fills into (the crop's `opt` less two map steps), not at 50 for every crop. Ground that AUTO filled to the crop's target loses no yield. PEA reads the peas row, GREENBEAN the beans row, a crop with no row the default row. The mower forage path keeps 50.
- [x] The harvest, the ZoneYield capture, the monitor forecast and `SoilFieldForecast` use one helper and agree. The status word, the need flag, urgency (also the painted layer), the treatment plan and dialog, the PDA treatment list and merged rows, the map's limiting nutrient and the sprayer panel judge a standing crop against the same thresholds; bare ground and stubble are judged on the default row for P and K.
- [x] Bar: `SF-1196-yield_crop_targets_test.lua` (271 assertions; on development 72 fail and four groups stop because the helpers do not exist). Its table checks hold both target tables, so the bar passes with or without the target-table change of #1196 (checked on a merged tree). `mutate_sf1196_yield_crop_targets.py`: 39 mutants, see the PR.
- [~] Must ship in the same release as the target-table change of #1196.
- [~] Not proved: multiplayer; the usual owned-field capture with a patchy field (the capture did not run in normal play, #1206).
## 2026-12-06: disease grows only under a living crop and carries to the next crop as inoculum (#1210)

- [x] Disease pressure grows only under a living host crop. A host read over the field polygons (each fruit's growth states, sliced over frames) finds the crop; a harvest ends the host at the first daily pass with no combine cut.
- [x] At the host end the crop's peak pressure becomes an inoculum record: residue-borne pathogens decay over months and ploughing buries most of them (0.145 left active after a full plough); soil-borne pathogens last years and tillage does not help; rusts, mildews and late blight leave nothing. Maize and sorghum leave Fusarium head blight for a later wheat.
- [x] A record feeds only a later crop that is a host of the same pathogen, every day, with the season and the dry damping, also under fungicide protection; it names the onset. The crop rotation multiplier on disease is gone (the records model rotation).
- [x] A fungicide on a field with no crop has no effect; a named treatment there is refused and costs nothing (a sprayer still uses its product). No flat disease cut per tillage pass; no spread or boundary seeding without a host.
- [x] An inoculum line in the field dialog and the scout report; the rotation planner shows more disease where a record waits. Saved, loaded (XML and StateLedger) and synced.
- [x] Bars: `SF-A3-host_step_spec_test.lua` and `SF-A3-disease_carry_spec_test.lua` on the world `SF-A3-host_world.lua`; batteries `mutate_sf_a3_host_step.py` and `mutate_sf_a3_disease_carry.py` (counts in the PR).
- [~] Not proved: multiplayer, a dedicated server, a real new career, contract fields in game.
## 2026-12-04: soybean, pea and beans leave nitrogen (#1203)

- [x] A soybean, pea or bean harvest removes its net soil N: gross N x a net factor (soybean 0.25, pea 0.15, field beans 0.20, green beans 0.25). P and K do not change. FS25 `PEA` reads the N of the `peas` row.
- [x] The spring credit after such a harvest is 4.5 N points (2.25 after green beans), times the legume share of the farmland record, paid once for each harvest. A fallow field, a load in spring and a long time skip no longer pay it again. It is paid whatever is grown before or after. A legume harvested before the update gets no credit for that harvest. Alfalfa, clover and luzerne keep the older rule; where a soybean, pea or bean credit is owed on the same farmland record, that credit is paid instead.
- [x] No setting. The help lines that described the old credit are corrected. The guide line stays an `[EN]` placeholder in the files that had one.
- [x] The owed legume area is synced to clients (three field events and the NetworkSync bridge).
- [x] Tests: `SF-legume_n_balance_test.lua` (263 assertions; 117 fail on development) and `mutate_sf_legume_n_balance.py` (46 of 46 mutants killed).
- [x] In game, automated A/B in single player: a real combine soybean strip removed N 6.4 per full harvest (development 25.6) and P 10.4 on both; the first spring paid 4.5 x the strip's share of the farmland, the second spring on the bare field paid 0 (development 1.5 in each spring); a forced green bean harvest removed 6.0 (development 24.0) and paid 2.25; alfalfa paid 1.5 in both springs on both builds.
- [x] The maintainers decided this design on #1203: the net factors, the 4.5 point credit (2.25 after green beans), the credit times the legume share of the farmland, the credit after a legume that follows a legume, and `PEA` reads the `peas` row.
- [~] Not proved: multiplayer with a second machine, and pea, bean and green bean harvests with a real harvester in game. Design origin: proposal #1203.
## 2026-12-11: the scouting fallback save and load use the XML handle the engine gives (no issue)

- [x] `createXMLFile` and `loadXMLFile` return a number handle. `SoilScoutingBridge.saveFallback` and `loadFallback` called `handle:getInt`, `handle:getChild`, `handle:createChild` and `cell:setInt` on it, which raises, and the surrounding `pcall` logged "fallback save/load failed". Without StateLedger the walked mask was never persisted. Both now use `setXMLInt`, `getXMLInt`, `hasXMLProperty` and the like over indexed `masks.cell(i)` rows, skip rows by the SF-22 rules, and delete the handle on every path.
- [x] Bar `SF-scouting_fallback_xml_handle_test.lua` (30 assertions, number handles; development fails 12) and `mutate_scouting_fallback_xml.py` (16 mutants, all killed).
- [~] Not proved: the game itself (the file written by the real engine and read back after a reload), and multiplayer.
## 2026-12-08: one AUTO pass doses each soil pixel one time (#1230)

- [x] AUTO picks a soil pixel by its centre and reads and writes it through a square inside it, as the manual pass does (#1125, #1135). In game on `development` c03fc5eb, one driven UAN32 pass used 292 L per ha for a 60.8 L rate. The cause: the engine counts each pixel that a thin work cycle touches (measured in game).
- [x] A cycle that moves the boom a few centimetres keeps the held line. On the bench, cycles under 5 cm applied nothing before.
- [x] Between two pixel rows a multiplayer client keeps the last result and its nozzle effects, no extra event is sent, and the L/min reading stays steady.
- [x] Tests: new E15 rows in `SF-73-target_entry_point_test.lua` and C7, C8 in the nozzle test; 26 assertions fail on `development`. Whole suite: 11290 passed, 0 failed. 20 hand mutants, all killed.
- [x] In game, three driven UAN32 passes: 59.8 to 65.9 L per ha for a 60.8 L rate (`development`: 14.5 to 406.7). A half-pixel square counts one pixel.
- [~] Not proved: one dose still varies with frame time (0.82 to 1.36 passes on inner pixels; one write of 2.6 passes on the slow pass). Hired helpers, multiplayer, other products, contract and unowned land did not run.
## 2026-12-08: nitrogen fertilizers use one scale (#1205)

- [x] Urea, AN, AMS, UAN32, UAN28, anhydrous, liquid urea and liquid AMS now give soil N points from the nitrogen they hold: 3 kg of N per hectare for one point. A 1.0x pass of urea, UAN, anhydrous or liquid urea gives about 26 points; AMS and liquid AMS about 12.
- [x] The 1.0x rates of UAN32 (185 L/ha), UAN28 (215), anhydrous (155), liquid urea (350) and liquid AMS (385) follow. Their shop, helper and bulk prices follow the price for each kg of N: urea's, with the 2025 US retail ratios for UAN and anhydrous; liquid AMS follows dry AMS. Dry urea, AN and AMS keep their rates and prices.
- [x] Bar: `SF-1205-nitrogen_one_scale_spec_test.lua` (118 assertions). `mutate_sf_1205_nitrogen_scale.py` killed 44 of 44 mutants. Whole suite 11,352 assertions, 0 failed.
- [x] In game, 2026-12-08: 102 checks passed and 2 failed; both failures are the AUTO checks. A save made before the change loaded with the same soil values and tank litres (8 of 8).
- [~] Not fixed here: in game, AUTO doses more than 1.0x, before and after this change (#1230). Not proved: a real multi-tank rig, multiplayer.
## 2026-12-12: the One Ground features read the Option-Scaling profile (SettingsHub dials)

- [x] `GrowthBlock`, `GrowthCredit` and `ZoneYield` read the difficulty profile with `pcall(OptionScalingResolver.readProfile, OptionScalingResolver, hub)`. The vendored `readProfile(settingsHub)` takes the hub as its one argument, so the resolver table itself was handed in as the hub, found no `getValue`, and answered "no spine" (nil). Every change of the Agronomy dial was ignored by the growth hold's restore cap, the growth credit's threshold and the zone yield's variation scale; all three always ran at their neutral. The three reads now pass the hub only.
- [x] Nothing changes at the default dial (1.0, Standard preset): the declared values are neutral there. A player who moves the Agronomy dial now moves these three. With the dial at 2.0 the restore cap is 2 states, the credit threshold 3 periods and the yield variation scale 1.5; at 0 the variation scale is 0.5 (the declarations are `GrowthBlock.RESTORE_DECLARATION`, `GrowthCredit.THRESHOLD_DECLARATION` and `ZoneYield.VARIATION_DECLARATION`; the dial values are set by hand in the bar, the difficulty preset does not move the dials yet).
- [x] Bar: `read_profile_argument_test.lua` (38 assertions, 16 fail on development), through the three classes' own `_readProfile`. Battery `mutate_read_profile_argument.py` (16 mutants).
- [~] Not proved: the game itself, and multiplayer (the profile is read on whichever machine runs the code, as before).
## 2026-12-11: SoilDisable stops the whole mod, not only the update loop

- [x] `SoilDisable` and the Enable Mod setting only set `settings.enabled = false`. The Time Guard day passes registered at load (establishment kill, viability, growth credit, material age, maintenance, condition, hay and yard ladder, scouting age), the compost day tick, the sprayer rate multiplier, the section sensor, See and Spray, variable rate and overlap prevention hooks, and the dog early warning did not read it, so a mod switched off mid-session kept running. Each now stops while the switch is an explicit false and resumes on `SoilEnable`. A missing manager or a missing value reads as on. With no Time Guard, compost does not replay the disabled days on `SoilEnable`.
- [x] Bars: `SF-disable-master_switch_accruals_test.lua` (66 assertions) and `SF-disable-master_switch_sprayer_test.lua` (16); development fails 20. Mutation battery `mutate_sf_disable_master.py`: 26 mutants, all killed. Full suite 11,313 assertions.
- [~] Not proved: in game, multiplayer, and that a sprayer with sections suppressed at the moment of the disable recovers on the next pass.
- Design origin: none.
## 2026-12-11: the scouting mask delta line is a debug line (#1241)

- [x] `SoilScoutingBridge.sendFarmDelta` printed `SF22_MASK_DELTA_SENT` at info level for every newly scouted cell while a teammate of the same farm was connected, so the log filled while a player walked a field. It is now a debug line. The delta still goes to every remote teammate. `SF22_MASK_FULL_SENT` (one per joining player) stays an info line.
- [x] Bar: `SF-1241-mask_delta_log_test.lua` (11 assertions); development fails 4 of them. Twelve hand mutants, all killed.
- [~] Not proved: real multiplayer (the in-game check puts two fake teammate connections into the real call in a single player game).
## 2026-12-10: `soilStatus` is a console command

- [x] `soilStatus` was documented in the help text, the test notes and the translated dedicated-server help, but only existed as a global Lua function (`getfenv(0)["soilStatus"]`). Every other Soil command goes through `addConsoleCommand` in `SoilSettingsGUI:registerConsoleCommands`, and the engine console runs only registered commands. `soilStatus` is now registered there and returns the report that `soilStatus()` prints. The text is built once, in `soilStatusText()` in `src/main.lua`. Nothing is added to the report and the command writes nothing. It is not admin-gated, the same as `SoilShowSettings`: it only reads.
- [x] Bar: `sf_soilstatus_console_test.lua` (13 assertions, from `registerConsoleCommands` through an engine call; development fails 9 of them). 13 hand mutants in `mutate_soilstatus_console.py`, all killed.
- [~] Not proved: multiplayer client against a dedicated server.
## 2026-12-10: the per-square yield capture runs at the growth step, and the forecast shows what the harvest applies (#1206)

- [x] The capture used to queue only when the farmland's region plan was current at the growth step. A daily N, P or K write with no farmland makes every plan stale, and the first steps after a load have none, so on a normal save the capture never ran and the 0.70 to 1.15 limit never applied. Now a farmland whose plan is missing or stale waits, the plan pass is asked to start, and the capture queues the moment the plan is current. A job that a new plan cancels is wanted again. Ground with no crop or no capture square waits for nothing.
- [x] On a field with a capture in force, the field-average value is limited to 0.70 to 1.15 both in the monitor forecast and on a cut that falls back to the field average, so the forecast is the number the combine applies. A poor field (N, P, K 25, 15, 15) forecast 50 and harvested 50 on development; it now shows 70 and harvests 70. Ground with no capture (N below 20) keeps the plain field average, forecast and harvest agree at 50.
- [x] Bar: `SF-1206-monthly_capture_entry_test.lua` (88 assertions, from the growth-step message through the real manager, plan pass, value-map revisions, cutter hook and `getFieldInfo`); development fails 23 of them. `mutate_sf_1206_monthly_capture.py` killed 19 of 19 mutants. Full suite 11319 assertions, 0 failed.
- [~] Not proved: multiplayer (a client holds no receipts, so its forecast stays the plain field average), real density-map writes and frame time, and why only some cut steps used the spatial value in the reporter's run (a cut strip thinner than one 2 m square was suspected, not tested).
## Material wetness reads the real forecast day, with no climate fill (2026-12-10)

- [x] The rain that wets stored material at the day change is now Weather Guard's `getForecastDayRain(0)` (the largest rain scale of the day's forecast items, and the rain hours), not `getEffectiveRain(0)`. Decided on Weather Guard #12 (option B) and #13 (option E): a per-day reader reads the real forecast with no fill. Before, a day the forecast showed dry could be wetted by climate rain, and a day with a shower after the 00:00 slot could read dry. A day with no rain hours, an unreadable read or an error is a dry day. With a Weather Guard that has no day reads, the old `getEffectiveRain(0)` read is used.
- [x] Bar: `SF-WG12-material_wetness_day_read_test.lua` (42 assertions; development fails 16 of the first 41). `mutate_sf_wg12_wetness_day_read.py` killed 13 of 13.
- [~] Not proved: multiplayer, a real forecast over several days, and the game itself unless the PR body says otherwise. This change must merge after Weather Guard #17.
## 2026-12-10: the organic transition falls back to a 15-day month without Time Guard (Time Guard #11)

- [x] `OrganicCertification:getTransitionDays` used a 30-day month when Time Guard gave no days-per-month. The suite's reference month is now 15 days (decided on Time Guard #11), so the fallback is 15. A transition is 2/3/5 years x 12 x 15 = 360/540/900 days there (it was 720/1080/1800). With Time Guard present nothing changes: the player's own days-per-month is used.
- [x] Bar: `SF-ref15-organic_fallback_test.lua` (13 assertions); `mutate_sf_ref15_orgcert.py` killed 13 of 13 mutants.
- [~] Not proved: any in-game run with Time Guard absent. It merges after the Time Guard PR that moves its constant from 30 to 15.
## 2026-12-10: the shared motion path backup lookup restores the effect's fill type when the retry fails

- [x] The backup wrapper on `g_motionPathEffectManager:getSharedMotionPathEffect` wrote the vanilla index into the effect object, called the vanilla lookup, and wrote the custom index back. The call had no `pcall`, so an error in it left the vanilla index on the effect object. Now the custom index is written back first, then the same error is raised again (`error(err, 0)`). This was the "Limits" item of #1189.
- [x] Bar: `SF-motionpath_retry_restore_test.lua` (34 rows); development fails 6 of them. `mutate_motionpath_retry.py` kills 13 of 13 mutants.
- [~] Not proved: the game itself (an error inside the vanilla lookup cannot be caused on purpose).
## 2026-12-10: the walked-mask own-file fallback rejects an XML handle of 0

- [x] `SoilScoutingBridge.loadFallback` and `saveFallback` only tested the handle for nil. `loadXMLFile` and `createXMLFile` return 0 when they fail, and 0 is true in Lua, so a failed file was read, written and deleted as if it were good. Both now reject 0 and nil and log one line. This is the follow-up the review of #1187 named.
- [x] Bar: `SF-scouting_zero_handle_test.lua` (30 rows); development fails 10 of them. `mutate_scouting_zero_handle.py` kills 17 of 17 mutants.
- [~] Not proved: the game itself. `saveFallback` has no caller in `src`, and `loadFallback` reads a file only when StateLedger is absent and the file exists.
## 2026-12-10: the organic matter map keeps a pass smaller than one raw step (#1219)

- [x] The organic matter value map has 8 bits over 0 to 10, so one raw step is 0.0394 OM. The sprayer pass write rounded each pixel to the nearest step, so a pass under 0.0197 OM a pixel wrote 0. Now the remainder below a step moves from pixel to pixel and from tick to tick of the pass (error diffusion, no random numbers), so the sum over the pixels is the dose. The narrow-tool dot and the PositionalPH-absent strip keep the remainder on the field.
- [x] Storage, unit and range are unchanged (0 to 10, 254 steps), so old saves, the map sync and every reader (HUD, overlay, See and Spray, field dialog, FarmTablet) see the same units.
- [x] Bar: `SF-OM-map_sub_step_pass_test.lua`; development fails 14 of its rows. `mutate_sf_om_map_precision.py` kills 15 of 15 mutants. N, P and K keep the nearest-step rounding.
- [~] Not proved: multiplayer, and pH doses below half a step (its own writer, not changed here).
- Design origin: #1219, order of work step 2.
## 2026-12-09: the P and K targets on stubble follow AUTO's build window (part of #1227)

- [x] On cut or withered ground the field info (`getFieldInfo`) now gives `cropTargets` as the default P and K window AUTO builds to, not the harvested crop's row. Before, potato stubble showed a potato K target of 80 points (320 ppm) on the HUD field box and rate panel while AUTO aimed at 39.6 points (about 158 ppm). Now the HUD target is 40 points (160 ppm). A growing crop keeps its own row. The stubble test is the one AUTO uses (`TargetFootprint.isLivingCrop`, moved out of the witness, not copied), and only for a supported arable crop, as AUTO builds only there (a cut grass field keeps its row).
- [x] Bar: `SF-1227-stubble_hud_target_test.lua` (16 assertions, through the real `getFieldInfo`); development fails 7 of them. Full suite 11238 passed, 3 failed in `om_213_organic_premium_test.lua` (the same 3 fail on development: the local MarketDynamics checkout has no MD-16 files). Ten hand mutants, all killed.
- [~] Not fixed: the N line on stubble. The build table carries the default row's N (50), so the HUD still shows an N target where AUTO refuses N (wheat stubble with urea).
- [~] Not proved: in game (a test is written, not run), multiplayer, the HUD drawing itself.
## 2026-12-09: the AUTO helper stop on ground with no crop says unplanted ground (#1207)

- [x] When AUTO target mode stops a helper because the ground under the boom has no crop, the message now says "target fertilizer paused on unplanted ground". It said "mixed, denied or unknown ground" for every refusal. A refusal that also carries a higher reason (denied access, unknown ground, mixed field or crop) keeps the general line.
- [x] Bar: `SF-73-target_entry_point_test.lua` gains rows E6.5 to E6.20 (176 assertions in the file, 1200 in the 17 files that load `TargetApplication.lua`; development fails 4 of the new rows and then stops with a Lua error). `mutate_sf_1207_auto_stop_bare_ground.py` killed 12 of 12 mutants.
- [x] Two new lines, `sf_target_ai_bare_ground` and `sf_target_ai_bare_ground_host`, are in all 27 translation files. The 26 non-English lines of each key are machine translations of the English line and wait for native review.
- [~] Not proved: any in-game run, multiplayer delivery of the second message class to a client, and the wording in the 26 non-English files.
## 2026-12-08: AUTO no longer stops a Courseplay planter, drill or fertilizing cultivator with a full tank (#1228)

- [x] AUTO does not take a planter, drill or fertilizing cultivator (this includes slurry injection tools of that type). It fertilizes at the rate step, with Courseplay, with a game helper and by hand, and AUTO no longer stops a Courseplay job on a full tank. This replaces the rule that AUTO puts no fertilizer on these machines.
- [x] With "helper buys fertilizer" on and AUTO on, a helper now buys and applies fertilizer on these machines, as it does with AUTO off.
- [x] Bar: `SF-73-target_entry_point_test.lua` group E15 and `SF-73-W1a-hud_target_block_spec_test.lua` C10 and C11; `development` fails 26 of these assertions. `mutate_sf_auto_ground_tools.py` (6 of 6) and `mutate_sf_auto_ground_tools_hud.py` (1 of 1) killed.
- [x] In game, a Courseplay 8.1.0.3 planter on an own field with AUTO on: `development` 12 pass 2 fail (the job stopped at once with Soil's "target fertilizer paused" message), this change 14 pass 0 fail. Maize, with seasonal growth off.
- [~] Not proved: in game a drill, a fertilizing cultivator, a game helper and contract land; multiplayer; and a drill with its fertilizer in a separate tank.
## 2026-12-07: variable rate weights use the full range again (#1226)

- [x] Variable rate and the See and Spray graduated rate now blend each section from its own earlier rate for the same product. Before, both hooks cleared the stored weights first and then read 1.0 as the last value. So each tick started from 1.0: the lowest weight (0.30) showed as 0.72 and the highest (1.50) as 1.20.
- [x] A section with no weight (a centre section, or a See and Spray section over no readable ground) now takes the mean of the other weights when the credit is shared, and the Variable Rate panel draws it at that mean. Before, it took 1.0. With the full range, 1.0 would give a centre section 3.3 times a side section's share over ground at the N target.
- [x] Only the weights stored on this tick for this product share the credit. Before, weights left from an earlier tick or another product (Variable Rate turned off, a product change, a trailed sprayer, a second tank) still shared it. A second tank now gets even shares.
- [x] On a boom across ground with different needs, the share of credit between sections now follows the full 0.30 to 1.50 range. The total credit does not change. This applies where the sprayer is its own root vehicle (see TODO).
- [x] Bars: `SF-section_rate_blend_spec_test.lua` (21 assertions; development fails 18) and `SF-section_rate_weight_share_test.lua` (11 assertions; development fails 6). `mutate_sf_section_rate_blend.py` killed every mutant (count in the PR). `MAINT-232-section_sample_spec_test.lua` expected the old blend; it now expects the rate itself on a first tick.
- [~] Not proved: an in-game run of this branch, and multiplayer.
## 2026-12-06: tillage pays the residue credit once, only for the stubble it works (#1211)

- [x] A plough, cultivator or direct drill pays the residue credit only for the harvest stubble it clears: cut-state fruit on harvested ground, counted in the tool's work areas at the start and at the end of each tick. Bare or worked ground pays nothing. A repeat pass, a later day, a second tool or a save and reload finds no stubble there and pays nothing.
- [x] The credit is organic matter only, 0.15 per full field of stubble, whatever the tool. No N, P or K at tillage (a balance decision, #1211).
- [x] The per-day area cap no longer limits the residue; the weed, pest and disease reductions and the cultivator OM oxidation stay on the changed area and the cap, and now also run on bare ground.
- [x] Harvest stubble (cut or mulched) is not green manure (#674, #778); a mulcher on stubble pays nothing. Mulched stubble pays nothing at the next pass either.
- [x] Bar: `SF-1211-residue_once_spec_test.lua` (108 assertions; on `development` 41 of the 60 that run fail). `mutate_1211_residue_once.py`: 35 of 35 mutants killed. The #738 and #778 benches follow the new rule.
- [~] Not proved: multiplayer, contract fields, a combination drill in game, barley, oat and soybean stubble, a second plough model.
## 2026-12-06: a harvest resets the pest pressure one time, not on each cut

- [x] A harvest now multiplies the field's pest pressure by 0.60 one time, as the #737 ruling intends. Before, the reset ran on each frame of cutting (2,970 calls for one 0.96 ha field), so every harvest set the pests to 0.
- [x] Bar: `SF-pest_harvest_reset_once_test.lua` (39 assertions; development fails 20). `mutate_sf_pest_harvest_reset_once.py` killed 14 of 14 mutants. Full suite 11270 passed, 0 failed.
- [~] Not proved: the in-game single-player cases (queued: a whole-field helper harvest, a save and reload in the middle of a harvest, a sowing then the next harvest), and multiplayer. A field that no sowing reaches between two harvests (a crop that regrows, an NPC or mission field, a crop sown with the mod off) gets no reset at its next harvest.
## 2026-12-06: Smart Sensor, variable rate, See and Spray and the auto-rate index follow standing soybean and pea (#1192)

- [x] Where soybean or pea stands (growth state 2 to the last harvest-ready state), N counts as met for the player tools. Each tool reads the crop at its own point: the centre of a section, or the read point ahead of a nozzle.
- [x] Smart Sensor turns off a section of an N-only product (urea, UAN32) over standing soybean or pea. P and K products keep their rule.
- [x] Variable rate gives an N-only product the minimum weight there, and a product with N, P and K follows min(P, K). Variable rate shares the N credit across the sections; it does not change the product used.
- [x] See and Spray's nutrient pass counts N as adequate at the read point. UAN32 closes; a product with P stays open where P is short. Closed nozzles cut the usage and switch the section's work area off.
- [x] The auto-rate index on a field where `getFieldInfo` says `nitrogenExempt` (#1200) drops N from the weights. An N-only product keeps the index that is set now; it is not reset to 1.10x or more.
- [x] Bar: `SF-1192-legume_tools_test.lua`. `mutate_sf1192_legume_tools.py` kills 18 of 18 mutants.
- [~] Not proved: multiplayer and a dedicated server; the auto-rate part is live only after #1200.
## 2026-12-06: seven crop soil targets follow the extension guides (#1196, target table)

- [x] Potato K 200 ppm on screen (was 320); sugar beet K 160 (was 340), P 24 (was 33) and N 165 (was 195, now the wheat target); soybean, pea and bean K 160 (were 220, 200 and 200). AUTO, the HUD, the treatment screens and the crop-need read for SeasonalCropStress and DairyCore follow them.
- [x] Bar: `SF-1196-crop_target_table_test.lua` (72 assertions; development fails 53). `mutate_sf1196_crop_target_table.py` killed 14 of 14 mutants.
- [~] Must ship in the same release as the yield change of #1196: alone, today's yield rule still cuts these crops below 50.
- [~] Not proved: multiplayer.
## 2026-12-04: rain and irrigation leaching on game time (#1201)

- [x] Rain and irrigation leaching used the real `dt` of the weather hook, so one game hour of the same rain removed 120 times more N, P, K and pH at 1x than at 120x, and almost none during sleep. The leach now uses `dt * getEffectiveTimeScale() / 30`, so a game hour of the same weather removes the same at every speed and during sleep. Paused: no leach. The irrigation pass also runs after one game hour. No new setting.
- [x] Above 15 days per month each game hour leaches `15 / daysPerPeriod` of that, so a year's rain does not leach more on long months. The irrigation pass takes the same factor, so a crop cycle's total stays even.
- [x] On the base maps' rain weights and the Normal short-month fill, a year is computed at about 2.9 N points at 1 day per month and 6.4 to 8.0 at 3 to 28 days (no SeasonalCropStress).
- [x] Bars `sf_leach_game_time_test.lua` (49 assertions) and `sf_leach_month_length_test.lua` (36), through the real `onEnvironmentUpdate`. `mutate_sf_leach_game_time.py`: 23 of 23 mutants killed.
- [x] In game, automated A/B in single player: N per game hour 1x against 120x was 119.9 (rain) and 121.5 (irrigation) on development, 1.000 and 1.01 with the change; sleep against 120x 0.026, now 1.005; the irrigation pass ran 0 times in 24 slept game hours, now 23; 28 days per month against 1 day, per game hour, 1.000, now 0.536; nothing leached while paused. One slept year at 1 day per month: 0.01 N points on development, 2.7 to 3.2 with the change in three runs (one sample of weather in each run).
- [x] The maintainers decided this time base on #1201: `dt * getEffectiveTimeScale() / 30`, and `15 / daysPerPeriod` above 15 days per month.
- [~] Not proved: multiplayer (a client's time scale while the server sleeps), a dedicated server, a played year at more than 1 day per month. Design origin: proposal #1201.

## 2026-12-12: rain and irrigation leaching runs on the server only
- [x] `environment.update` runs on every machine, so a multiplayer client leached its own copy of the field data (N, P, K, pH) between the server's syncs. `applyRainEffects` now returns when `g_server` is nil, which covers both callers (rain and the SeasonalCropStress irrigation pass). Single player, a listen-server host and a dedicated server have `g_server`, so they leach as before.
- [x] Bar `sf_leach_server_only_test.lua` (11 assertions; 6 fail without the change), through the real `onEnvironmentUpdate`. `mutate_sf_leach_server_only.py`: 13 of 13 mutants killed. The seven older leach bars now set `g_server` like the server they model.
- [~] Not proved: a real multiplayer client and server pair; the client sees the server's leach at the next field sync, not each frame; the single player in-game check sets `g_server` to nil for one call, so it is not a client.
## 2026-12-06: pests fall without a host crop; part of them carries over to the next crop (SF-A3 pest carry-over, stacks on #1210)

- [x] Pest pressure grows only under a living host crop. On a field with no crop it is 0 and does not grow. A harvest no longer wipes it: the 0.60 reset ran once for each combine cut.
- [x] When a crop ends, a share that depends on its group (maize and potato 0.5, beet 0.4, cereals, sunflower and sorghum 0.3, oilseed rape and mustard 0.2, pulses 0.1, other crops 0.2) stays as a carry-over. It halves in 12 months. Ploughing, cultivating, subsoiling and mulching stalks lower it (strip-till too, once a hook calls it). The next crop of the same group starts at it; a crop of another group starts at one fifth.
- [x] Insecticide on a field with no crop does nothing. The base-game oat gets its 0.7 multiplier. The field dialog shows the carry-over under the pest row.
- [x] Bar: `SF-A3-pest_carryover_spec_test.lua` (111 assertions) and the B16 rows of the two stream round-trip bars. Mutants: `mutate_sf_a3_pest_carryover.py`, 38 of 38 killed.
- [~] Not proved: multiplayer on two machines. No rotation reaches the first pest yield tier until the pest growth change.
## 2026-12-07: pests grow in season and cost yield by the season's damage (proposal #1216)

- [x] Under a living crop, pest pressure grows with the day's temperature, the crop stage, natural enemies, rain (it slows growth) and a regional pest year (low, normal or bad per crop group, rolled once a year from a saved seed). 20 is the spray threshold of the crop's key pest. In a normal year most fields stay below 20. The crop multiplier table (oat 0.7 and the rest) is gone: the crop's group sets the model.
- [x] The yield loss is the damage of the whole season, shown in the field detail dialog as "Pest damage this season: about -X%". It applies at the first cut on the spatial and the fallback harvest path; a contract field and a field with nutrient cycles off lose nothing to pests.
- [x] An insecticide pass kills most of the pests at once (60 to 90% by crop) and protects the crop for one third of a game month at every month length. It also kills natural enemies, so spraying by the calendar costs more than spraying at the threshold. Damage already done stays.
- [x] Bars: `SF-A3-pest_growth_model_spec_test.lua`, `_spray_`, `_cut_`, `_stream_`, `_carry_` and `_longrun_` (916 assertions; the long run checks six-year cases against the design simulator). `mutate_sf_a3_pest_growth.py`: counts in the PR.
- [~] Not proved: No in-game run yet. Multiplayer on two machines.

## 2026-12-11: without StateLedger the walked mask, the compost batches and the Water Record are saved in their own files (no issue)

- [x] The career save now calls `SoilScoutingBridge.saveFallback` (it had no caller, so the mask was never written), `CompostManager:saveFallback` (`FS25_SoilFertilizer_Compost.xml`, a constant that nothing used) and `SoilMaterialDownBridge.saveWaterFallback` (`sfMaterialWaterBook.xml`). Each is read back at load (`CompostManager:loadFallback`, `SoilMaterialDownBridge.loadWaterFallback`; the mask already had its loader). All three do nothing while StateLedger carries the block, and on a client.
- [x] Compost and the Water Record are written with `MaterialDownCodec` (new `saveFile` and `loadFile`, number-handle XML calls only), the same codec MaterialDown's own file uses.
- [x] Bar `SF-d8-own_file_sidecars_test.lua` (52 assertions; development fails 45) and `mutate_d8_own_file_sidecars.py` (22 mutants, all killed).
- [~] Not proved: the game itself (the real engine writing and reading the three files), and multiplayer. Stacked on the scouting handle fix (a4097706): the mask file only works with that fix.

## 2026-12-12: the no-rain leach from soil water starts at Seasonal Crop Stress's field capacity (#1244)

- [x] With Seasonal Crop Stress loaded and no rain, `applyRainEffects(dt, 0)` runs every 30 s and a field leached whenever its moisture was above 0.55. That number was set when moisture above 0.55 meant irrigated water. Seasonal Crop Stress water part A (Seasonal Crop Stress #292) publishes moisture as 0 = wilting point, 0.8 = field capacity, 1 = saturation, and a winter field sits at 0.5 to 0.8, so every unfrozen dry day leached N, K, P and lime (0 percent of days before part A, 74 percent after, in the offline rule study).
- [x] When Seasonal Crop Stress publishes `getFieldWater`, the pass starts at that field's published `fieldCapacity` (decision D1 of #1244): drive = (moisture - fieldCapacity) / (1 - fieldCapacity) x 0.40, so it is 0 at field capacity and 0.40 at saturation. A `getFieldWater` that raises or answers nothing usable reads as Seasonal Crop Stress's own 0.8 (`IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT`). A Seasonal Crop Stress without `getFieldWater` keeps 0.55 (D2). The rain-day amplifier, the 0.40 scale, the factors, the frozen pause and the filled-day irrigation-rate path are unchanged (D3).
- [x] Bar: `SF-1244-leach_field_capacity_entry_test.lua` (through `onEnvironmentUpdate` with no rain); development fails 20 of its 41 rows. Sixteen hand mutants in `mutate_sf1244_leach_field_capacity.py`, all killed.
- [~] Not proved: multiplayer, the rain-day amplifier `1 + moisture x 0.5 x omBuffer` (kept by decision D3, but it reads the millimetre moisture, 1.2 to 1.4 in winter), the time basis (#1201 and #1202 stay separate, D4), the filled-day path's reference after part A, and the other moisture readers (one PR each, D5).
## 2026-12-12: the bale hooks and every early hook are undone when the mod unloads

- [x] The bale birth, bale delete and bale storage hooks are now registered for cleanup. Before, each load of the mod in one game session put another wrapper on `Bale.register`, `Bale.delete` and the object storage's `addToStorage`.
- [x] `uninstallAll` no longer returns while `installed` is false. `installed` turns true only at the end of `installAll`, so the hooks installed before it (the two early installers, and any installer ahead of one that stopped `installAll`) were never restored.
- [x] Bar: `SF-T7-hook_cleanup_spec_test.lua` (46 assertions, through the installers and `SoilFertilitySystem.delete`). `mutate_sf_t7_hook_cleanup.py` killed 14 of 14 mutants.
- [~] Not proved: any in-game run, and the other hooks that replace an engine function outside `HookManager`.

## 2026-12-06: soybean and pea lose no yield to low soil N, and the Soil screens stop asking for N (#1192)

- [x] Soybean and pea fix their own nitrogen, so soil N no longer cuts their yield. Before, Soil averaged the N, P and K shortfalls for every crop: a soybean field on its own N target (N 30, P 50, K 55) lost 26.7 %. Now the N shortfall counts as 0 for soybean, pea and a map crop named peas, and the average stays over three nutrients, so low P and K cost these crops what they cost any other crop of the same tier. Green beans, field beans and the forage legumes keep the normal N rule.
- [x] One formula, `_nutrientPenalty`, for every place that shows or applies this cut: the combine and forage harvester, the captured zone yield, the monitor forecast, the `SoilFieldForecast` console line and the windrow of a mower that takes soybean. A mower counts no N for soybean or pea either; soybean straw keeps the forage tier of every other straw, and only a grain windrow (SOYBEAN_CUT, which no base-game mower makes) takes the combine's share.
- [x] A save from before this change: zone yield captures of soybean and pea are taken again at the next growth period, and until then the harvest uses the field value, which has no N cut. A harvest already under way keeps the value it froze at its first cut.
- [x] `getFieldInfo` publishes `nitrogenExempt`: true while soybean or pea stands at the field centre, from emergence (growth state 2) to the last harvest-ready state. Sown but not yet up, dead, harvested and stubble are not standing. While it is true no Soil screen asks for N: N status "Good", no FERT chip, no N term in urgency (still over seven terms), the relationship report gives N "IDEAL" with `exempt = true`, the HUD N row shows the reading in a neutral colour with the word "Fixed" and no ticks, and the sprayer panel, map tooltip, both PDAs, the treatment advice, the field dialog, the console and the guide follow. When the field centre is harvested, the normal N rules return at once.
- [x] Four new strings in all 27 language files, as `[EN]` placeholders; the language values follow when the English is final.
- [x] Bars: `SF-1192-legume_yield_test.lua` (192 assertions), `SF-1192-legume_field_flag_test.lua` (164), `SF-1192-legume_screens_test.lua` (205); red on development. The checks read the yield threshold from the code, so they hold before and after the crop-target change of #1196. Mutants: `mutate_sf1192_yield.py` 22, `mutate_sf1192_flag.py` 21, `mutate_sf1192_screens.py` 17, all killed. Whole suite green.
- [x] In game (single player, automated): see the pull request for the development against branch table.
- [~] Not proved: multiplayer (each machine computes the flag from its own density maps); the capture for each map square in normal play (#1206). The N map layer keeps soil-test colours. AUTO, Smart Sensor, variable rate, See and Spray and FarmTablet follow in their own pull requests.
- Design origin: #1192, the maintainer's decisions of 2026-12-04 and the answers of 2026-12-06 (a dead crop is not standing; the N word is "Good"; the language values come later).

## 2026-12-13: the rate keys are in the key help only with a sprayer or spreader
- [x] Rate up, rate down, auto rate and variable rate were in the key help of every vehicle, at high priority. Rate up, rate down and auto rate now register only while the vehicle is or tows a fertilizer applicator (the same test the rate panel uses); variable rate registers only where its key can act (a sprayer on the vehicle or one joint down). They come and go when an implement is attached or detached. In a combine or a plough tractor the Soil rows go from 8 to 4.
- [x] Bar `SF-rate_keys_applicator_only_test.lua` (53 assertions; 16 rows fail on development), through the real `SoilContextInput` and `installContextInput`. `mutate_sf_rate_keys_applicator_only.py`: 26 of 26 mutants killed.
- [~] Not proved: multiplayer; see the pull request for the in-game result.
## 2026-12-13: the Active Map Layer option shows the right name for all 13 layers
- [x] The Active Map Layer option (Soil settings, Map Overlay page) now takes its labels from the map's own layer names (`SoilMapOverlay.LAYER_KEYS`, 0 Off to 12 Organic status). Before, it had its own list of 12 labels with no Yield: the Yield layer showed "Organic Status" and the Organic status layer showed "Off".
- [x] The labels now match the map's wording, so some change: "Off" is "Soil Map: Off", "Weed" is "Weed Pressure", "Org Matter" is "Organic Matter". A label that is too wide for the box is drawn smaller.
- [x] Bar `SF-map_layer_labels_test.lua` (20 assertions; 12 fail on development), through the real `drawMultiControl`. `mutate_sf_map_layer_labels.py`: 14 of 14 mutants killed.
- [~] Not proved: the look of the panel in game. Most non-English files still carry "[EN] Yield" (23 of 26) and "[EN] Organic Status" (25), and ct "[EN] Compaction"; the map shows the same placeholders today.
## 2026-12-13: the Soil Monitor, its rate panel and the work trails hide with the game HUD
- [x] With the game HUD hidden, the Soil Monitor, the rate panel and the work trails stayed on screen. They now stand down while the HUD is hidden, as the cab panels already did. The fallback minimap dots (used only when the per-pixel heatmap is not) do the same; the heatmap itself is drawn by the engine minimap and already hid. With MasterHUD's hide-all on, the rate strip it keeps follows the game HUD too. Edit mode still shows the monitor.
- [x] Bar `SF-hud_hides_with_game_hud_test.lua` (18 assertions; 9 fail on development), through the real `SoilHUD:draw`, `SoilMapOverlay:onDrawMinimap` and `SoilMasterHUDBridge.drawCabTools`. `mutate_sf_hud_hides_with_game_hud.py`: 17 of 17 mutants killed.
- [~] Not proved: in game (a draw-only change; the manual check is in the pull request), MasterHUD in game.
## 2026-12-13: the version dialog names the Read the Dirt action, not "Shift+G"
- [x] The Explore column of the version dialog said "Kneel and press Shift+G to read a spot". The default key is Right Shift+Comma and the player can rebind it. The line now reads "Kneel and use the Read the Dirt key", the action's name in Controls.
- [x] Bar `SF-version_dialog_action_name_test.lua` (8 assertions; 3 fail on development). `mutate_sf_version_dialog_action_name.py`: 13 of 13 mutants killed.
- [~] Not proved: the look of the dialog in game.
## 2026-12-12: the crop-biomass probe skips a tool that is not working (perf)

- [x] The probe on the cultivator, plough, drill and mulcher read the tool's position and the crop on every tick, a parked or raised tool included. It now asks the engine's own `getIsWorkAreaActive` first and returns when no work area is active. In the performance audit of 2026-12-12 the probe was 6 to 9 microseconds per frame with two parked tools and about half of the mod's garbage per frame.
- [~] Not covered: multiplayer, other maps. The mulcher's end hook needs no change: `spec.isWorking` is false on a tick with no active work area.
## 2026-12-12: the rain leach runs about once a second (perf)
- [x] While it rained, the leach ran one full pass over every owned field on every frame. In the performance audit of 2026-12-12 that cost 0.57 ms and 74 KB of garbage per frame with 109 fields. The leach is linear in leach time, so the frames are now summed and applied once per second of real time (`RAIN_LEACH_INTERVAL_MS`), once per game hour of passed time (sleep), and when the rain ends. The rain scale is averaged weighted by leach time, so the total equals the per-frame total.
- [x] A window is applied under one day rule (real rain or the short-month fill) and is closed at a day change, so the rule and the daily pass see the right time. Switching `rainEffects` off drops the open window.
- [~] Not covered: multiplayer, other maps. The total equals the per-frame total exactly without SeasonalCropStress. With it, the pass reads the moisture and the frozen-ground and event state when it runs (up to one second later, up to one game hour in sleep), and the stronger of rain and irrigation is taken on the window's mean rain scale. A save inside a window loses under one second of leach.

## 2026-12-12: mineral phosphorus on a compressed scale (#1263)

- [x] The eight mineral P coefficients (MAP, LIQUID_MAP, DAP, LIQUID_DAP, POLIFOSKA, FERTILIZER, LIQUIDFERTILIZER, STARTER) are 0.27 of the old value. One 1.0x MAP pass adds 25 points = 15 ppm, was 92.6 = 55.6. Real pass about 5.9 ppm (Iowa State PM 1688, Ohio State BMP fact sheet: 20 kg P2O5 per ppm), so the game pass is 2.6 times real on purpose.
- [x] N and K of every product, organic P, harvest removal, rates and prices are unchanged. The AUTO weights move (P is a smaller share of FERTILIZER and POLIFOSKA); the target dose for MAP is 270 kg/ha per 30 point P need.
- [x] Bars: `SF-1263-phosphorus_scale_spec_test.lua`, `SF-1263-phosphorus_auto_rate_spec_test.lua`; `mutate_sf1263_phosphorus_scale.py`.
- [x] The cab panel's trace-nutrient rule is 20 % of the largest (was 8 %), so MAP, DAP and POLIFOSKA show the same rows as before; their N is now 10 to 18 % of P.
- [~] Not fixed here: potassium has the same problem (own proposal); organic P has no source.

## 2026-12-13: every spray route reports its input to organic certification

- [x] A herbicide, an insecticide on the direct route and the fungicide chosen from the Soil menu or the console now call `OrganicCertification:onInputApplied` with the product's name. Before, only fertilizers and the sprayer fungicide did, so those sprays never counted as a breach. A synthetic product on a transitioning or certified field resets it to conventional; SULFUR and COPPER_HYDROXIDE pass. No herbicide or insecticide is on the approved list, so each one is a breach on a protected field.
- [x] The report runs before the weed, pest and disease switches, as the sprayer fungicide route already did, so turning a pressure model off does not turn the organic rule off. A treatment refused for lack of a crop is not reported.
- [x] Tests: new bar `SF-E6-organic_spray_paths_test.lua` (35 rows, 15 fail on development); battery `tools/test/mutate_sf_e6.py`, 16 of 16 killed; full suite green.
- [~] Not proved: multiplayer; the sprayer hook with a real vehicle and a herbicide fill type in game (the offline bar drives the real hook on a rig).

## 2026-12-15: one read of the ground state at a point (#1252)

- [x] `SoilFertilitySystem:getFieldConditions(x, z)` returns the water (mm and tawMm from Seasonal Crop Stress, the excess above field capacity derived here), the frozen flag and the compaction at a point, each with its source. Nothing is written and no Soil rule reads it yet. The wheel and tillage work that needs it is a separate proposal each.
- [x] A value without a source is nil. A point outside any field is nil and creates no field. A client answers from what it holds, or nil.
- [x] Console command `sfFieldConditions [x z]` prints the same values and sources.
- [~] Not proved: multiplayer client; compaction pixels on a client; a field the player creates after the map loads (the field lookup keeps its negative cache).

## 2026-12-15: the growth hold and the growth credit are switched off (#1198)

- [x] `GrowthBlock` and `GrowthCredit` wrote with a multi-modifier that has no area: `_strokeBucket` changed 0 of 104 points of a 26 cell bucket and returned success. Both effects reported work and did none. By decision R-153 both now ship off (`GrowthBlock.WRITES_ENABLED` and `GrowthCredit.WRITES_ENABLED`, module values, false). No growth state is held, no day is banked and no early step is spent. Banks already in saves are left as they are.
- [x] Tests: new bar `SF-1198-growth_writes_off_test.lua` (18 rows, 8 fail on development); battery `tools/test/mutate_1198_writes_off.py`, 14 of 14 killed; full suite green (14267 passed).
- [~] Not proved: multiplayer; an old save that holds a hold envelope or banks, in game.

## 2026-12-15: two read getters for the machine in use (#1285)

- [x] `SoilFertilityManager:getSprayerView()` and `:getHarvestView()` give a companion mod the state of the sprayer or the combine that the local player drives, as a new plain table or nil. They call the functions the HUD and the panels call, so the values equal Soil's own screens. The 8 % nutrient row filter is now one function, `SoilSprayerInfoPanel.activeNutrientRows`, that the panel's draw and the sprayer view share. No gameplay, no UI, no network change.
- [x] Tests: new bar `SF-1285-machine_views_test.lua`; battery `tools/test/mutate_sf_1285_machine_views.py`, 23 of 23 killed; full suite green.
- [~] Not proved: multiplayer client; a reader in another mod.
## 2026-12-15: catch-up lines for the field event tail, the client field lookup and SoilEnable
- [x] The field batch and update events carry the pass coverage, last product, owner flag and sown crop in a session tail, clamped and symmetric on write and read, with server-only fields kept off the wire (PR #1267).
- [x] A pure client finds the engine Field by farmland id when it paints the soil layers, with no array-index fallback (PR #1270).
- [x] Typing SoilEnable while Soil is already running keeps the live soil data and reloads nothing (issue #1277, PR #1279).

## 2026-12-16: catch-up lines for the drilling, disease and screen fixes

- [x] Drilling advice reads ground as risky from 0.75 on the millimetre moisture scale, with the old 0.5 kept on the old scale (#1249 rule 5, PR #1253).
- [x] The disease wet threshold is 0.7 on the millimetre scale, old 0.75 fallthrough kept, weather fallback unchanged (#1249 rule 3, PR #1254).
- [x] The Admin page keeps the latest action result visible in a fixed strip after the output popup closes, with the rows and scrollbar using the space above it (PR #1292).
- [x] Soil map overlays are reset and deleted when Soil unloads, and the draw hook clears its overlay state (PR #1297).
- [x] A bound crop polygon close to one hectare resolves its mapped area for the field calculation instead of being rejected (PR #1298).
- [x] The minimap layer cycle can reach Off again (PR #1299).
- [x] Disease treatment advice requires a scout result for the field or patch; unscouted reads unknown (PR #1303).
- [x] The welcome dialog shows the active Read the Dirt binding, with a fallback line when unbound (PR #1307).
- [x] Field Info shows a readable localized compaction label in Needs while the Soil Monitor keeps the numeric reading (PR #1308).
- [x] Cab panels sit clear of the stock HUD key help at their default placement (PR #1316).

## 2026-12-17: catch-up lines for the helper-buy, monitor, pH, topography and bale fixes

- [x] A helper that buys its product credits the field once per work pass: a local tank holding the same product is no longer counted again as a secondary when the engine's external fill supplies the pass (PR #1295).
- [x] The Soil Monitor shows field readings only on a real field. Standing on a farmyard or any other owned parcel that is not a field reads "Walk onto a field" with no field number (PR #1300).
- [x] A boom strip keeps a sub-step lime dose on the raster cell it was earned on, so a slow or low rate pass adds up instead of being dropped every frame. A refused strip write holds only the current pass (PR #1301).
- [x] The delivered topography block is kept through a save made while Soil is disabled, and a block that does not fit is replaced once Soil rebuilds its grid (PR #1311).
- [x] A pending bale record generation is saved with its career marker while Soil is off, and enabling Soil again reconnects the saved records to the bales already in the world by their exact id (PR #1312).

## 2026-12-17: zone cells ride in the StateLedger block as one string per field (#1275)

- [x] A field's zone cells are written to the StateLedger block as one string (`zonePacked`, with a count and a format number) instead of one entry per cell. On a fixture of 8,000 cells the block writes 725 elements where the old shape wrote 80,685. The old `zoneData` shape is still read for good, so a save from any earlier build loads as it always did.
- [x] A string that cannot be trusted (a wrong count, a cut, a value that is not a finite number, a repeated key, an unknown format) is logged and that field's cells are read from soilData.xml, not from the field averages. A cell key the string cannot carry keeps the old shape for that field.
- [x] Tests: 76 new rows in `stateledger_roundtrip_test.lua`, the new bar `SF-1275-zone_fallback_manager_test.lua` (15 rows) and the new bar `SF-1275-zone_ledger_path_test.lua` (11 rows, started from the real bridge, `_prePopulateZoneData` and `loadSoilData` through a model of the ledger XML); battery `tools/test/mutate_1275_zone_packed.py`, 21 of 21 killed.
- [~] Not proved: save and load times in game (the element count is measured, the time is not); one string of this size in a single XML attribute in the engine; multiplayer. Still open on #1275: the topography block, which is its own fix after an in-game check.

## 2026-12-16: every fill type in the fertilizer categories gets a spray type

- [x] A fill type that another mod adds to the FERTILIZER or LIQUIDFERTILIZER category now spreads or sprays on vehicles with a fertilizer slot, with its effect, without Soil listing it by name. The name lists stay as the floor. Manure, digestate and lime are never injected.
- [x] A type added to a category after load reaches the vehicles already loaded.
- [x] Bar `SF-spraytype_category_test.lua`: 24 rows, 5 fail on development. Battery: 14 of 14 killed. Suite 14887 passed, 0 failed.
- [~] Not proved: in game (A/B queued), multiplayer.

## 2026-12-17: sfSprayerDebug console command

- [x] `sfSprayerDebug` is registered as an engine console command (it was only a global Lua function the console could not run). It prints the active spray type and fill type names, each spray type's working width, each work area's width, and the swath width and path Soil uses for its footprint.
- [x] Fill type lists print as the engine stores them (array of names), and also as index arrays and index sets.
- [~] Not proved: in game on a sprayer with spray types (the one run had none).

## 2026-12-18: the narrow-tool N/P/K dot keeps a dose below one raw step

- [x] The narrow-tool dot of `applyFertilizer` (a tool with no boom line) wrote nitrogen, phosphorus and potassium through `addPaintStrip`, which floors to whole raw steps (0.394 on a 0 to 100 layer) and wrote nothing for a dot below one step, call after call. Each of the three now goes through the field bank organic matter already uses (`_addStripBanked`: `_nMapBank`, `_pMapBank`, `_kMapBank`, never saved because the remainder is below one step), so the remainder joins the next dot and the map shows the dose.
- [x] Bar `SF-MAINT71-npk_dot_bank_test.lua`: 32 rows, 12 fail on development (an empty map after 40 sub-step dots, where 12 steps are due). Nine mutants, all killed. The DOT rows of `SF-2m-nutrient_whole_pixel_dose_entry_test.lua` now expect no dot write over a slow pass, with each bank holding its dose.
- [~] Not proved: in game with a tool that has no boom line. Not changed: the pH dot fallback write (reached only when `_applyPHFootprint` is absent) and the boom strip writes.

## 2026-12-18: lime from a narrow tool moves the field's pH

- [x] The narrow-tool pH dot of `applyFertilizer` wrote this tick's field-average dose as a point delta on one grain cell. A point delta below one raw step (0.0098 pH) is dropped and was never banked, and one tick is about 1/1,800 of a step on 1 ha, so the dot never wrote. The pH scalar is not changed there (the map owns it and the scalar is re-derived from the report), so lime from a narrow tool did nothing to the reported pH while N, P, K and OM still moved. The dot now goes through the field-scope writer `_phApplyField` (cause `application`): the part below one raw step is banked per cause and kind (saved, as for rain, burn and scorch), the rest is applied across the parcel, and the scalar is republished. `isTrueLime` still rides on the request.
- [x] Bar `SF-MAINT66-narrow_tool_ph_dot_test.lua`: 24 rows, 16 fail on development ("the map is asked to add 0 raw steps over the parcel (12 due)"). Six mutants, all killed. `SF-79-is_true_lime_test.lua` and `sf_application_dot_delta_test.lua` now expect the field-scope request. The 23 test files that reach the pH writer or the dot pass, 1,188 assertions.
- [~] Not proved: in game with a tool that has no boom line. A field-average dose is applied evenly across the parcel, so a narrow tool leaves no local pH pattern on the map; a local dose from the tool's width and travel is not built.

## 2026-12-18: the pH field report is the whole-parcel mean (#1304)

- [x] The derived pH field report (`_ensurePHReport`) was the mean over the pixels the polygon read returned. At a native boundary that read can return fewer cells than the confirmed crop area represents, so a partial read inflated the field value. The report is now the whole-parcel mean: the written pixels plus the pixels the read did not return, counted at the frozen seed value, over the larger of the confirmed crop area in pixels and the written pixels. It is UNAVAILABLE when pixels are missing and no seed exists (`FROZEN_SEED_REQUIRED_BUT_MISSING`), the cached report is refreshed when the area, the grain or the seed changes, and the scalar is republished only from a CURRENT report. The SF-79 brief's 3.B text and the comment on `_ensurePHReport` now say the same.
- [x] Bar `SOIL-PH-report-field-area-weighting_test.lua` (110 rows) fails on development's source (15 rows before it errors); four one-line mutants killed; the report and writer tests pass on the merge with the narrow-tool change, 16 files and 837 assertions.
- [~] Not proved: in game at the current development; clients in multiplayer were not traced.

## 2026-12-18: the narrow-tool dot defers for as long as a boom pass is open

- [x] The narrow-tool dot (N, P, K, OM and pH, one guard for all five) skipped only when a boom paint had happened under 500 ms ago, while a boom pass stays open for `PositionalPH.PASS_GAP_MS` (1000 ms; the pass writers end it only when the gap is strictly greater). A boom tick 500 to 1000 ms after the last one was written by the open pass and again by the dot, so one tick's dose counted twice. The dot now defers while `now - last boom paint <= PASS_GAP_MS`, the comparison the pass writers use. A tool with no boom line never paints a strip and is unaffected.
- [x] Bar `SF-MAINT-dot_defer_pass_gap_test.lua`: 20 rows, 4 fail on development (at 700 ms and at exactly 1000 ms the dot writes N, P, K, OM and pH that the open pass also writes). Three mutants killed: an exclusive comparison, a gate twice as long, the fixed 500 ms. Rows F3 and F7 to F9 of `sf_application_dot_delta_test.lua` now pin the boundary. The 27 test files that touch the dot, the guard or the boom paint pass, 1,256 assertions.
- [~] Not proved: in game with a boom sprayer that pauses for a few hundred milliseconds. The dose that was counted twice was one tick's.

## 2026-12-19: a tedder pass over bare ground no longer reads every cell (#1322)

- [x] A lowered, running tedder asks the engine for a pickup of each of its input types on every work area on every frame, over bare ground as over a windrow. The ground-condition observer read the occupancy of every cell the pickup could reach, three types before and three after, to learn that nothing was there: on a Poettinger HIT 16.18 T about 3,500 density reads and 10 to 17 ms of main-thread time per frame (measured in game). The frame rate fell with no GPU load to match, which is what the reporter saw.
- [x] A pickup now reads once whether any of its type lies in reach. Only a non-empty answer takes the full per-cell read, so a windrow under the tedder is handled as before. An envelope over the read cap or off the map keeps its old answer.
- [x] Bar `SF-1322-tedder_bare_pickup_spec_test.lua`: 28 rows, 9 fail on development and 3 do not run there (reads per pickup over bare ground, the cell counter, the pass after the grass is gone, the probe geometry, the envelope count). Fifteen mutants, all killed.
- [~] Not proved: multiplayer, a GPU-bound machine, the SAMASZ tedder, and projection of the moved condition in game (the test save's settlement barrier was incomplete in every pass, on development and on the fix alike).

## 2026-12-21: the cached band shapes follow the bands (#1346 item 1)

- [x] The hull of a moisture band was built the first time its key was used and never again, so after a daily refresh the rain leach and the harvest removal of a band were still written on the first day's ground. A refresh, a purchase and a sale now drop the cached hulls, and each is built again from the current band.
- [x] An amount waiting under a band key (less than one map step) stays under that key while the key exists. When the key goes (fewer bands, one band, or a sold field) it moves to the uniform field queue.
- [~] Later, as their own changes (#1346 items 2 and 3): the spread refresh after a load, a time budget for the batch.

## 2026-12-20: windrower, mower and baler over a windrow read fewer cells (#1322)

- [x] After #1342, a pickup over real material still read every type on every cell, before and after: up to six density reads a cell. The observer now reads once per other windrow type over the same probe rectangle. A type that is absent there is zero on every cell and is not read. A pickup skips the after-read of a cell that was empty before. A drop reads the types present plus the dropped type after.
- [x] Bar `SF-1322-windrow_reads_spec_test.lua`: 20 rows, fails on the #1342 head (reads over a windrow, reads per pass, the type probe). Random-scene rows prove every cell's recorded before and after levels equal the full read. Mutation battery `mutate_sf1322_windrow_reads.py`: 15 mutants.
- [~] Not proved: multiplayer, other mower and baler models, the windrower is near the 0.5 ms bar (single runs).

## 2026-12-19: the midnight moisture band refresh no longer runs in one frame (perf, #1276)

- [x] The refresh read every field in the day-rollover frame, owned or not (240.8 ms on the USMB map, measured in the proposal). It now runs for each active field just before that field's daily pass, and a bought field is refreshed at once. One field takes at most 100 grid points, so one field costs a bounded number of moisture reads.
- [x] Contract and unowned fields are no longer refreshed: a combine harvest on one takes the uniform (one band) removal, which is a change from today. A sold field's bands are dropped.
- [~] Later, as their own changes: the spread refresh after a load, the cached band shapes, a time budget for the batch.

## 2026-12-19: a late day's soil batch no longer drains in one frame (perf)

- [x] A new day that arrived while the day before was still being processed finished the old batch in one frame (30 to 46 ms for 91 fields, 159 ms at ten repeats each, measured in game). The old batch now finishes by a clock budget a frame (2 ms), and the new day waits behind it and starts when it is done. Every field gets the same passes in the same order, so the soil ends in the same state.
- [x] A normal day's batch frame is now bounded by a 1 ms clock budget, not by 25 fields whatever they cost (a field standing in for ten skipped days costs ten passes).
- [x] A save finishes the days that are waiting first, so none is lost.
- [~] The one-frame cost of the daily update itself (17.7 ms at midnight) is the moisture band refresh; it is moved by its own change (#1276). After it, 1.8 ms remains and is not spread.

## 2026-12-19: the growth step no longer reads every capture region in one frame

- [x] `ZoneYield:onFinishedGrowthPeriod` read the standing fruit of every plan region of every farmland in one frame (267 to 321 ms at the growth step on a save with 91 owned farmlands, 237,912 regions at a 2 m grain). The step now keeps only the plan checks; the read runs a slice per manager update by the engine clock (1 ms, at most 512 regions) and queues the same job as before. A new growth step drops a read in progress; a new plan under a read cancels it and the farmland is wanted again, as for a running write job.
- [x] Bar `SF-perf-zy_capture_slices_test.lua` fails on development's source (rows, and the groups that need the new entry raise); mutation battery `mutate_zy_capture_slices.py`, 27 mutants killed. The receipts, the captured generation and the captured layer equal development's by digest in the bar (five scenarios, four slice sizes) and in game (four growth steps, 35 receipts, 237,912 cells).
- [x] The step marks the receipts of every listed farmland PENDING at once and drops its older queued job, so a harvest between the step and the read takes the field average as on development; a receipt the read does not observe gets its old status back.
- [~] Not proved: multiplayer, a 16x map.

## 2026-12-19: the fungicide catalog says what real products do (#1261)

- [x] Lucerne verticillium wilt and ergot take control 0 from every foliar product (ergot has its own category, it shared the head blight one). Head blight takes the sourced rates only: prothioconazole .48, tebuconazole .40, propiconazole and flusilazole .32, strobilurins and every unsourced product 0. `DISEASE_CATEGORY_DEFAULT` is read before the global 0.25 by `effectiveness()` and `recommend()`.
- [x] `recommend()` keeps `best` and gains `noControl` when the best rate is under `MIN_EFFECTIVE`; the scout dialog, the scout report, the `SoilFungicides` command and the scout hotkey message say "No product controls this: rotate". A hybrid strain is never flagged.
- [x] A pass at control 0 grants no protection window, on the menu path and on the spray path (a tank mix at 0 too).
- [~] Not changed, by decision: plain FUNGICIDE stays an abstraction; boscalid on late blight stays (no source); Pro Staff still reads `best` (own issue); the spray-path window is still a flat length for a product with control (only the zero case changed).
