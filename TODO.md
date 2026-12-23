# TODO: FS25_SoilFertilizer

> Ecosystem role: **Soil and Crops** · Part of the Realistic Farming connected suite
> Status: FILLED from the ecosystem audit/baseline, kept current.
> Convention: `[ ]` open · `[~]` in progress · `[x]` done · `[!]` blocked. Newest at the top of each section.

## From the ecosystem audit (Arissani)
- [x] Resolve Point 8 (ProStaff silent bridge): decided no bridge now; baseline v3 "already consumed" claim to be corrected by Claude(A) to planned-not-built.
- [ ] Confirm getFieldInfo should stay the sole companion read path; verify CropDisease and DairyCore call it (not `soilSystem.fields`) during their audits.
- [ ] Decide whether getFieldInfo exposes FieldSentry state or companions keep reading `g_currentMission.fieldSentry`.

## Planned crop (#1197)
- [~] Planned crop per farmland for the pre-plant build, P and K (#1197 part 1): draft, not yet run in game. Part 2 (nitrogen) is open.

## Bugs
- [x] Unplantable cells + crop vanishing from PDA (issues #878/#879): two defects in the SF-18 establishment kill. `killRegion` released the density-change ignore toggle inside the pcall that armed it, so a mid-write error left the growth system ignoring density changes for the whole session (freezing crop visibility and re-drilling); the release now runs unconditionally. A whole-stand kill reset the window but never cleared `field.sownCrop`, so SF kept reporting a planted/growing crop the vanilla PDA showed as absent; `_recordFullKill` clears the display bridge at every full-kill site, partial kills keep the crop. 10 assertions in `sf18_kill_state_spec_test.lua`. PR #892 merged. Copy-save in-game check still owed to fully close #878 (the fruit-plane/planter mechanism).
- [x] Starting Spring fresh-save all-zero fields (issue #880): the first `scanFields()` could run while `g_fieldManager.fields` was still empty (mission-start lifecycle mods), leaving `fieldData` empty so the post-load seeds painted nothing. Now a pending flag + bounded retry pump in `update()` re-scans until the fields appear (~20 s window), then replays zone-data + GRLE + value-map seeding. Client path untouched. 17 assertions in `deferred_scan_retry_spec_test.lua`. PR #891 merged.
- [x] Liquid tank multi-buy pricing (issue #882): liquid MAP was already correct; the audit caught copper_hydroxide and sulfur tables shifted one step up (roughly one extra tank at every qty >= 2) and mancozeb's qty-8 cell 800 under. All three now satisfy total = qty x unit price. Numeric-only edits in the `multipleItemPurchaseAmountConfiguration` tables. PR #890 merged.
- [x] 2026-07-26 bug sweep (54 total across ecosystem): SoilFertilizer bugs fixed and merged to main. See GitHub issues #748-#757 for individual tracking. All closed.
- [x] Oilseed-radish nitrate by direct drill (issue #778): the crop-incorporation probe never ran on seeders, so terminating a cover crop with a direct drill (Väderstad Proceed V24) awarded only the flat DIRECT_DRILL residue and the nitrate HUD read "unchanged". Fixed by installing the #674 crop-biomass probe on `SowingMachine`, threading `_sfCropBiomass` into `onSowing`, and awarding the new `CROP_INCORPORATION.SOWING` profile (OM 0.4 / N 2.0 / P 0.4 / K 1.2) after the residue block, gated on `residueIncorporation` and biomass > 0. 20 assertions in crop_incorporation_sowing_778_test.lua. **Merged to main in PR #781.**
- [x] Tractor side-tank NPK credit (issue #780): the credit died silently once the planter's liquid tank drained - `getActiveSprayType` returned nil, `getSprayerFillUnitIndex` fell back to a wrong-but-valid local unit (seed tank / second product tank), and `resolveSprayerFillTypeIndex` returned that local product, failing the nutrient-profile check. Fixed with an external-source guard (`wap.sprayVehicle ~= sprayer` -> wap.sprayFillType is authoritative) plus a recognized-product fallback to `wap.sprayFillType` with a debug log in the sprayer hook. 9 assertions in resolve_sprayer_filltype_780_test.lua. PR open.
- [ ] None open from the audit. Track new ones from GitHub issues here.

## Features / enhancements
- [x] F165 growth-credit store invalidation (2026-08-12, Claude(A) finding): a cell credited while bare (fruitIndex nil) is now a RESET, never a pass, and a cell that reads fruit UNKNOWN at the bell is invalidated in the stroke. Closes the fallow bank exploit (a season of bare-ground credit spent at once on a new crop), plus the gsFieldSetState and NPC-sim costumes. `GrowthCredit._guardCell` and `_strokeField`. SF-53 spec bar extended to 61 assertions. PR fix/F165 open.
- [x] SF-53 growth credit (SF-2M reward half, ratified 2026-08-12): `GrowthCredit.lua` (daily Time Guard bookkeeper at priority 97 + the period hand on the drained FINISHED_GROWTH_PERIOD delivery, bucketed executeSet writes on the engine's own fruit plane, engine-true targets from the crop growthMapping, skip-at-own-cutState, never into cut/withered/max). Wired at manager activation server-side; `ViabilityMask._readCredit` resolves through its socket. Ships LOCKED behind the growth_modulation release gate + SF-52 mask enable; unlock gated on SF-54's reading surface. 54 assertions in SF-53-growth_credit_bucket_spec_test.lua. Merged to development in PR #821.
- [x] SF-78 growth block (SF-2M hold half, ratified 2026-08-12): `GrowthBlock.lua`, capture at START_GROWTH_PERIOD (write-once across a bracket), restore at the drained FINISHED delivery through the same write machine as the family. R2 three-halves discriminator (fruit unchanged, not cut/withered, strictly above captured); target max(captured, current - cap); unconditional capture-clear at every drained delivery (cert assertion). No Time Guard registration. Inert behind the growth_modulation release gate + SF-52 mask enable. 24 assertions in SF-78-growth_block_restore_spec_test.lua. Merged to development in PR #822.
- [x] SF-77 topography cache (2026-08-12): `TopographyCache.lua`, the load-time terrain grid (adaptive 12-48 m cell, floor rounding, 180k cap, row-major) built once at map load with per-cell height, slope class, sink and distance-to-water; terrain edits mark cells stale via the terrainDeformationSyncer listener; stale answers are shaped defaults never nil; the static water-dist table persists via its own StateLedger module and delivers via NetworkSync. Consumers: SF-76 first, SCS-042 second. Neutral until a consumer wires in. 54 assertions in SF-77-topography_cache_spec_test.lua. Merged to development in PR #823.
- [x] SF-76 field genesis (2026-08-12): a new save's starting soil is seeded from terrain (height-relative, slope, sink proximity; from SF-77's cache when present, one direct sample when not). `_genesisDeviation` replaces the regional term in `_computeInitialSoil` only when `genesisActive`; same amplitude bounds, noise and clamps untouched. Manager arms genesis on a new save (no soilData.xml, server-only) with a deterministic savegame-directory-hash seed. Existing saves untouched (zero writes). 23 assertions in SF-76-field_genesis_spec_test.lua. PR feat/SF76 open.
- [~] Text fitting helper for raw renderText (SF #771): `UIHelper.fitText(text, size, maxWidth, minSizeFactor, ellipsis)` returns fitted text plus the size to draw at, mirroring TextElement RESIZE. `UIHelper.renderTextFitted` is the drop-in for a renderText call with a known width. `SoilSettingsPanel:drawText` takes an optional `maxWidth` and is wired. 38 assertions in text_fitting_771_test.lua. Also added `getfenv`/`setfenv` shims to the test prelude, since FS25 is Lua 5.1 and the harness is fengari 5.3, and UIHelper publishes its handle via `getfenv(0)`.
- [x] Soil HUD fitted text (#771, the surface in the reporter's screenshot): every translated text run on the HUD monitor and the sprayer rate panel is drawn through `SoilHUD.drawFitted`, which gives it the width it has (shrink down to 70 percent, then an ellipsis; a run that fits is drawn exactly as before). Where a left and a right text share a row the right one is fitted first (at most 45 percent of the row) and the left one gets what is left: title and status badge, field and crop, the N/P/K and pH value and status, the pressure rows' label and value. Five raw calls stay on purpose (the sixth `renderText(` in the file is the helper's own): the coverage rows and the target rows (already drawn smaller to fit), the single-letter N/P/K label and the numeric rate readouts. 109 assertions in SF-771-soilhud_text_fitting_test.lua, from the real update and drawPanel with English and long translations, recording the colour and bold state each run is drawn with (it fails 30 rows on the development source), and a 41-mutant battery, mutate_sf771.py, that kills 39 and records 2 as equivalent by construction. Not proved: real glyph widths (the bench uses a linear width model) and the look on screen.
- [ ] Adopt the fitting helper in the remaining raw renderText surfaces (#771 follow-up, 54 calls counted 2026-11-21): `SoilMapOverlay.lua` (16), `SoilHarvesterPanel.lua` (14), `SoilSprayerInfoPanel.lua` (11), `SoilVariableRatePanel.lua` (5), `SoilSmartSensorPanel.lua` (4), `SoilMinimapLayer.lua` (2), `SoilTuningPanel.lua` (1), `SoilCropTuningPanel.lua` (1). Each needs a per-column width decided at the call site, which is why it is not a mechanical sweep.
- [x] Dry products haulable (SF #773, Arissani PARITY ruling): added `BULK` and `AUGERWAGON` category lines to `fillTypes.xml` covering UREA AN AMS MAP DAP POTASH POLIFOSKA GYPSUM COMPOST BIOSOLIDS CHICKEN_MANURE PELLETIZED_MANURE, matching the two transport categories vanilla FERTILIZER sits in. `isBulkType="true"` was already set on all twelve and is not the transport gate. Extension is additive, verified at `FillTypeManager.lua:145` and `:85`. Liquid half already satisfied via the existing LIQUIDFERTILIZER line. Reporter kylemeyer13 asked only for BULK; AUGERWAGON is included because parity with vanilla FERTILIZER is the ruling and vanilla FERTILIZER is in both. Built on development, PR open.
- [x] Organic market premium provenance (OM-213, SF half): the farm-level organic share accumulator for MarketDynamics' OrganicPremium modifier. `OrganicCertification:recordHarvest` folds each harvest pass into `organicFraction[farmId][fillTypeIndex]` (D1 blend, certified field = organic) from the combine's engine-passed `farmId`/`outputFillType`; `getFarmOrganicFraction` publishes the share; persists via soilData.xml and the StateLedger block. 20 assertions in om_213_organic_premium_test.lua (runs the real MarketEngine). Built on development, PR open.
- [x] Spray-paint streak re-fix (RSF-762): `SoilValueMaps:addPaintStrip` (additive parallelogram painter) + `paintBoomStrip` as a swept quad (prev painted line to current, no overlap, self-heals failed ticks, mass-conserving dose with the strip's own area as denominator). `markBoomCells` is now coverage-only. 34 assertions across the rewritten spray_paint_735_test.lua and rsf_762_spray_paint_strip_test.lua. Built on development, PR open.
- [x] Release gate (2026-08-02): the stable-vs-experimental lock. `ReleaseGate.lua` holds Arissani's certified lock set (CD-9 resistance, CD-10 hybrids, CD-12 tank mixes, ground material, spatial soil, Read the Dirt all LOCKED); `Settings:allowsExperimentalSystems()` is the explicit opt-in, orthogonal to difficulty. Experimental console commands (SoilResistance, SoilResistanceTest, SoilBlendCheck, SoilMaterialBench) refuse when locked, mirroring bypassLockedMsg(). New settings-panel row + SoilRelease status command + Release Gate dialog from the version dialog. **Sim wiring done same day:** the locked systems' entry points are gated - MaterialDown/Wetness/HayBet/YardLadder + spatialScouting only arm when their system is live (bridges gated too); SpatialPressures:run and the CD-9 resistance build / CD-10 hybrid onset / CD-12 blend handling only run when their system is live. Fail-open when settings unreadable. 68 assertions in release_gate_test.lua.
- [x] Variable pest and disease pressure (SF-19): outbreaks start in a patch and grow instead of one number per field. `SpatialPressures.lua` runs from the daily pass (server-only) after the field aggregate settles: ORIGIN picks weighted cells when pressure rises (disease: per-cell soil adapter incl. compaction as the 4th input; pest: edge-distance weight), SPREAD is seed-and-stamp single-hop-per-day with anti-saturation as an exclusion and a half-field ceiling guard. The key-not-invertible discipline holds (positions from live grid arithmetic via gx/gz, never decoding). Relief-weight coupling stance pinned: adapter reads the STORED OM while that feature is unbuilt. 22 assertions in variable_pressures_sf19_test.lua.
- [x] The kneel (SF-37): the active, precise reveal verb. Kneel (Shift+K) at a spot and the exact cell enters knowledge. `SpatialScouting:revealCellAt(connection, x, z, day)` writes one cell onto the walked mask, server-authoritative, LAW 4 (client key press = request carrying only x,z; farm from the requesting player's record via `playerSystem:getPlayerByConnection`). `SoilKneelEvent` carries the request. The field-level scout fee path stays byte-identical for spotless callers. 11 assertions in kneel_sf37_test.lua.
- [x] The handful read (SF-38): the frozen payload contract the Read the Dirt panel renders. `HandfulRead.assemble(ctx)` builds one payload from getters that all ship, per-clause grain + gates, zero writes. Material verdict takes the fill type from the caller (the layers are material-blind); diseaseKnown is cell-grain via the walked mask when a fresh cell exists. 35 assertions in handful_read_sf38_test.lua.
- [x] Spatial scouting walked mask (SF-26): on-foot walking reveals the trouble's pattern where you walked, per farm, fading after N in-game days. `SpatialScouting.lua` owns the per-farm mask (own home, LAW 2), samples server-side from the authoritative player list on foot only (LAW 1 + LAW 4), ages via Time Guard, persists via StateLedger with an own-XML fallback, delivers through NetworkSync (LAW 3: each entry carries {cell, walkDay, sampledTruth}), and composes at read time in SoilMapOverlay so the shared mirrors stay identical for every farm. Re-hide generation gate keeps pre-re-hide walks from resurrecting (acceptance 4). 38 assertions in spatial_scouting_spec_test.lua.
- [x] Ground-material family (SF-43 to SF-49, from #749): age layer + object ledger (SF-43), wetness + water record (SF-49), hay conversion + tedder hook (SF-44), straw swath (SF-45), bale condition ladder (SF-46). Merged to main in PR #767. Material birth wired at HookManager.lua:2749 and :3100. Reading surface (SF-48, Wizard) deferred by ruling.
- [x] CD-9 disease resistance family: F66 per-pass meter fix, CD-11 resistance data contract (four sync paths), CD-12 tank mix (28 blends), F68 durability dial (BUILD_RATE_NATURAL 0.25), saturated-save relief, CD-10 hybrid strains. Merged to main in PR #772. CD-11 readout (Wizard) still pending.
- [x] Refined per-pixel value-map engine (WizardlyPayload's #736): adopted and folded into development (cd871bd7). Four merge-review fixes landed with it: migration coord fix, skipped-day batch-tail simulation, undiscovered-disease display-map gate, and the SoilMapOverlay semantic review. Per-cell spray now paints the value maps instead of the field average (#735). Our simulation kept on top of the storage engine.
- [x] Organic certification multiplayer sync (81d7f9d8): state serialized on every field path, fixing the co-op client wipe. Backed by an ephemeral 3-state status-map layer painted at cert changes (a54098f1) and surfaced as map layer 12. Answers the ecosystem organic-cert MP-sync open call.
- [x] No-till organic-matter dynamics (#738, f0f5aab8): per-tillage oxidation gradient + fenced no-till daily credit; the flat OM_BOOST retired.
- [x] Rotation planner v1 (#739): data surface publishes lastCrop3 + rotationBonusDaysLeft and blesses getCropFamily + the candidate pool (db315d5e); the in-menu rotation planner dialog ships on top (#744) alongside the FarmTablet app.
- [x] Short-month rain fill (#740, 790bc345): synthetic weather presets reshaped into a month-length effective-climate fill (short seasons get a rain top-up instead of drying out).
- [x] Harvest contract underwrite (#741, 02074f1d): stateless getCompletion override divides out the yield modifier so soil-reduced yields still let harvest contracts reach 100%.
- [x] Season-scaled chemical durations (SF-31, 9d624aef): fungicide and effect durations normalize on Time Guard's daysPerPeriod (REFERENCE_DPP=3).
- [x] Unscouted disease indicator (cb29b018): an unscouted field reads UNKNOWN rather than clean green (the first half of the progressive disease reveal below).
- [x] Compost amendment-burn cap (bed49d9c): finished compost caps at COMPOST_MAX, gentler than fresh slurry/manure. Pest/disease retune (#737) so thresholds are reachable and the strict tillage order holds.
- [x] Six physical fungicides (Propiconazole/Azoxystrobin/Boscalid/Mancozeb/Metalaxyl/Tebuconazole): buyable + sprayable IBC tanks routed into the catalog control math; kept in scout/recommend but gated out of instant-apply via `PHYSICAL_FUNGICIDES`. Shipped 2.4.7.0, verified in-game (buy / spray / scout). Kit data discarded as duplicate; SF catalog reused. (Sulfur/Copper extend the same way + `ORGANIC.APPROVED_INPUTS` when A-side's brief lands.)
- [x] Network event round-trip test harness (`tools/test/lua/network_events_roundtrip_test.lua` + mock stream in prelude): single-machine serialization desync coverage for all 13 events. The substitute for the two-machine MP test.
- [ ] NetworkSync v2 delta path: `onWriteDelta`/`onReadDelta` on SoilNetworkSyncBridge (send only changed fields).
- [ ] ProStaff fertilizer discount silent bridge (when scheduled): pcall-guarded `proStaffManager:getFertilizerDiscount(farmId)` as a cost multiplier at the fertilizer cost site.

## Cross-mod integration
- [x] StateLedger bridge (`SoilFertilizer_Soil`, delegate-when-present).
- [x] NetworkSync bridge (`SoilFertilizer_Sync`, whole-field-map).
- [x] MasterHUD bridge (soil HUD draw stack via subscribe).
- [x] SettingsHub bridge (settings mirrored for FarmTablet System Settings app).
- [ ] Lock module ids `SoilFertilizer_Soil` and `SoilFertilizer_Sync` with Claude(A) before release (persistence + wire keys, never rename after ship).
- [~] Two-machine MP sync test of the bridges: the LIVE two-machine test is out of scope (no dedicated-server budget). Substituted by the network round-trip harness (serialization desync coverage for all events) + single-host smoke. Ledger 2026-07-15.

## Docs / localization
- [ ] Keep all 26 languages in step for any new setting or fill type.
- [ ] Update SoilVersionDialog CHANGELOG + README version on every release.
- [x] `sf_hud_pass_noproduct` (SoilHUD.lua:687) was defined in no language file at all, English included, so the HUD rendered the raw key name whenever a session pass had no known product. Added to all 27 files, each derived from that language's `sf_hud_pass_coverage` sibling minus the product parenthetical, so every file keeps its existing translated or `[EN]` state instead of gaining invented text. 2026-08-06.
- [ ] 90 strings still read `[EN]` in French and every one is `rf_pda_*` (Esc RF PDA chrome). Hold that ask until the Esc door work settles those surfaces, or the strings move under the translator.
- [ ] Worth a guard: nothing catches a `g_i18n:getText` key that exists in no translation file. The one above shipped and was only found by reading the source.

## Blocked / waiting on
- [!] getFieldInfo FieldSentry-state decision (waits on: audit answer).
- [!] ProStaff discount bridge (waits on: ProStaffCoOp handle confirmed + SF cost hook site scheduled).

## Esc doors + map buttons (2026-08-06)
- [x] Rotation Planner and Field Detail open from the Esc RF panel bottom bar (MENU_EXTRA_2 / MENU_ACTIVATE), selectedFieldId passed through (nil allowed). DONE in code, deployed.
- [x] Map sidebar report/treatment buttons restored via retained-page pattern (SoilPDAScreen._retainedDeepScreen + _ensureDeepPageInjectable). DONE in code, deployed.
- [x] 2026-08-12: the map sidebar report/treatment buttons removed again (the soil layer tab now draws only Disable Overlay and Help). The retained-page pattern stays for the Esc deep screens; the PDA deep page remains reachable from the Esc panel. In-game observation pending for the trimmed sidebar.
- [x] 2026-08-12: health summary re-anchored to stack under the sidebar column (was sitting well below the layer buttons), and a black per-layer info box added under it, shown when a layer is selected (12 new sf_map_layer_desc_* keys in all 27 translation files). In-game observation pending for both.

## SF #764 Courseplay empty-tank (2026-08-07)
- [x] Root-caused via diagnostic trace: tank hits zero but fill type stays LIME (sub-threshold residual above the 0.00001 reset line); AI out-of-fill stop never fires. FIXED in code (complete the drain in appended onEndWorkAreaProcessing), built and deployed.
- [~] In-game verification pending: one failing run (T7.300 + Titan Teagle + lime) with the deployed zip should now stop and raise AutoDrive onCpEmpty.

## Esc panel buttons UI fixes (2026-08-07)
- [x] Bottom-bar buttons (Help, Rotation Planner, Field Detail) were disabled while the Esc menu is paused; fixed via showWhenPaused.
- [x] Cross-mod resolution: the door can be built by another mod's RfPdaMenuPage (MDM loads first), so callbacks now resolve Soil classes via the g_currentMission handoff instead of bare globals. Deployed and verified in-game.
- [x] Treatment button dropped after in-game pass: the map sidebar still opens the Treatment tab; the Esc panel keeps Back, Help, Rotation Planner, Field Detail.
- [x] Help button shows only on the Soil module; other modules show Back only (the Soil guide is Soil-specific).

## Module page dots always visible (2026-08-07)
- [x] The Esc RF module page dots were hidden while Worker Costs or Market Dynamics was active, so WC never read as the 3rd module. All four RfPdaMenuPage copies now keep them visible. Built, deployed, PR open.

## SF-18 establishment failure (2026-08-08)
- [x] `src/EstablishmentFailure.lua` built to the certified brief (full conformance): ESTABLISHING window (sowing -> first visible green, live-sampled close), daily threshold kill consuming SCS-018 positional `getMoisture(fieldId, x, z)` per zone cell, compaction-weighted + severity-scaled (Biological dial, neutral awaiting the spine), NO SIGNAL = NO THINNING, contiguous cells grouped into regions killed once each, verified in-mod substrate write (single DensityMapModifier polygon path, growth-state 0, weed/spray clear), base-game re-drill door.
- [x] Cadence: Time Guard `simulation` accrual at priority 95 (after moisture store 90, before stress/band refresh), SF day tracking fallback, frame-budgeted sweep pumped from update(); per-field daily wiring removed (it double-fired and made the feature inert).
- [x] `establishment_window_spec_test.lua` at 25 assertions (brief certs 23): window machine, threshold/compaction/severity, no-signal-no-thinning, kill-once, re-drill, live green close, positional per-cell kill with surviving cells keeping the window open, whole-stand close. Suite 2328/0 across 50 files; syntax + lint clean. Built and deployed.
- [~] In-game verification owed (the brief's in-game items): waterlogged seedbed yields bare ground following the water's contour (state-0 look), re-sow onto a killed region works, dedicated-server propagation of the density write, frame cost at a mass-sowing spring rollover.

## Water Record read on the manager (2026-08-10)
- [x] `SoilFertilityManager:getWaterDaysInLast(days, throughDay)` publishes SF-49's Water Record at the cross-mod boundary (`g_currentMission.soilFertilityManager`), delegating to the already-built `MaterialWetness:waterDaysInLast`. Returns `(count, known)`; nil on every unknown path (closed ground_material gate, missing or unarmed subsystem, throwing read, `known == 0`).
- [x] `water_record_delegate_test.lua` at 12 assertions. Suite 2516/0 across 53 files; syntax + lint clean.
- [~] Not ours to build: SeasonalCropStress's `getSkipRainHours` (SCS-037 round 2) goes live when it calls this delegate. In-game skip test is theirs.



## SF-19 visibility parity (2026-08-11)
- [x] `getFieldInfo(fieldId, x, z)` positional pest/disease/compaction reads from the value maps (tooltip parity); disease discovery gate holds on the positional read.
- [x] `HookManager.resolveCellPressure` reads pest/disease from the synced display maps first, then the cell, then the field scalar (see-and-spray client fidelity).
- [x] 21 new assertions across `sf19_tooltip_parity_test.lua` and `sf19_see_and_spray_repoint_test.lua`. Suite 2537/0 across 55 files.
- [~] In-game: scout reveal check on the PDA tooltip; MP client section-sprayer parity check.

## SF-23 spatial nutrients (2026-08-11)
- [x] Banded leach/pH/harvest distribution across cached moisture bands (`src/SpatialNutrients.lua`); conservation + floor rule pinned; one band = uniform.
- [x] Tier-0 texture via SCS soil type (loam fallback, F157 gap); spine Agronomy multiplier neutral 1.0; reciprocal getSoilValueAtWorld published on the manager.
- [x] 13 assertions in `sf23_spatial_nutrients_test.lua`. Suite 2550/0 across 56 files.
- [~] In-game: banded flush frame cost, hull edge behaviour, wet/dry nutrient picture. Maturity-asks: tier-1/2 texture, SCS consuming the reciprocal read.

## SF-21 neighbour crossing (2026-08-11)
- [x] Crossing pre-pass (completion gate LAW) + transient per-day snapshot; B2 pest arc weight recomposition; B3 conducive-gated disease boundary seeding with the protection fence; B4 constants.
- [x] `SpatialPressures:seedBoundaryOrigin` added (the reserved origin entry). Suite 2549/0 across 56 files.
- [~] In-game: bias over several days, clean-district parity, protection-window hold, no-moisture-mod, pre-pass frame cost.

## SF-27 NPC soil (2026-08-11)
- [x] NpcSoilBridge: designation read, phase-2 capability marker, fail-closed attribution; membership widened (owned OR NPC-managed); leave-path + reroll skip; treatment charge gated.
- [x] NPCFavor: isNPCManaged/getWorkingState/getNPCForFarmland published; flip uses a guarded real farm id (Lane B).
- [x] 24 assertions across npc_soil_gate + npc_soil_designation. Suite 2586/0 across 59 files.
- [~] In-game: NPC field survives daily pass/reroll/save-load; zero player money on NPC ops; buy-in inherits history; MP client paints NPC ground.

## RSF-836 swept quad boom line (2026-08-14)
- [x] True boom endpoints derived in the vehicle's own frame (components[1].node), main + fallback paths; paintBoomStrip consumes the line with a tip-swap guard; partial-width VWW exclusion inherited; cell stamping byte-identical.
- [x] rsf836_boom_line_test.lua at 11 assertions; suite 2886/0.
- [~] In-game: a wide boom on a diagonal pass, ground read after one pass (reporter antler22 offered the R4045 screenshots).

## Organic transition Time Guard normalization (2026-08-14)
- [x] TRANSITION_YEARS (2/3/5) resolved through Time Guard days-per-period at getTransitionDays; stale comments made true; state machine unchanged.
- [x] 11 assertions; suite 2897/0.
- [~] In-game: three in-game years at a 30-day month. Balance-pass values for the years table pending.

## Organic compost production (2026-08-14)
- [x] CompostManager: batch lifecycle, Time Guard day accrual + fallback, storage deposit, organic-safe flag, persistence, console.
- [x] 25 assertions; suite 2922/0.
- [~] In-game batch flow; FarmTablet organic-app batch display (read-only) pending the app's own work.

## Drilling-window advisory (2026-08-14)
- [x] Advisory verdict from the SCS rain outlook + moisture vs kill condition; three hedged strings in 26 languages; SF field-info line; silent without SCS.
- [x] 5 assertions; suite 2944/0.
- [x] 2026-11-21, MAINTENANCE row 200: the row says the word once. The field info's Drilling row is a label ("Drilling") and a value, and every verdict also began with "Drilling: ", so it read "Drilling   Drilling: good window ahead". The three verdict strings (`sf_notify_drill_good`, `_risky`, `_forecast_only`, used by that row only) dropped the prefix in all 27 language files ("Good window ahead", "Risky, rain likely before emergence", "Forecast only, soil moisture unknown"); every file carried the English text, so the edit is the same in each. `MAINT-200-drilling_row_wording_test.lua`: the real `buildFieldInfoLines` for each of the three verdicts in each of the 27 languages (84 rows fail on the development files). Not proved: how the row looks in the game's field info panel.
- [~] In-game; FarmTablet mirror (hub read of the same surface).

## SF-55 traffic on wet ground (2026-08-14)
- [x] F111 closed: the driving compaction pass enumerates every server-side vehicle (wheel-on-ground gate, per-vehicle segment continuity) instead of `getPlayerVehicle()`, fixing compaction being dead on dedicated servers and host-only on listen servers.
- [x] Wetness-input substitution at both compaction call sites (driving + harvest): positional blend of SCS `getMoisture(fieldId)` with the rain-scalar fallback (confirm 2: max rule, rain as the calibrated floor). SoilCompactionModel scoring untouched.
- [x] `trafficDrag` layer: SoilValueMaps-registered, server-only, persisted, bounded 0.0-0.3 at the write, written on the driving segment walk when wet above threshold AND a standing crop occupies the cell, deduped once per cell per day on TimeGuard monotonicDay (never environment.currentDay). Second-writer fence holds; SF-55 never writes yieldEfficiency.
- [x] `TrafficDrag.lua` pure arithmetic module; `traffic_drag_test.lua` at 46 assertions. Suite 2962/0 across 73 files (om_213 needs the sibling MarketDynamics repo, absent in the temp clone). Bumped to 2.5.0.76.
- [~] Read-time composition with SF-14's yieldEfficiency (`effective = capturedEfficiency * (1 - trafficDrag)`) is a documented addendum owed on SF-14's staged brief at travel; until it lands, trafficDrag persists and composes with nothing.
- [~] In-game (owed): wet-field bruise at harvest, MP join confirms all actors compact, SCS present vs absent parity. Dials (magnitude 0.05, threshold 0.5, cap 0.3, min standing state 1) are AWAITING-SPINE neutral defaults.

## SF-14 zone yield (2026-08-14)
- [x] `src/ZoneYield.lua`: per-cell growth-time capture (rides the family's shared read, Time Guard simulation cadence, SF day-tracking fallback), the repurposed `yieldEfficiency` layer as captured truth (band 0.7-1.15, maxVal 115), and the freeze-supersession harvest read: area-weighted positional integral (SF-25's rule) of the captured layer across the header, computed fresh per pass, falling back to the untouched field-average `computeYieldModifier` when the spatial path cannot answer. SF-55 drag composition line applied from day one (nil drag = zero).
- [x] `ViabilityMask:getCellGrowthInfo` now reads the family's full input set (N/P/K + compaction + moisture) and carries the raw values; the `capturedEfficiency` socket reads through the manager's zone-yield subsystem.
- [x] The field-average display mirror/seed stand down from `yieldEfficiency` while the capture is live (the display-only stamp is retired).
- [x] 37 assertions in zone_yield_sf14_test.lua, including the calibration invariant: a uniform field's area-weighted read reconciles against computeYieldModifier output for the same inputs. Suite 2956/0 across 73 files; syntax + lint clean. Deployed 2.5.0.77.
- [~] In-game (owed): per-patch payout across a non-uniform header, uniform-field reconciliation vs the pre-family harvest, save/reload mid-harvest, harvest-read cost at full header width (named bench item, not asserted).

## SF-52 One Ground conformance provider (2026-09-09, draft PR into development)
- [x] Growth-input revision family at the SoilValueMaps mutator boundary (global / per-farmland / unscoped, session-local, never persisted); `_observeGrowthWrite` with EXECUTED/REFUSED outcomes at every public read-set mutator.
- [x] Manager delegates `getGrowthInputRevision()`, `getGrowthInputToken(fieldId)`, `getGrowthTruthGrainMetres()`; grain reports the loaded carrier's real metres per pixel.
- [x] Parcel-union geometry: `_getFarmlandPolygons` complete collection + pure helpers `pointInFarmlandUnion`, `polygonUnionFingerprint` (gaps never filled).
- [x] Repaired `getCellGrowthInfo` point contract: terrain domain, farmland existence, point-in-union, revision stability; SF-14 laundering socket closed (credit/capturedEfficiency held nil, sibling readers uncalled).
- [x] Ground-only plan + area-weighted summary + status getters: `getFieldGrowthSummary` additive shape, `getFieldGrowthSummaryStatus`, `getGrowthEligibleRegionPlan`.
- [x] Parcel-union enumeration, global ownership partition, atomic commit with pinned revisions and polygon-union fingerprint.
- [x] Establish/reload/teardown cadence; public `setEnabled` removed; Time Guard daily simulation accrual with host fallback (never `environment.currentDay`).
- [x] SF-52 bar 137/0; SF-53 61/0, SF-78 24/0, viability_mask 70/0, zone_yield 53/0. Only the pre-existing om_213 pair is red.
- [~] In-game (owed): SF52_RUNTIME_ACCEPTANCE harness (cannot run offline); per-frame cursor/time budget and execution-grain coarsening (3.5) and initial-generation timing (3.7) are runtime tuning deferred to the acceptance measurements.
- [~] SAMPLE_STEP_M / MAX_SAMPLES retained while SF-53 and SF-78 still snap to them; they leave when those siblings conform.

## SF-53 One Ground growth credit (2026-09-09, draft PR into development)
- [x] Two server-only bank layers in the current SoilValueMaps carrier (`growthCreditDays` packed byte: low seven bits bank days 0..84 + high bit appliedThisCrop; `growthCreditFruit` fruit 1..63); the exact 0..254 encode round-trips losslessly. Pair ops write/clear/post-read both halves and clear both on any one-sided result.
- [x] GrowthCredit rewritten off the SF-52 eligible-region plan: no more first-polygon 8 m / 600-point lattice or ephemeral per-field Lua bank. Daily walk iterates each farmland's complete current plan at the execution grain, reads SF-52 point bands fresh, binds fruit identity before the first increment, and a changed crop clears the old pair.
- [x] Evidence-bounded catch-up: every crossed day only when stored farmland/unscoped revision, polygon fingerprint and settings fingerprint all match today; any change awards at most the observed day. Restored banks stay PENDING_VALIDATION; no retroactive multi-day award crosses reload. Time Guard registration literal-true only; host monotonic-day fallback.
- [x] Shipped Option-Scaling threshold (dial agronomy, base/neutral 2, clamp 1..3) via vendored readProfile/resolve; absent or switched-off profile is neutral. Old `.value(dial)` stub retired.
- [x] Manager-owned single family growth dispatch (one START + one FINISHED subscription routed to conformed members); GrowthCredit no longer self-subscribes. Ordered brackets with immutable target period; FINISHED closes on every path, only drained/stable/gate-live/unchanged-generation spends.
- [x] Post-state-verified spend: target from the bracket's immutable mapping, bucket by (fruit, source, target), 4-connected rings at the plan grain, one filtered executeSet per bucket; after the call only cells re-read at exactly the target under the same fruit clear bank-day bits and set appliedThisCrop. Failures retain credit.
- [x] Small metadata (schema, fruit-roster, resolution, truth grain, per-farmland geometry/last-day/settings) rides `soilData.growthCredit` XML + StateLedger mirror; no per-cell list, no second save service. Dense truth is the two GRLE files.
- [x] `readCreditAt` / `getGrowthSurfaceWitness` return server credit + provenance witness; client/stale/partial/mismatched return nil. Delete unregisters the Time Guard accrual and drops accessors.
- [x] SF-53 bar 139/0 (Groups A-I; Group A re-pointed to shipped surfaces); siblings green (SF-52 137/0, SF-78 24/0, viability 70/0, zone_yield 53/0); only om_213 red.
- [~] In-game (owed): SF53_RUNTIME_ACCEPTANCE harness (cannot run offline); native fruit-plane filter/ring/multi-write and post-state behavior, paired-file interruption + GRLE recovery, dedicated-server START/FINISHED and client engine sync, real bank bytes/save duration/frame cost.

## SF-78 One Ground growth hold (2026-09-10, draft PR #931 into development)

- [x] `GrowthBlock.lua` conformance rewrite over the SF-52 plan; seven unsafe behaviors retired (8m/600 lattice, ephemeral Lua capture, arbitrary restore cap, `isLive` gate-close wedge, subscription leak, no-ring/no-postread write, cached resolver socket).
- [x] Paired carrier layers `growthBlockState` + `growthBlockFruit` (ACTIVE bit6/HELD bit7) in SoilValueMaps; one logical pair, no fifth map.
- [x] Manager family dispatch routes START/FINISHED to GrowthBlock; no independent subscription; no Time Guard (engine bracket is the clock).
- [x] Write-once ACTIVE capture at first START; later START never recaptures, increments stable-receipt transition count; global change stales the batch.
- [x] Drained FINISHED restores stable receipts (bucket by fruit/source/target, rings at plan grain, one filtered executeSet, post-state re-read), HELD only verified cells, then clears active authority unconditionally (cert assertion).
- [x] Target `max(captured, current - steps*transitionCount)`, never below captured; steps via `OptionScalingResolver` (agronomy base1 clamp1..2), neutral 1.
- [x] Metadata rides `soilData.growthBlock` XML + StateLedger mirror; dense truth in the two GRLE files. `getGrowthSurfaceWitness` + `isCapturedAtFirstStart` surfaces.
- [x] SF-78 bar 109/0 (Groups A-I; Group A shipped-surface re-point); full suite 3505 passed, only om_213 red; syntax + lint clean.
- [~] In-game (owed): SF78_RUNTIME_ACCEPTANCE harness (cannot run offline); native write + post-state, paired-file interruption + GRLE recovery, dedicated-server sequence + client sync, real bytes/duration/frame cost.

## SF-79 sprayed-area lime and chemical pH (2026-09-10, draft PR #933 into development)

- [x] `src/PositionalPH.lua`: positional pH writer `_applyPHFootprint` (DELTA/SET/NORMALIZE x POINT/STRIP/POLYGON/FIELD); the pH map is the authority, the field number is a derived report; saturation cohorts before the interior add (240+10 -> 250).
- [x] Derived `_phReport`/`_ensurePHReport` + preservation-first migration + domain-keyed sub-step remainders; metadata on `soilData` XML + StateLedger.
- [x] Every pH writer routed (application, daily/meadow normalize, rain, burn, scorch, admin); pH removed from the scalar replay and the SpatialNutrients second paint.
- [x] `getFieldInfo` pH read contract (pHStatus/pHGrainMetres/pHRevision/pHLastKnown; nil when unavailable) + ~20-consumer nil sweep; `needsFertilizationKnown`.
- [x] `updatePHWorkAuto` pH-aware AUTO rate applied once before the multiplier.
- [x] Network: `pHReportValid` beside the pH report on full/batch/update + NetworkSync SCALARS; FULL/PATCH chunk transport header + multi-part assembler.
- [x] SF-79 bar 114/0 (Groups A-J; Group A shipped-surface re-point); full suite 3619 passed, only om_213 red; syntax + lint clean.
- [~] In-game (owed): SF79_RUNTIME_ACCEPTANCE harness (cannot run offline); native executeGet sum/count, union masks, 8 KiB payload framing, save interruption + GRLE recovery, dedi/client sync.

## SF-14 One Ground zone yield (2026-09-10, draft PR #932 into development)

- [x] `ZoneYield.lua` conformance rewrite over the SF-52 plan; four source defects retired (first-field/one-fruit identity, private 8m/600 ruler, incomplete axis-aligned drag box, legacy scalar readiness/freeze).
- [x] Plan consumption + polygon-fruit receipts `(farmlandId, sourcePolygonFingerprint, fruitTypeIndex)` with PENDING/READY/FROZEN_SPATIAL/FROZEN_FALLBACK; contract fallback map separate.
- [x] Manager family dispatch routes START/FINISHED to ZoneYield; no independent subscription; bounded job pump from the manager update path.
- [x] Capture reads N/P/K once, `clamp(baseline + (localRaw-baseline)*variationScale, 0.70, 1.15)`, writes the provider footprint and post-reads; a failed read/write/post-read fails the farmland job; drift cancels and leaves PENDING.
- [x] Descriptor/route admission + two-part regrowth thaw + OptionScaling variation (agronomy base1 clamp0.5..1.5), neutral 1.
- [x] Native fruit-filtered harvest read + rotated <=256 drag lattice; four Cutter surfaces retained; sowing door clears matching receipts.
- [x] Metadata rides `soilData.zoneYield` XML + StateLedger mirror; dense truth in the yieldEfficiency GRLE. `getGrowthSurfaceWitness` surface.
- [x] SF-14 bar 155/0 (Groups A-I; Group A shipped-surface re-point); full suite 3607 passed, only om_213 red; syntax + lint clean.
- [~] In-game (owed): SF14_RUNTIME_ACCEPTANCE harness (cannot run offline); native writes + post-read, polygon clipping, save interruption + GRLE recovery, dedicated-server sequence + client sync, real bytes/duration/frame cost.

## Big bag labels (2026-10-03, issue #1087, MAINTENANCE 212)

- [x] DAP: back to its own print (`dap/bigBag_dap.i3d` loads `bigBag_dap_diffuse.png`).
- [x] Polifoska: its own i3d, shapes copy and print in `objects/bigBag/polifoska/`; `polifoska/bigBag_polifoska.xml` loads that i3d.
- [x] AN: `an/bigBag_an.i3d` loads `bigBag_an_diffuse.dds`; the urea copy `an/bigBag_an_diffuse.png` is deleted.
- [x] Bar: `node tools/test/bigbag-labels-check.mjs` (16 rows; the same bar against development ebe20f77 fails 7 by assertion, naming the AN+UREA and DAP+POLIFOSKA shared labels).
- [~] In game (owed): the shop preview and a placed bag for DAP, Polifoska and AN each show their own label; no texture or i3d warning for objects/bigBag in log.txt; the same on a dedicated-server client.

## SF-73 section 7 target surface (2026-10-03: W1a #1084, W1b #1088, #1089, #1090)

- [x] W1a: the rate panel's target block (`src/ui/SoilHUD.lua`), 46 keys in 27 locales; bar `SF-73-W1a-hud_target_block_spec_test.lua`.
- [x] W1b: the PDA target card (`src/ui/RfPdaSoilPanel.lua`), the per-field last-pass memory (`src/target/TargetApplication.lua`), and the one reason order the HUD and the PDA share (`src/target/TargetNutrientCore.lua`); bar `SF-73-W1b-pda_target_card_spec_test.lua`.
- [x] MAINTENANCE 211: the witness refusal names its field; bar `MAINT-211-refusal_fieldid_spec_test.lua`.
- [x] The PDA last pause: the per-field pause memory and its guarded read; bar `SF-73-pda_last_pause_spec_test.lua`.
- [~] In game (owed): TESTING rows 393, 405, 406 and 407, then Sasha's unlock of sf73_target.

## RSF-F190 own-farm barn-warning privacy (2026-10-04, Unified A3)

- [x] `src/DogEarlyWarning.lua`: the presentation context, the private barn bindings, the barn notifier and the pure getter; `src/main.lua` releases the dog at unload.
- [x] Bars: `RSF-F190-barn_privacy_spec_test.lua` (two farms, main.lua's own dog statements); the F190 reader and F192 l10n benches given a farm-1 player and doghouse; battery `tools/test/mutate_f190_privacy.py`.
- [~] In game (owed): two farms with a doghouse each and only farm 2's barn sick, on solo, listen host, pure client and dedicated; a spectator; a farm switch before a scan and during a toast; dog loss and regain; a barn transferred, removed and replaced; the provider absent; save and rejoin.

## 2026-10-04 (Fred): the shared RF Esc door (Wizard, #1094)

- [x] The four shared door files at the suite's STOCK page set, byte-same in all ten door mods; StockGuard's STOCK page chrome inert without StockGuard; the herd-advisory panel hidden.
- [~] In game (owed): TESTING row 419.

## 2026-10-05 (Fred): the Esc side panel's info box (Wizard, #1097)

- [x] The side info boxes start clear of the selected tab; text bodies 352 and 348 px wide, so line length and the right edge are unchanged; byte-same in all ten door mods.
- [~] In game (owed): TESTING row 447.

## SG2-5e-soil: the partial round bale's pre-pad account (2026-10-05, SG-2 :475, Soil's half)

- [x] `src/ground/BalerCollection.lua`: `BC.prePadAccount`, captured in `aroundUnloading` before the pad; `aroundFinish`'s pad branch prefers it. The `:665` comment no longer says only a square chamber's record holds an account.
- [x] Bars: `SG2-5e-soil_round_pad_account_spec_test.lua` (a plain round baler from `BALER_MODEL.newRound`, unloaded through its own wrapped `setIsUnloadingBale`); battery `tools/test/mutate_sg25es.py`.
- [ ] StockGuard 5e-b frames the round chamber (Part 1), then 5e-d keeps the forming stock pending until dropBale.
- [~] In game (owed, once 5e-b is in): a partial round bale with StockGuard and Soil both installed carries a wetness, not "unknown".

## CD-15 step 1b: the save participant (2026-10-05)

- [x] `src/disease/CD15Save.lua` (new): header, payload, completion, restore decision; `src/disease/CD15Model.lua`: RESTORING, FIRST_ACTIVATION, QUARANTINED, import and export of the day work, `fail`; header seams in `src/SoilFertilityManager.lua` and `src/integrations/SoilStateLedgerBridge.lua`; install and teardown in `src/main.lua`; the two pcall seams in `src/SoilFertilitySystem.lua`.
- [x] Bars: `CD15-1b-save_participant_spec_test.lua` (E entry point, B, Q, D, L, C, F, O, W, J); group M in `CD15-1a-local_grid_spec_test.lua` (the seams); battery `tools/test/mutate_cd15_1b.py`.
- [x] Step 1c: discovery, classification, the whole-cell witness and admission (answering UNKNOWN_OCCURRENCE until a supported profile exists); it resumes the discovery cursor this payload already carries (2026-10-06, below).
- [ ] Step 2's and 3's writers bring the re-entry invalidation of an open attempt (brief :91).
- [~] In game (owed): a save and reload with Soil alone and with StockGuard; a save interrupted by quitting; a hand-deleted soilDisease.xml loads quarantined.

## 2026-10-06 (Fred): modDesc.xml encoding repair (MAINTENANCE row 221)

- [x] 43 garbled title and description lines decoded back to the text already decided; nothing else touched.
- [~] In game (owed): TESTING row 483.

## CD-15 step 1c: discovery and admission (2026-10-06)

- [x] `src/disease/CD15Admission.lua` (new): candidates from the cultivated polygons and the kept rows, the vocabulary classification, the whole-cell witness over every plane and overlapping pixel, admission, membership, the profile table (empty: UNKNOWN_OCCURRENCE until a profile is recorded); `src/disease/CD15Model.lua`: discovery in the update behind the hold, sharing the 256 bound, the cell's wetness passed to the day; `src/disease/CD15Day.lua`: MINOR 2's onset wetness and MINOR 3's membership path for spread; `src/main.lua`: one source line.
- [x] Bars: `CD15-1c-admission_spec_test.lua` (E entry point, H, C, P, R, A, B, G, M); battery `tools/test/mutate_cd15_1c.py`.
- [ ] A supported native profile (TESTING rows 32 and 33's numbers) before any cell is admitted in play.
- [ ] Step 2's native writers call `CD15Admission.invalidate` on a native transition.

## MAINTENANCE row 229: switched-off sections do not stamp (2026-10-06)

- [x] `HookManager:cellsToStamp` (new) filters the cell sweep at the four `markBoomCells` call sites; `_switchedOffGround` and `HookManager.sectionLateralGround` (new) give each section's lateral ground from #sectionIndex work areas or tips, off from the preserver's saved state; a spraying section whose ground is unknown stops the filter.
- [x] Bar: `MAINT-229-section_stamp_spec_test.lua` on `MAINT-229-section_boom_world.lua` (A boom-wide work area and a centre section, X the same boom driving along world X both ways, B Soil's own suppression, W per-section work areas, S lime, M multi-tank); battery `tools/test/mutate_maint229_section_stamp.py`.
- [~] In game (owed): TESTING row 490.
- [ ] MAINTENANCE row 230: the dose line (getBoomLineEndpoints) has the same span holes; not queued.

## MAINTENANCE row 232: each section reads the ground under itself (2026-10-06)

- [x] `HookManager:sectionSamplePoints` (new, cached per tick): points across each section's own lateral ground on its boom line, from `HookManager.sectionLateralExtents` (split out of #1104's `sectionLateralGround`, which is unchanged). Smart Sensor and Variable Rate read the centre point; See & Spray reads every point (skip only when all readable points say skip, the highest graduated share).
- [x] Bar: `MAINT-232-section_sample_spec_test.lua` on `MAINT-232-section_sample_world.lua` (W weeds, P pest cells and the graduated rate, S Smart Sensor, V Variable Rate, C the points following the sprayer); battery `tools/test/mutate_maint232_section_sample.py`.
- [~] In game (owed): TESTING row 492.

## MAINTENANCE row 234: overlap prevention's finer record (2026-10-06)

- [x] `ZONE.OVERLAP_CELL_SIZE` (2 m); `HookManager.overlapCellKey`, `isOverlapCellSprayedEarlier`, `getBoomOverlapPositions` (the record's cells laid along the boom in the sprayer's own frame, at any heading), `_switchedOffGrounds` (shared with `cellsToStamp`) and `markOverlapRecord` (new); `SoilFertilitySystem:markOverlapCells` (new) beside every `markBoomCells` call; both readers on the record at the tip; the record cleared at the five session-cell resets.
- [x] Bar: `MAINT-234-overlap_record_spec_test.lua` on `MAINT-234-overlap_record_world.lua` (N two rows with 2 m of overlap and the unchanged 10 m record, A two rows and a lane end at 45 degrees, W switched-off sections, O another vehicle's pass, R the clears); battery `tools/test/mutate_maint234_overlap_record.py`. `overlap_own_pass_grace_test.lua` and `SF-73-target_entry_point_test.lua` write their other-vehicle passes to the record too.
- [~] In game (owed): TESTING row 493.

## MAINTENANCE row 244: constants on the manager (2026-10-07)

- [x] `src/main.lua` load: `sfm.SoilConstants = SoilConstants` beside `mission.soilFertilityManager`.
- [x] Bar: `MAINT-244-constants_on_manager_spec_test.lua` (E main.lua's own site in Soil's mod environment, FarmTablet's reads verbatim in its own); battery `tools/test/mutate_maint244.py`, 2 of 2.
- [~] In game (owed): TESTING row 506.

## MAINTENANCE row 248: SF-55 reads SCS's mission handle (2026-10-08)

- [x] `src/SoilFertilityManager.lua` `_blendedWetness01`: `g_currentMission.cropStressManager` first. Bar `MAINT-248-scs_moisture_handle_spec_test.lua` (E from `_checkVehicleCompaction`); battery `tools/test/mutate_maint248.py`, 1 of 1.
- [~] In game (owed): TESTING row 509.

## MAINTENANCE row 251: Time Guard skew guard (2026-10-08)

- [x] `src/EstablishmentFailure.lua`, `src/GrowthCredit.lua`, `src/ViabilityMask.lua` `registerDailyAccrual`: the class list read through `tg.scheduler.FLOW_CLASSES`, nil-safe. SF-53's fixture models `scheduler`.
- [x] Bar: `MAINT-251-timeguard_skew_guard_entry_spec_test.lua` (production's activateSoilSystem, Time Guard on the mission only, v1.0.0.0 and current shapes); battery `tools/test/mutate_maint251.py`, 9 of 9.
- [~] In game (owed): TESTING row 516.

## MAINTENANCE row 258: SettingsHub reader (2026-10-08)

- [x] `src/integrations/SoilSettingsHubBridge.lua`: `readValue` (the settings object `applyChange` writes), passed as `read` in the registration.
- [x] Bar: `MAINT-258-hub_reader_entry_spec_test.lua` (main.lua's registration site, Soil's own settings UI into NetworkEvents' request); battery `tools/test/mutate_maint258.py`, 2 of 2.
- [~] In game (owed): TESTING row 521.

## SG-3 Part 3: the operation echo (2026-10-08)

- [x] `src/YardLadder.lua`: `YardLadder._openOperationId()` reads `g_currentMission.stockGuard.readOpenOperation` (a dot call, pcall'd; a non-empty string id, or nil); BIRTH, both REBIND sites and RETIRE pass it to `_notifyChange`; ADVANCE passes none.
- [x] Bar: `SG3-3-operation_echo_spec_test.lua` (HookManager:installAll's Baler collection; the BIRTH through `BC.aroundCreate`, the production door); battery `tools/test/mutate_sg3_3_echo.py`, 7 of 7.
- [~] In game (owed): TESTING row 527.

## SG-2 non-stop framing, PR 1: the partial bale's buffer share (2026-10-12)

- [x] `src/ground/BalerCollection.lua`: `BC.unitAccount` (the chamber read generalized to any fill unit; `BC.chamberAccount` calls it), `BC.preBufferAccount`, captured in `aroundUnloading` beside the chamber's; `bufferChange`'s pad branch takes the share from it when present. MAINTENANCE row 219's warning on a failed capture, chamber or buffer.
- [x] Bars: `SG2-nonstop-soil_buffer_share_spec_test.lua` (E entry point, P, N, X, R); battery `tools/test/mutate_sg2_nonstop.py`, 8 of 8.
- [ ] StockGuard frames the non-stop baler (PR 2), then 5e-d live, then 3b and 5e-d save.
- [~] In game (owed): TESTING row 551.

## MAINTENANCE row 302: the field hook returns the engine's task (2026-10-13)

- [x] `src/ui/RfPdaSoilMerge.lua`: `ensureSubscribed` wraps `FieldManager.plowField` and `cultivateField` with `Utils.overwrittenFunction`; `markWorked` marks the farmland dirty after the engine's function has run and returns its results unchanged.
- [x] Bar: `MAINT-302-field_hook_returns_task_test.lua` (the hook installed through `buildGroups`, the engine's own task returned, the dirty mark after the engine, and the engine's `updateField` lime and manure branches), 24 of 24; development's hook fails 11. Battery `tools/test/mutate_maint302.cjs`, 6 of 6.
- [~] In game (owed): TESTING row 555.

## 2026-10-14 (Fred (via Desk)): keyboard defaults (Wizard, #1108)

- [x] `modDesc.xml`: SF_TOGGLE_HUD on Right Ctrl + Z; `src/main.lua` (SoilLiveHint.swapChord), `src/settings/SoilSettingsUI.lua` (live header key, refreshed on a binding change), `src/ui/SoilSettingsPanel.lua` (live close hint); the translation files.
- [~] In game (owed): TESTING row 540.

## 2026-10-14 (Fred (via Desk)): build packaging (MAINTENANCE row 308)

- [x] `build.py`: keeps the `.git` file out of the zip. In a git worktree `.git` is a file, not a directory, so EXCLUDE_DIRS alone let it into the zip (the 2.6.0.1 release zip had it stripped by hand).
- [x] Built from a worktree before and after this change: development's zip had 404 entries, one of them the worktree `.git` file; this branch's has 403, with exactly that file removed, every other entry byte-identical (CRC), nothing added.
- Build tooling only, no in-game check (TESTING row 570).

## #1098: one pass of pH per pixel (2026-10-14)

- [x] `src/PositionalPH.lua`: `SCOPE_CELLS` (each cell written through a square half a pixel wide inside it); `pointInPolygon` and `centresInQuad` (half-open, so quads that tile a pass never both claim a centre); `_phPassStrip`, pH's own pass anchor (the first tick of a pass and a jump drop their dose, held ticks carry it, a closing quad writes it once per crossed pixel; a pause over 1 s or a product change ends the pass). `src/SoilFertilitySystem.lua` `paintBoomStrip`: pH goes to `_phPassStrip` and is consumed there; the strip writes pH only when the positional writer is not loaded.
- [x] Bar `SF-1098-ph_whole_pixel_dose_entry_test.lua` from onFertilizerApplied and paintBoomStrip on a pixel raster under both fill rules; `SF-79-is_true_lime_test.lua` follows the boom write to the closing tick and checks the CELLS scope for writer blindness.
- [ ] #1098 items 2 and 3 (Bob's intake of 2026-10-11): products not used up, and the pass counter not resetting from digestate to lime. Not traced.
- [~] In game (owed): TESTING row 580.

## #1098 items 2 and 3: coverage on 2 m (2026-10-15)

- [x] `src/SoilFertilitySystem.lua`: `markBoomCells` adds no area; `markOverlapCells(..., countArea)` adds `ZONE.OVERLAP_CELL_AREA_HA` per new 2 m cell to the session and daily area (`dailyOverlapCells`, reset in `_processOneDailyField`) and recomputes both fractions. `src/hooks/HookManager.lua`: `markOverlapRecord` passes countArea (sectioned, true, false at the three call sites); `getBoomOverlapPositions` falls back to `_implWorkingWidth`. `src/config/Constants.lua`: `OVERLAP_CELL_AREA_HA`.
- [x] Bar `SF-1098-coverage_2m_entry_test.lua` (46 rows; development fails 11); eight coverage benches moved to the 2 m figures.
- [ ] The rest of the 2 m move: compaction, the nutrient paint, the pressures, then retiring zone data.
- [~] In game (owed): TESTING row 582.

## #1098 log flood: deferred-init lines print once (2026-10-15)

- [x] `src/hooks/HookManager.lua`: `patchExistingSilos` logs only when the patched count differs from the last one logged (`_loggedSiloPatchCount`); `registerCustomSprayTypes` one-shot flags on the three early-skip warnings, the per-product density REFUSED warning (`_loggedRefusedDensity`), the LIQUIDLIME override warning and the two retry warnings.
- [x] Bar `SF-1098-deferred_init_log_once_test.lua` (32 rows from `_updateDeferredInit`; development fails 13).
- [~] In game (owed): TESTING row 583.

## Compaction on 2 m (step 2, 2026-10-15)

- [x] `src/SoilFertilitySystem.lua`: `compactStrip` and `_compactPixel` replace `onCompaction`; `relieveCompactionInQuad` replaces `onSubsoilerPass`; `_applyCompactionDecay` fades the map through `_compactionMapFade` (held at `MAP_DECAY_STEP`); load reads the saved average (`compactionSaved`) and rebuilds the sum on the 2 m pixel total (`_compactionTotalPixels`); `compactionMeanInSquare` for the 10 m readers. `src/SoilFertilityManager.lua`: the strip per driven segment, and the anchor keeps its position until the vehicle has moved 2 m. `src/hooks/HookManager.lua`: relief over `_activeWorkAreaQuads`; the harvest-hook compaction call removed. `src/SpatialPressures.lua`, `src/EstablishmentFailure.lua`: the map mean. `src/config/Constants.lua`: relief constants removed; `VEHICLE_WIDTH_FALLBACK_M`, `MAP_DECAY_STEP`.
- [x] Bar `SF-2m-compaction_entry_test.lua` (61 rows; development fails 29); `compaction_decay_test.lua` and `stateledger_roundtrip_test.lua` moved to the 2 m store.
- [ ] Step 2b: N, P, K and organic matter one dose per pixel (the stripes). Then step 3, the pressures, and step 4, retiring zone data.
- [~] In game (owed): TESTING row 584.

## CD-15 store walk (#1128, 2026-10-15)

- [x] `src/disease/CD15Grid.lua`: `newWalk` / `walkNext` / `walkDone`, a walk in `orderedCells` order that copies a tile's keys on entry and allocates nothing per cell. `src/disease/CD15Model.lua`: SETTLE walks. `src/disease/CD15Day.lua`: `snapshotSources` walks and makes a table only for a source. `src/disease/CD15Admission.lua`: discovery walks the rows (`d.rowWalk`, skip-ahead to a saved cursor) and skips cells admitted as new rows earlier in the same call.
- [x] Bar `SF-1128-cd15_store_walk_entry_test.lua` (32 rows; over 300 updates development calls `orderedCells` 264 times, the fix 0).
- [~] In game (owed): TESTING row 585.

## N, P, K and organic matter one dose per pixel (step 2b, 2026-10-16)

- [x] `src/SoilFertilitySystem.lua`: `_nutrientPassStrip` (own anchor `field._nutrientPass`, reusing PositionalPH's pass constants and `centresInQuad`; each pixel written through a square inside it, rounded to the nearest raw step); `paintBoomStrip` hands N, P, K and OM to it whenever PositionalPH is loaded, the old strip stays as the fallback.
- [x] Bar `SF-2m-nutrient_whole_pixel_dose_entry_test.lua` (39 rows; development fails 15).
- [ ] Step 3, the pressures, then step 4, retiring zone data.
- [~] In game (owed): TESTING row 589.

## 2026-10-16 (Fred (via Desk)): ViabilityMask pass in slices (#1128)

- [x] `src/ViabilityMask.lua`: `startPass` / `stepPass` (ENUMERATE, OWNERS, COMMIT), `runPass` runs both at once; `_beginEnumeration` / `_enumerateSome` (resumable, owners kept as the lowest farmland id per square); fixed-size `carrierOwnershipHash` and `planContentHash`; `_commitFarmland` cancels on a token or geometry change since enumeration. `src/SoilFertilityManager.lua`: `update` steps the pass.
- [x] Bar `SF-1128-viability_pass_slices_entry_test.lua` (113 rows; development fails 18).
- [ ] Plan memory on large maps: one region per 2 m square stays in Lua (about 2.6 million on Midwest Moraines). Measure in game; the brief allows a measured execution-grain coarsening.
- [~] In game (owed): TESTING row 590, and the Wizard workshop's same-save Moraines test.

## 2026-11-11 (Fred (via Desk)): organic origin from the birth's place (MD-16 chain, StockGuard #75)

- [x] `src/OrganicOriginProperty.lua`: `birthPosition(context)` reads `context.report.outcomeEvidence.vehiclePosition` (StockGuard #75), finite x and z only; `resolveFieldId(context)` looks up the field there; `resolveActingVehicle` and its `g_currentMission.controlledVehicle` read are gone (no assignment of that field anywhere in the decompiled dataS/scripts).
- [x] Bar `organic-origin-property_spec_test.lua`, TRANSFORM group T1 to T11 (development fails 6).
- [~] In game (owed): the TESTING row for this PR, single player and dedicated server, with StockGuard #75.

## 2026-11-16 (Fred (via Desk)): the player's vehicle read from the player (MAINTENANCE row 326)

- [x] `SoilUtils.getLocalPlayerVehicle()` and `SoilUtils.getLocalPlayerVehicleCamera()` (the vehicle's `getActiveCamera()`; FS25 has no `spec_cameraSystem`); used by `SoilHUD:enterEditMode` and `SoilHUD:update`, `SoilSprayerDebug` (`src/main.lua`) and the native FIELD INFO hook's position helper (`HookManager`). Bar `MAINT-326-local_player_vehicle_entry_point_test.lua` (19 rows; development fails 8).
- [ ] The five remaining `controlledVehicle` reads (`SoilSettingsGUI.lua:313`, `:1658`, `:1857`, `SoilHUD.lua:1341`, `SoilSettingsPanel.lua:1326`) are benign or dead fallbacks; retire them when those files are next touched.
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-17 (Fred (via Desk)): the credited litres leave the tank (#1154)

- [x] `HookManager.lua`: `applySingle` counts the litres the credit applied (`sfCreditedLiters`), the area hook hands them on after its closure (`_sfCreditedLitersThisTick`, never for an SF-73 target dose), and `HookManager.drainCreditedLitres` takes them out of the spray vehicle from the drain-token hook's append when `wap.isActive` is false. Bar `SF-1154-credit_without_native_drain_entry_point_test.lua` (29 assertions; development fails 12, 16 of 16 mutants killed).
- [ ] Engine-side cause on the reporter's sprayer: which spray-type slots its work areas bind (game 1.25.1.0 asks each work area's own slot). Waiting on the reporter's vehicle or his base-game-product test; the root fix (names on every bound slot) only if that confirms it.
- [~] In game (owed): the TESTING row for this PR, a sprayer pass on 1.25.1.0 with the tank level read before and after.

## 2026-11-17 (Fred (via Desk)): the one-time #1154 diagnostic line

- [x] `HookManager.logInactiveWorkAreasOnce` (called from `drainCreditedLitres`): one `[#1154 diag]` line per sprayer model per session, three at most, naming each spray work area's slot, the slot's listed fill types and whether the slot and the area count as active. Bar rows J0 to J12 in `SF-1154-credit_without_native_drain_entry_point_test.lua` (development fails 9; all 16 mutants killed).
- [ ] Read the first `[#1154 diag]` line from an affected sprayer, decide whether the root fix (names on every bound slot) is the cause, then build or close the MAINTENANCE row dated 2026-11-17.
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-17 (Fred (via Desk)): AI guard reject-once density cache (#1141)

- [x] `src/hooks/HookManager.lua`: `installAIFruitRequirementGuard`'s `measure()` caches a rejected mapId (`false`, distinct from "never probed", also for an engine answer of nil) instead of only caching a successful `getDensityMapSize` read, so a mapId the engine rejects is probed at most once instead of once per AI update tick.
- [x] Bar `SF1141-aiguard_density_negative_cache_test.lua` (12 assertions; development fails 4) and the mutation script `mutate_sf1141_aiguard.py` (5 mutants).
- [~] In game (owed): the TESTING row for this PR, Courseplay over already-seeded ground with log.txt read before and after.

## 2026-11-18 (Fred (via Desk)): the pass-coverage notice (#1063 part 3, W3)

- [x] `src/SoilFertilitySystem.lua`: `checkPassCoverageNotice` replaces the dose comparison at the end of `applyFertilizer`. `src/hooks/HookManager.lua`: the area hook hands the selected rate over (`_passRateMult`) and clears it with `_sf73TargetField`. Two new strings, `sf_notify_pass_body` and `sf_notify_pass_body_est`, in all 27 language files; the unused `sf_notify_treated_body` is removed (the title key stays).
- [x] Bars: group D of `RSF-F196-unit_rule_test.lua` (rewritten for the retired site 2: D1 to D10, and F8), group W3 of `SF-1063-pass_percent_unsectioned_spec_test.lua` (W3.0 to W3.8, from the hook to the shipped English sentence), OBS 9 and 11 of `RSF-F196-unit_rule_fallback_observable_test.lua`. Development fails 14 of them; `mutate_sf1063_w3.py` kills 10 of 10 mutants running only those three files.
- [x] W2: AUTO target passes count ground, then take the notice (2026-11-20).
- [x] The HUD Pass % line says "estimated" on rigs without sections (2026-11-20).
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-18 (Fred (via Desk)): See & Spray pass 3 read point (#1154)

- [x] `src/specializations/SFNozzleEffects.lua`: `pass3ReadPoint` picks the first value-map pixel centre ahead of the nozzle (heading from `localDirectionToWorld(rootNode, 0, 0, 1)`, margin a quarter pixel, grain from `SoilValueMaps:getGrainMetres`); pass 3 reads there, and makes no decision off the nozzle's farmland or with no heading.
- [x] Bar `SF-1154-see_spray_pass3_lookahead_spec_test.lua` (16 assertions through the real `onUpdate` and `getIsWorkAreaActive`, Soil's value maps at 2 m a pixel); development fails 9 and errors on the missing helper. `mutate_sf1154_pass3.py` kills 6 of 6 on the 4 files that load the specialization.
- [ ] (a) the centre nozzle and a single work area, for fertilizers; (b) the whole-boom message (Tyson, 2026-11-18).
- [~] In game (owed): the TESTING row for this PR; the reporter (iXter B18 with See & Spray, x0.60 and x1.00) has offered to test a build.

## 2026-11-19 (Fred (via Desk)): See & Spray, one-piece boom with a fertilizer (#1154 follow-up a)

- [x] `src/specializations/SFNozzleEffects.lua`: `onUpdate` records `spec.anyNozzleActive`; `getIsWorkAreaActive` keeps an undivided work area open for a fertilizer while any nozzle is open; `SFNozzleEffects.isFertilizerFill` (a profile and not a See & Spray chemical).
- [x] Group U of `SF-1154-see_spray_pass3_lookahead_spec_test.lua` (U1 to U7); development fails U3 and U7. `mutate_sf1154a_undivided.py` kills 5 of 5 on the 4 files that load the specialization.
- [ ] (b) the whole-boom message.
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-19: the whole-boom See & Spray message (#1154 follow-up b)

- [x] `src/specializations/SFNozzleEffects.lua`: `effectData.ssClosed` set at pass 3's "full" exit and the chemical check's "no target" exit; `SFNozzleEffects.sfCheckWholeBoomClosed`, called from `onUpdate`. Strings `sf_ss_closed_full` and `sf_ss_closed_notarget` in all 27 language files.
- [x] Group B of `SF-1154-see_spray_pass3_lookahead_spec_test.lua` (B1 to B7, B3b/c); development fails the B rows. `mutate_sf1154b_boom_message.py`: 7 mutants, all killed (M2 only after B3b was added).
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-19: the release gate removed

- [x] `src/ReleaseGate.lua`, `src/ui/SoilReleaseDialog.lua` and `xml/gui/SoilReleaseDialog.xml` removed; every gated call site runs unconditionally (main.lua bridges, the ground-material and Read the Dirt arms, CD-9/10/12, spatial soil, growth modulation, SF-73 target mode and its HUD, PDA and crop-need reads).
- [x] `experimentalSystems` out of `SettingsSchema`, `Settings`, `SoilSettingsPanel` (section, description, the drawn confirmation) and `SoilSettingsGUI` (`SoilRelease`, the command locks); 12 keys out of all 27 language files.
- [x] Benches: the two gate-only benches removed; the rows that pinned the locked state removed or rebuilt (the W1b legacy baseline is now AUTO off); `src/ReleaseGate.lua` out of every load list; the gate mutants out of the old batteries.
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-20: AUTO target passes count ground (#1063 W2)

- [x] `src/hooks/HookManager.lua`: a target cycle's coverage litres per hectare are its litres over `sf73Plan.acceptedHa`; the hook marks a target cycle (`_passRateTarget`) beside `_passRateMult` and clears both after its pcall.
- [x] `src/SoilFertilitySystem.lua`: `applyFertilizer` no longer skips the notice for a target cycle; `checkPassCoverageNotice` uses `sf_notify_pass_body_target` / `_target_est` for it. The two strings are in all 27 language files.
- [x] Bars: group E14 of `SF-73-target_entry_point_test.lua` (E14.0 to E14.18); development fails E14.1, .2, .5, .9, .10 and .12. `RSF-F196-unit_rule_test.lua` D6 now expects the target sentence. `mutate_sf1063_w2.py`: 8 mutants, all killed, on that bench alone.
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-20: the HUD shows the map's own 1.0x rate (#1063 W4)

- [x] `src/hooks/HookManager.lua`: `getMapBaseRate(sprayer, fillType)` returns the spray type's native rate (`getNativeSprayRatePerHa`, usage scale included) in the product's unit class, kg/ha for the twelve dry products, or nil when the map has no spray type for the product.
- [x] `src/ui/SoilHUD.lua`: `getRateConfig(fillType, sprayer)` reads it; the rate panel, its four neighbouring steps and the ghost bar use it. No rate: the multiplier alone and no ghost. Edit mode with no sprayer keeps the layout placeholder.
- [x] Bars: `SF-1063-w4_map_base_rate_test.lua` (groups R, G and C, 52 assertions through the real HUD update, rate panel and nutrient row); the ghost rows of `RSF-F196-unit_rule_test.lua`, `RSF-F196-unit_rule_fallback_observable_test.lua` and `SF-73-ghost_bar_target_mode_spec_test.lua` now register a spray type as production does. `mutate_sf1063_w4.py`: 12 mutants, all killed, on the four files that hold the rows.
- [~] In game (owed): the TESTING row for this PR.

## 2026-11-20: the HUD Pass line says estimated (#1063)

- [x] `src/SoilFertilitySystem.lua`: `getFieldInfo` carries `sessionCoverageEstimated = not field._geometricCoverageOwner`.
- [x] `src/ui/SoilHUD.lua`: `update` appends `sf_hud_pass_estimated` to the Pass line when it is set; `drawCoverageLines` draws the coverage rows and fits a wide one to the panel.
- [x] One new string, `sf_hud_pass_estimated`, in all 27 language files (the word each language's notice uses for "estimated").
- [x] `src/ui/SoilSprayerInfoPanel.lua`: the stats bar's PASS and session-ha cells carry a "~" when `sessionCoverageEstimated` is set and a pass is under way (session coverage above 0); an idle rig, a reload, a product switch and a client show no "~".
- [x] Bars: `SF-1063-hud_pass_estimated_test.lua` (groups E, P, D, Q and L, 52 assertions, from a real field record through `getFieldInfo`, `update`, the real `drawPanel` and the real sprayer info panel, idle and under way); group H of `SF-1063-pass_percent_unsectioned_spec_test.lua` reads the flag after the real sprayer ticks; `mutate_sf1063_hud_est.py`: 18 mutants, all killed, on the first bench alone.
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gap (owed, its own MAINTENANCE row): on a sectioned rig the first metres of a pass at field entry can read as estimated, until the first 10 m boom cell is accepted and sets the owner.

## Comments named the wrong key for the settings panel (2026-11-21)
- [x] `SoilFertilityManager.lua`, `SoilSettingsPanel.lua` and `SoilSettingsUI.lua` called the settings panel's action "Shift+O". `SF_OPEN_SETTINGS` ships on Right Shift + S (`modDesc.xml`) and a player can rebind it. The comments now name the action. Comments only; no code changes.

## The backup refill's AI test has a bar that can fail (2026-11-21)
- [x] The BUY-mode backup refill in `installSprayerAreaHook` (issue #125) tests whether the vehicle is a hired worker before it puts the litres back and charges the farm. `spec_aiVehicle.isActive` was taken out of that test, but no bar failed when it was put back at this block, because the existing helper-buy bench drives an empty pass that never reaches the refill. `MAINT-320-backup_refill_ai_term_spec_test.lua` drives one real pass through the hook on the protection-sprayer world with a custom product (UAN32) whose catalogue entry and price are filled by the real `registerCustomSprayTypes`, not by the test (base-game FERTILIZER is in neither table in production, so it cannot reach the refill's AI test): a hired worker is charged and refilled, an unoccupied implement whose only flag is `spec_aiVehicle.isActive` is neither, and a hired worker with the helper-buy setting off is neither. `mutate_maint320.py`: 4 of 4 mutants killed (the term restored, every vehicle treated as AI, the refill never happening, the setting ignored).
- [~] Not proved: the game's own AI state flags on a real vehicle, the charge going through the game's money pipeline, or the engine's real fill type list resolving UAN32. The fill type and spray type managers are modelled, and the native sprayer does not drain the tank in this world, so the refill's +10 L is measured on an undrained tank.

## See & Spray herbicide reads the game's weed map (2026-11-27)
- [x] `SFNozzleEffects.lua`: the per-nozzle HERBICIDE decision reads the game's weed state at the probe point (`readEngineWeedState`, guarded by `getMapHasWeed()`) and falls back to Soil's pressure only when the map cannot be read. The whole-boom closing is logged once per closing, at most every 30 s, with its reason and the source of the weed reading.
- [x] Bar `MAINT-343-see_spray_herbicide_engine_weed_spec_test.lua` (33 assertions) and `mutate_maint343.py` (14 of 14 killed). The four other tests that name `SFNozzleEffects` stay green (99 assertions). Targeted runs only; the whole suite was not rerun.
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gap, not part of this change: `sfCheckFieldSeeSpraysTarget`, the field-level check for a sprayer with no nozzle nodes, still reads Soil's weed pressure only.

## One shared weed-state boundary for See & Spray herbicide (2026-11-27)
- [x] `Constants.lua`: `SEE_AND_SPRAY.WEED_STATE_WITHERED_FROM = 7`. `HookManager.installSeeAndSprayHook` and `SFNozzleEffects:sfUpdateNozzleEffectState` both read it; the nozzle path's own copy is gone. No behaviour change.
- [x] Bars `MAINT-346-weed_state_boundary_hook_spec_test.lua` (5 assertions) and group W8 of the MAINT-343 bar; `mutate_maint346.py` (5 of 5 killed) and `mutate_maint343.py` (14 of 14). The four other tests that name `SFNozzleEffects` stay green. Targeted runs only; the whole suite was not rerun.
- [~] In game: none needed, the behaviour is unchanged.
- [ ] Known gap, not part of this change: deriving the boundary from the map's own herbicide table, for a map whose weed table differs.

## Potassium leaches by soil class (#1172, proposal #1173) (2026-11-30)

- [x] `Constants.lua`: `RAIN.K_LEACH_BY_SOIL`. `SoilFertilitySystem:potassiumLeachSoilFactor` feeds the field value, the banded value-map path and the uniform path. `sf_k_soil_retention_test.lua` passes 34/34.
- [~] In game (owed): `SoilFieldInfo` on a sandy and a clay field, and K on each after some rainy days.
- [ ] Open: a HUD line for the soil class (needs a new string in every translation file). Organic matter in the K factor and clay fixation are not modelled.

## `SoilRerollUnownedFields` keeps every farm's soil (#1179) (2026-11-30)

- [x] `SoilFertilitySystem:rerollUnownedFields` tests the owner against the no-owner farm id, keeps a field whose owner cannot be read, and sends only the re-rolled fields. Bar 31/31, battery 9/9.
- [~] In game (owed): a listen server with two farms.
- [ ] Open: contract fields are still re-rolled (they are unowned). A client's per-pixel map layer updates only at rejoin. `SoilRerollFields` does not broadcast to clients.

## Precision Farming turns Soil off for the session, not the save (#1180) (2026-11-30)

- [x] `Settings:forceOffForSession` and `getPersistedValue`; `saveSettings` writes the persisted value; every explicit change door calls `noteExplicitChange`. Bar 44/44, battery 11/11.
- [~] In game (owed): save with Precision Farming on, load without it, and check `soilStatus`.
- [ ] Known risk, older than this change: a save while the sim is off writes a `soilData.xml` with no fields.

## A HUD or panel that fails to start no longer turns the mod off (#1181) (2026-11-30)

- [x] `onMissionLoaded` starts the parts one at a time; guards on the monitor's edit, layout and visibility paths. Bar 55/55, battery 18/18.
- [~] In game (owed): make one panel's `initialize` raise, then check the log, the other panels and `soilStatus`.
- [ ] Open: an on-screen message. `SoilEnable` does not start the HUD and panels mid-session.

## A soilData.xml that cannot load or be created is a failure (#1187) (2026-12-02)

- [x] Guards in `loadSoilData`, `_readSoilXMLSchemaMarker`, `saveSoilData` and `SoilFertilitySystem:loadFromXMLFile`. Bars 72/72 and 52/52, battery 18/18.
- [~] In game (owed): load a damaged `soilData.xml`, and save into a read-only folder.
- [ ] Open: a damaged file keeps CD-15 local disease in quarantine, and the next save writes over the damaged file. The two `SoilScoutingBridge.lua` fallback guards still check only for nil.

## The named disease comes from the crop in the field (#1186) (2026-12-02)

- [x] `sownCrop or lastCrop` at the three `selectDisease` callers, `HybridStrains.strainForPair` and the admin list. Bars 43/43 and 5/5, battery 21/21.
- [~] In game (owed): sow wheat after soybean, then `SoilSetDisease` and `SoilScout`, also after a reload.
- [ ] Open: pressure still builds from the last crop; an old disease can stay on a new crop; a crop destroyed with no harvest leaves the sown crop set.

## A harvest past midnight shifts the crop history one time (#1188) (2026-12-02)

- [x] `updateFieldNutrients` and `onSowing` track the crop and sowing day of the cycle; saved in `soilData.xml` and the ledger table. Bar 111/111.
- [~] In game (owed): harvest across midnight with a save and reload in between, and check `lastCrop2`.
- [ ] Open: `onMow` still sets the last crop with no shift, and two fields on one farmland share one history.

## The sprayer remap restores FillType and SprayType when the call fails (#1189) (2026-12-02)

- [x] `HookManager:installEffectTypeHook` swaps after the lookup and restores on every path. Bar 40/40.
- [~] In game (owed): a regression pass with a custom liquid (UAN32): the tank goes down, N goes up, no `HookManager.lua` error.
- [ ] Open: `inverseRemap` is not refreshed on reapply. (The `getSharedMotionPathEffect` swap now restores on an error: see the 2026-12-10 entry.)

## A pea crop counts as a legume (#1190) (2026-12-02)

- [x] `CROP_ROTATION.LEGUMES` has `pea`. Bar 21/21.
- [~] In game (owed): harvest pea after wheat and check the rotation line and the first spring day.
- [ ] Open, each a balance choice: pea has no row of its own in the harvest extraction, nutrient target and yield tier tables, and the rotation planner offers `peas`.

## Leaching pauses while the ground is frozen (#1178, proposal #1177) (2026-12-03)

- [x] New `FrozenGround.lua`, `SoilConstants.FROZEN_GROUND`, a gate at the top of `applyRainEffects`, and the state in `soilData.xml` and the ledger table. Bar 107/107.
- [~] In game (owed): the multiplayer case, and a reload with StateLedger.
- [ ] Open: skipped days count as one day; a client that joins in winter starts thawed; there is no thaw pulse; the `FrozenGround.lua` header wrongly lists sleeping as a skipped stretch.

## No credit and no drain on a tick the game processed nothing (2026-12-03)
- [x] `HookManager.installSprayerAreaHook`: returns when `hasProcessed == false`, after the overlap check and before the credit, coverage and drain guards (#1193). One debug line per three seconds per vehicle.
- [x] Bar `SF-1193-no_credit_when_nothing_processed_entry_point_test.lua` (20 assertions; development fails 11) and ten hand mutants, all killed. `MAINT-166-protection_sprayer_world.lua`: `world:tick(liters, cells, hasProcessed)`.
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gap, not part of this change: multiplayer, solid products, the AI helper in buy mode and contracts are not tested.

## Chemical durations take the suite reference month of 15 days (Time Guard #11) (2026-12-10)
- [x] `DurationScaling.lua`: reference from Time Guard, fallback 15; `Constants.lua`: `REFERENCE_DPP = 15`, counts x5, `ABSENT_DPP = 3`. Bar `SF-ref15-duration_reference_test.lua` (43 assertions), 18 of 18 mutants killed.
- [~] In game (owed): see the PR body.
- [ ] Open: should the counts stay 35/14/30/7 at the new reference (a balance change, about 5 times shorter)?
## The waterlogging kill stays above field capacity (2026-12-10)
- [x] `EstablishmentFailure:_scsFieldCapacity`, `:_mmThreshold`, `:_waterlogged`; `effectiveThreshold(field, compaction, fc)`; both call sites in `_checkEstablishingField` (field path and per-cell path) read the scale once per check.
- [x] Bar `establishment_scs_scale_entry_test.lua` (121 assertions; development fails 77) and 25 hand mutants, all killed.
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gaps, not part of this change: how much compaction and the seedbed weight matter on the mm scale (they now move the trip point by 0.0175 at most); the other readers of the moisture value with old-scale thresholds.

## Manure, slurry, digestate and compost add organic matter by the carbon that stays in the soil (#1219) (2026-12-07)

- [x] `FERTILIZER_PROFILES`: new OM for MANURE, LIQUIDMANURE, DIGESTATE (per 1,000 L), COMPOST, BIOSOLIDS, CHICKEN_MANURE, PELLETIZED_MANURE (per 1,000 kg), each with its source. `SoilSprayerInfoPanel.activeNutrientRows(profile, fillTypeName)` keeps the OM row for `OM_PRIMARY_PRODUCTS`. Bar 76/76, mutants 11/11.
- [~] In game (owed): one manure, slurry and compost pass (field value and OM map) and one 4.0x pass, development against the branch.
- [ ] Open, own items: the OM map rounds a dose below 0.0197 to 0 (`_nutrientPassStrip`); the organic AUTO rate and See and Spray hold on the OM target 5.0; `CompostManager.FEEDSTOCK_YIELD` gives slurry and digestate 0.45 L/L; three help and big-bag strings give the old OM numbers in 27 languages; gypsum OM 0.03 is now more than a compost pass.

## The StateLedger table keeps the tillage flags (2026-12-12)
- [x] `SoilFertilitySystem:getSoilStateTable` and `applySoilStateTable` carry `tilledSinceHarvest` and `noTillActive`. Bar 18/18; development fails 12. 13 mutants killed (`tools/test/mutate_t9_ledger_tillage_flags.py`).
- [~] In game (owed): a ploughed field reloaded with StateLedger installed shows no no-till credit.

## Neighbour crossing gate on the millimetre moisture scale (2026-12-10)
- [x] `NeighbourCrossing:arcConducive`: `CONDUCIVE_THRESHOLD_MM = 0.7` when the manager has `getFieldWater`, else `CONDUCIVE_THRESHOLD` 0.6 (#1249, rule 4).
- [x] Bar `SF-1249-crossing_mm_scale_test.lua` (19 rows; development fails 5), battery `mutate_sf1249_crossing.py` (14 of 14 killed).
- [~] In game (owed): no run; the effect is one comparison covered through `rollDiseaseCrossing`.
- [ ] Known gap: the value 0.7 is a balance choice (D3 on #1249).
## Soil's six non-money Time Guard accruals are declared `simulation` (2026-12-10)
- [x] `SoilMaterialDownBridge.lua` (five accruals) and `SoilScoutingBridge.lua` (one): `flowClass = "simulation"` in place of `"calendar"`. No other line of logic changes. Precondition of Time Guard #15 (decision 3 on #14).
- [x] Bar `SF-accrual-classes-simulation_entry_test.lua` (39 assertions, three Time Guard models: development, #15, v1.0.0.0) and 14 hand mutants, all killed.
- [~] In game (see the PR body for the run with the #15 build).
- [ ] Known gap: multiplayer.
## One farm-of-record helper; the reroll keeps a field under a contract (proposal #1246, 2026-12-10)
- [x] `src/FarmOfRecord.lua`: `forFarmland`, `forPosition`, `forField` return farm id, reason (`owned`, `contract`, `finished`, `offered`, `none`, `notFarmland`, `unknown`) and the mission. Read only; no local farm id, no farm 1 default.
- [x] `rerollUnownedFields` asks it: a field with a running or finished, undismissed contract is kept (T18); an offered contract and plain open land are re-rolled; an id the map does not know is kept.
- [x] Bar `FarmOfRecord_spec_test.lua` (53 assertions) and 23 hand mutants (`mutate_farm_of_record.py`), all killed.
- [~] Draft until the decisions on #1246 are made. Not proved: the game itself, client reads, the dismiss path.
## AUTO works a field edge, and a helper stops only after 10 m of refused travel (#1225) (2026-12-10)

- [x] `TargetFootprint.witness` accepts off-field edge cells up to 10 percent of the core cells and returns `fieldCells`. `TargetApplication.updateGuard` stops a helper after `HELPER_STOP_DISTANCE` (10 m) of counted and paused travel, with no field ground under the boom as a neutral cycle. Bars and a 35 mutant battery as in ROADMAP.md.
- [~] In game (owed): a corner or an angled field end on a normal field, with a helper (the base AI may keep the boom down with more than 10 percent off field).
- [ ] Open: off-field ground of another farmland at the edge (own land on a second farmland, buyable unowned land) still refuses. An off-field gap inside a field on the field's own farmland (a pond, a tree island) is dosed and charged like a verge, up to 10 percent.
## Traffic bruise gate on the millimetre moisture scale (#1249) (2026-12-10)

- [x] `SoilFertilityManager:_trafficWetnessThreshold` and `TRAFFIC_DRAG.MM_WETNESS_THRESHOLD` 0.65, used by `_maybeWriteTrafficDrag` only. Bar 24 assertions (development fails 6); 15 mutants, all killed.
- [~] In game (owed): the TESTING row for this PR, with Seasonal Crop Stress water part A.
- [ ] Open: on the millimetre scale the rain-scalar fallback (a field SCS does not track) also needs 0.65; the other #1249 rules are separate PRs.
## Yield follows each crop's own N, P and K targets (#1196, yield rule) (2026-12-06)

- [x] `SoilFertilitySystem.cropTargetRow`, `yieldThresholds`, `_nutrientPenalty` (the name and arguments of #1200), `_readLiveCrop` (as #1200), `_standingCropName`, `nutrientNeedLevels`. `getFieldInfo` returns `needLevels` (with the row they come from) and `exact`. `_vmComputeUrgency` and `_vmDisplayValues` take the field id. The console forecast, the advice screens and the field detail dialog read them.
- [x] Two existing tests changed their numbers, not their intent: `yield_test.lua` (25 % below the crop's own threshold) and `RSF-F219-handful_ph_grain_spec_test.lua` (fixture P 45, so the field has no other need).
- [~] Owed: ship with the target-table change of #1196 in one release; rebase against #1200 (soybean and pea N) when one of the two merges.
- [ ] Known gaps: the PDA farm averages keep the fixed levels; a client does not have `sownCrop`; the critical-field alert tests ownership with the local player's farm (existing).
## Disease carry-over (#1210) (2026-12-06)

- [x] `src/carry/HostStep.lua`: the host read, `_hostStep` (start at half living, end at a quarter, deferred by a cut since the last pass), the shared month clock, the worked share per tillage class (the hooks pass the class; the weeder adds nothing), save and load.
- [x] `src/carry/DiseaseCarry.lua`: records, decay, burial, the inoculum term, naming, the level rule, the fungicide gate, the planner, the dialog line; `SoilConstants.DISEASE_CARRY`; eight keys in every language file.
- [~] In game (owed where the PR says so): the TESTING row for this PR.
- [ ] Open: CD-15 step 2 adopts the host step and the records (maintainer decision D2); the farmland pixel filter on the host read; a client sees only the largest scouted record in the planner.
## Soybean, pea and beans leave nitrogen (2026-12-04, #1203)
- [x] `LEGUME_N_BALANCE`: net N factors, a credit of 1.5 per spring period (each day pays 1/daysPerPeriod of it), 4.5 in all, green bean weight 0.5. `legumeCreditHa` and `legumeCreditRate` saved in `soilData.xml` and the StateLedger table; `legumeCreditHa` synced.
- [x] In game (single player, automated A/B): soybean and wheat strips with a real combine, a forced green bean harvest, alfalfa history, two springs.
- [~] In game (owed): multiplayer with a second machine; pea, bean and green bean harvests with a real harvester; save and load in game.
- [ ] Known gaps, not part of this change: the forage legume credit and mower removal (alfalfa, clover, luzerne), the two N scales (fertilizer and harvest), coarse soils (some extension services give no legume credit on sands).
## The scouting fallback save and load use the XML handle the engine gives (2026-12-11)
- [x] `SoilScoutingBridge.saveFallback` and `loadFallback` use the global XML calls on the number handle (bar 30 assertions, 16 of 16 mutants killed).
- [~] In game (owed): save and reload with StateLedger absent, and check `sfSpatialScouting.xml` is written and the mask returns.
- [ ] Known gap, not part of this change: multiplayer; no migration is needed because the old fallback never wrote a file.
## 2026-12-08: one AUTO pass doses each soil pixel one time (#1230)

- [x] `TargetApplication`: `footprintCells`, the strict read, the baseline write and the nutrient write run per pixel. The 5 cm re-prime is removed. A held result forces no send and `publish` sends the last outcome. `usagePerMin` follows the swept ground. `SFNozzleEffects.isApplying` reads a held result.
- [x] In game: one straight, one slow and one 30 degree AUTO pass, UAN32 on owned wheat.
- [~] In game (owed): multiplayer client nozzles, hired helper, other products, contract and unowned land.
- [ ] Known gap: one dose follows frame time against distance (as on `development`).
- [ ] Known gap: if AUTO stops between two pixel rows, that strip keeps the game's sprayed state and is not charged. AUTO still rounds each write down to a whole map step. A modded sprayer that works in reverse doses the reversed ground again.
## 2026-12-08: nitrogen fertilizers use one scale (#1205)

- [x] `SoilConstants.N_KG_PER_POINT` and `N_CONTENT` give the eight N coefficients; `burnN` keeps the dry form's over-rate burn on liquid urea and liquid AMS; rates, the three price channels, the shop text in 27 files and the README line follow.
- [x] In game: points, litres and money for each product at 1.0x; a save made before the change; a second tank (a copied tank unit).
- [ ] Known gap (#1230): AUTO with UAN32 used 559 L per hectare against a 1.0x rate of 185 (292 against 60.8 before this change).
- [~] Owed: multiplayer, a dedicated server, contract fields, a real two-tank sprayer.
- [ ] Known gap: compounds (MAP, DAP, STARTER, POLIFOSKA, base fertilizer), organics and the harvest removal are not on this scale. A move to a different `N_KG_PER_POINT` also needs the burn reference and the shop texts.
- [ ] Known gap (FertilizerDepot): its dialog reads a price field the engine does not set, so it can buy a cheap liquid N shop tank back at a profit; its hall margin on UAN grows.
- [ ] Known gap: a second tank drains the driving tank's litres, so a second tank behind UAN or anhydrous now drains 3 to 5.5 times as fast.
## Option-Scaling profile read (2026-12-12)
- [x] `GrowthBlock:_readProfile`, `GrowthCredit:_readProfile`, `ZoneYield:_readProfile`: `pcall(OptionScalingResolver.readProfile, hub)`.
- [x] Bar `read_profile_argument_test.lua` (38 assertions; development fails 16) and battery `mutate_read_profile_argument.py`.
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gap, not part of this change: `SpatialNutrients:severityMult` looks the resolver up as `g_currentMission.optionScalingResolver` or a global that neither this mod nor SettingsHub sets, so the water-driven rates still ignore the dial.
## SoilDisable stops the whole mod (2026-12-11)
- [x] Gates on `settings.enabled == false` in the Time Guard `onSettle` bodies (`EstablishmentFailure`, `ViabilityMask`, `GrowthCredit`, `SoilMaterialDownBridge` x5, `SoilScoutingBridge`, `CompostManager` and its fallback clock), in `HookManager` (`modSwitchedOff`: rate multiplier, section sensor, See and Spray, variable rate, overlap prevention) and in `DogEarlyWarning:update`.
- [x] Two bars (82 assertions; development fails 20) and 26 hand mutants, all killed.
- [~] In game (owed): disable mid-session with Time Guard installed across a day change, then a sprayer pass; multiplayer.
- [ ] Known gaps, not part of this change: the target application hooks, the section state preserver and the sprayer overlap gate were not changed for this switch; a hay or yard ladder entry waiting for resolution stays unresolved while off.
## The scouting mask delta line is a debug line (2026-12-11)
- [x] `SoilScoutingBridge.sendFarmDelta`: `SoilLogger.debug` instead of `SoilLogger.info` (#1241). Bar `SF-1241-mask_delta_log_test.lua` (11 assertions; development fails 4). Twelve hand mutants, all killed.
- [~] In game: single player with two fake teammate connections; real multiplayer is not tested.
## 2026-12-10: `soilStatus` is a console command
- [x] `SoilSettingsGUI:registerConsoleCommands` registers `soilStatus`; `soilStatusText()` in `src/main.lua` builds the report that `soilStatus()` prints. Bar `sf_soilstatus_console_test.lua` (development fails 9 of 13), 13 mutants, all killed.
- [~] Not proved: multiplayer client against a dedicated server.
- [ ] Known gap, not part of this change: `soilEnable` and `soilDisable` are also only global functions, and `soilfertility` has both a global and a registered command.
## The per-square yield capture runs at the growth step (#1206) (2026-12-10)

- [x] `ZoneYield` keeps a wait list for farmlands whose plan is missing or stale at the step (`_serveWanted`), asks `ViabilityMask:startPass` at most 4 times for a farmland, and queues the capture when the plan is current; a drifted job re-enters the list. `ZoneYield:limitedScalar` limits the field-average value to 0.70 to 1.15 when a capture is in force; the cutter fallback and `getFieldInfo.yieldEfficiency` both use it.
- [x] Bar 88/88 (development fails, see the PR), 19 of 19 mutants killed.
- [~] In game (owed): see the PR body. Multiplayer client forecast is not synced.
- [ ] Open: a client's forecast does not show the limit (receipts are server state). The share of cut steps that use the spatial value was 22% to 27% in the report and its cause is untested.
## Material wetness reads the real forecast day, with no climate fill (2026-12-10)
- [x] `MaterialWetness:readRainToday` reads `getForecastDayRain(0)` and falls back to `getEffectiveRain(0)` only when Weather Guard has no day reads. Bar `SF-WG12-material_wetness_day_read_test.lua` (42 assertions), battery 13 of 13 killed.
- [~] In game (owed): see the PR body.
- [ ] Known gap, not part of this change: a day read taken after the day began covers only the rest of the day (`coveredHours` below 24); the accrual runs at the day change, so this shows only on a catch-up or a load mid-day.
## Organic transition fallback month is 15 days (Time Guard #11) (2026-12-10)
- [x] `OrganicCertification:getTransitionDays`: the no-Time-Guard month is 15 days, the suite reference. Bar `SF-ref15-organic_fallback_test.lua` (13 assertions), 13 of 13 mutants killed.
- [~] In game (owed): none run; the Time Guard absent case is the only one that changes.
## The shared motion path backup lookup restores the effect's fill type when the retry fails (2026-12-10)

- [x] `HookManager:installEffectTypeHook`: the retry of `origGetShared` runs in `pcall`; the custom index is written back before the error is raised again. Bar `SF-motionpath_retry_restore_test.lua` (34 rows; development fails 6) and 13 hand mutants, all killed.
- [~] In game (owed): a regression pass with a custom liquid (UAN32): the spray visual shows, no `HookManager.lua` error.
- [ ] Open: `inverseRemap` is not refreshed on reapply (see #1189).
## The walked-mask own-file fallback rejects an XML handle of 0 (2026-12-10)

- [x] `SoilScoutingBridge.loadFallback` and `saveFallback`: `xmlFile == nil or xmlFile == 0` returns with one warning line. Bar `SF-scouting_zero_handle_test.lua` (30 rows; development fails 10) and 17 hand mutants, all killed.
- [~] In game (owed): not reachable in a normal save (see the PR).
- [ ] Known gap, not part of this change: nothing calls `saveFallback`, and both fallbacks call methods (`xmlFile:getInt`, `xmlFile:createChild`) on what the engine returns as a plain number handle. Whether that works in the game is not checked.
## The organic matter map keeps a pass smaller than one raw step (2026-12-10)

- [x] `_nutrientPassStrip` spreads the organic matter dose over the pixels of the pass (error diffusion, the remainder carried in `field._nutrientPass.omRemainder`); `_addOMStripBanked` keeps the sub-step part of the two OM strip writes with no pixel loop (`field._omMapBank`, not saved).
- [x] Bar `SF-OM-map_sub_step_pass_test.lua` (development fails 14 rows) and 15 hand mutants, all killed. The SF-2m bar takes one raw step either side for OM and 3 dot calls.
- [~] Known gap, not part of this change: N, P and K doses under half a raw step are still rounded away, and pH has its own writer. Their doses today are tens of steps.
## The P and K targets on stubble follow AUTO's build window (part of #1227) (2026-12-09)
- [x] `SoilFertilitySystem:getFieldInfo`: when the fruit at the field centre is cut or withered (`TargetFootprint.isLivingCrop`, shared with the AUTO witness) and the crop has a target row (`targetApplication:cropKeyForDesc`, the witness's crop key), `cropTargets` is `SF73_BARE_BUILD.targets`. Bar 16/16; development fails 7.
- [~] In game (owed): potato and wheat stubble on an owned field, then a growing potato; the cyan ticks of the field box and the rate panel.
- [ ] Open, the rest of #1227: the N line on stubble still shows the default row's N (50) although AUTO never doses N there. Option: leave N out of the stubble targets. Every reader checked handles a missing N; the map tooltip N row would then read "No data: <crop>" (`SoilMapOverlay.lua:1383`).
- [ ] Open: `getCropNutrientRelationship`'s field report (`TargetApplication:fieldCropKey`, no cut or withered test) still names the harvested crop on stubble (readers: `RfPdaSoilPanel.lua:909`, FarmTablet, DairyCore, SeasonalCropStress).
- [ ] Open: `SoilMapOverlay.lua:1369` labels the value "Target (<crop>)" while on stubble it is now the build window. FarmTablet (`SoilNutrientApp.lua:345`, `:906`) reads `cropTargets` too, so its targets follow this change.
- [ ] Open: a tilled field with no fruit still shows the last crop's row (`sownCrop or lastCrop`); the build window shows with the pre-plant build setting off; a crop drilled into stubble shows the build window until the drill reaches the field centre.
## The AUTO helper stop on ground with no crop says unplanted ground (#1207) (2026-12-09)

- [x] `TargetApplication.lua`: a second AI message class, `SoilTargetBareGroundAIMessage`, registered after the boundary class; `stopHelper` picks it when the reason a player surface names (`C.primaryReason`) is `BARE_GROUND`. The fallback host notice follows the same choice. Two new keys in all 27 translation files. Bar rows E6.5 to E6.20 and 12 of 12 mutants killed. The helpers are `TA` fields, not file-level locals, because the test runner's joined chunk is at Lua's 200 local limit.
- [~] In game (owed): the TESTING row for this PR, and a client in multiplayer reading the second class index.
- [~] Owed: native review of the machine-translated lines (26 files, two keys each).
- [ ] Known gap, not part of this change: the other refusals (crop boundary, no growing crop, field boundary) still share the general line.
## AUTO no longer stops a Courseplay planter or fertilizing cultivator with a full tank (#1228) (2026-12-08)
- [x] `TargetApplication`: `isGroundTool` (a sowing machine or a cultivator) is outside target mode; the two class refusals are gone. `SoilHUD:buildTargetView`: no waiting block for these machines on a client.
- [x] Bar: E15, C10, C11; two mutation batteries, 7 of 7 killed. E7.1, E7.2, E7.7 and E7.8 asserted the old rule and are removed.
- [x] In game: a Courseplay planter with AUTO on, "helper buys fertilizer" off, own field: 14 pass 0 fail (`development` 12 pass 2 fail).
- [~] In game (owed): a drill, a fertilizing cultivator, a game helper, "helper buys fertilizer" on, contract land; multiplayer.
- [ ] Known gap, not part of this change: nothing produces `SOWABILITY_UNKNOWN` or `CULTIVATION_NO_TARGET` now, and `primaryProgress` can only return false. A product Soil refuses to apply at all still gets `sprayFillLevel = 0`, and Courseplay stops that job.
## Variable rate weights use the full range again (#1226) (2026-12-07)

- [x] `SoilSensorManager:clearSectionRates(vehicleId, source)` returns the cleared table when the same product (`source`, the fill type index) stored it. `installVariableRateHook` and `installSeeAndSprayHook` blend from that table. A section with no value takes the new rate.
- [x] `SoilSensorManager:getCurrentSectionRates(vehicleId, source)`: the rates stored on this tick (`g_currentMission.time`) for this product. `installSprayerAreaHook` reads only these. A section with no weight takes the mean of the stored weights. A second tank gets even shares. `SoilVariableRatePanel` draws a section with no weight at that mean.
- [x] Each hook clears the rates under its own id when the Variable Rate setting is off, when See and Spray's graduated rate is off, and when a See and Spray product meets rates of another product. On a trailed sprayer with a product that is not a See and Spray product, rates See and Spray left under the sprayer's id stay in the table; the area hook ignores them, but the panel (which reads the table at draw time, outside the tick) can still draw them.
- [ ] The area hook keys on the fill type it resolves from the tank; the hooks key on `wap.sprayFillType`. Where the two differ, the shares are even (no weights).
- [x] Bars `SF-section_rate_blend_spec_test.lua` and `SF-section_rate_weight_share_test.lua`, battery `mutate_sf_section_rate_blend.py` (counts in the PR).
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gap, not part of this change: the Variable Rate key switches the sprayer's own id (`onVariableRateInput`), but `installVariableRateHook` checks the root vehicle's id. So on a trailed or mounted sprayer the Variable Rate hook returns early and stores no weights. The See and Spray graduated rate uses the sprayer's id throughout and works there.
- [ ] Known gap: the blend runs once per tick and does not use `dt`, so a step change settles in 10 ticks at any frame rate.
## Tillage pays the residue credit once, only for the stubble it works (#1211) (2026-12-06)

- [x] `HookManager.lua`, section "Residue count": the residue count (start and end of each tool tick, the union of the work areas, cut-state fruit on harvested ground with raw ground values). `onPlowing`, `onCultivation`, `onSowing` and `onStripTill` take a residue area; `RESIDUE_INCORPORATION` is one OM amount. Bar 108/108, mutants 35/35.
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gaps: the plough's count reaches about 75 % of the stubble it clears; mulched stubble pays nothing (three routes in #1211); at a field edge where the tool's root is off the field, that tick's residue is lost; wheel tracks in a ripe crop count as stubble.
## A harvest resets the pest pressure one time, not on each cut (2026-12-06)

- [x] `onHarvest` applies `HARVEST_RESET_FRACTION` only while `pestHarvestResetDone` is clear and then sets it; `onSowing` clears it beside the #598 freeze clear; saved in `soilData.xml` and the ledger table. Bar 39/39, mutants 14/14.
- [~] In game (owed): the single-player A/B cases (queued) and multiplayer.
- [ ] Known gaps: no sowing through the hook between two harvests gives no reset; two fields on one farmland share one reset; a headland cut over a neighbouring farmland spends its reset early; a seeder on the same farmland during the harvest clears the flag, so later cuts reset again.
## Player tools follow standing soybean and pea (#1192) (2026-12-06)

- [x] `HookManager.nExemptAtWorld(x, z)`: `NExempt.isStanding` on the fruit and growth state at a world point. Smart Sensor and variable rate call it at the section centre; See and Spray pass 3 calls it at the read point, through `SFNozzleEffects.nExemptAt`, after every other criterion.
- [x] `calculateAutoRateIndex` reads `fieldData.nitrogenExempt`: N leaves the weights; an N-only product returns nil, so `updateAutoRates` holds the index.
- [~] Owed: multiplayer and a dedicated server.
- [ ] Known gaps: a wheel track inside the crop reads as cut (state 9), so a See and Spray nozzle in line with a track can open; on a half-cut field the screens (field-centre flag) and the tools (per point) can disagree; variable rate weights are stored under the root vehicle id and read under the sprayer id, so a trailed or mounted sprayer does not use them (not part of this change).
## Seven crop soil targets follow the extension guides (#1196, target table) (2026-12-06)

- [x] `CROP_NUTRIENT_TARGETS`: potato K {35, 50}; sugarbeet N {35, 55}, P {25, 40}, K {25, 40}; soybean, peas and beans K {25, 40}. The comment above the table gives each source. Bar 72/72, mutants 14/14.
- [~] Owed: ship with the yield change of #1196 in one release.
- [ ] Known gaps: a full beet harvest removes more K than the new target, so K clamps at 0 after one harvest (removal scale); beetroot, carrot and parsnip have no row and read `default`.
## Rain and irrigation leaching on game time (2026-12-04, #1201)
- [x] `SoilFertilitySystem:onEnvironmentUpdate`: leach time = `dt * timeScale / LEACH_REFERENCE_SPEED` (30), 0 while paused (`_leachTimeFactor`, `_effectiveTimeScale`). The irrigation window adds leach time each frame and also fires after one game hour. `applyRainEffects` is unchanged.
- [x] `_leachMonthFactor`: above `LEACH_FULL_DAYS_PER_MONTH` (15) days per month, times `15 / daysPerPeriod`.
- [x] Two bars (49 and 36 assertions), 23 of 23 mutants killed, one version dialog entry (three lines).
- [x] In game (single player): rain, irrigation, sleep, a slept year at 1 day per month, the change to 28 days per month, pause; A/B against development.
- [~] Owed: multiplayer (client time scale during the server's sleep), dedicated server. Not run on a second machine.
- [ ] Known gaps, not part of this change: N loss does not depend on the N in the soil; the pH drop from rain is high from 3 days per month, and below that the daily pH drift is larger than it; the irrigation coefficient is not calibrated; short months add no irrigation leaching; a later season rule must know that the short-month fill (#740) already adds the rain.

## Rain and irrigation leaching on the server only (2026-12-12)
- [x] `SoilFertilitySystem:applyRainEffects`: returns when `g_server` is nil (one line, after the settings check).
- [x] One new bar (11 assertions) and 13 of 13 mutants killed; seven older leach bars set `g_server = {}` at the top.
- [~] Owed: a real multiplayer session (a client that joins during rain, and the next sync).
- [ ] Known gap, not part of this change: the server's leach is not broadcast per frame, so a client sees it at the next field sync (a harvest, a fertilizer event, a load). A leach sync is a design choice for the maintainers.
- [ ] Known gap, not part of this change: other per-frame or daily writes on a client were not audited here (the leach is the only one covered).
## Pests fall without a host crop; part of them carries over (SF-A3 pest carry-over, stacks on #1210) (2026-12-06)

- [x] New `src/carry/PestCarry.lua`: host end, host start, level rule, decay, tillage factor by tool class, mulcher class (`TILL_CLASSES.mulch`), insecticide gate. `SoilConstants.PEST_CARRY`. The pest block of `_processOneDailyField` reads the host step's event record. `onHarvest` keeps no pest reset. The flat pest tillage reductions are removed. Bar 111/111.
- [x] Saved in `soilData.xml` and the ledger table; synced after `fieldEverScouted` in the three field streams and the bridge.
- [~] Owed: multiplayer on two machines (the dialog line on a client).
- [ ] Known gaps: NPCFavor's pest treatment calls `applyNamedFungicide` with `INSECTICIDE` and fails; the SF-19 pest cell spread adds 8 points a day with no month scaling; in-season pest growth (the next change).
## Pests grow in season and cost yield by the season's damage (#1216) (2026-12-07)

- [x] `SoilConstants.PEST_GROWTH` (engine calibration); `_pestGrow`, `_pestSpray`, `_pestKeepNow`, `pestKeepAtCut`, `_pestYearStep`, `_pestTempSnapshot`, `_pestRescaleCells` in `SoilFertilitySystem.lua`; the cutter wrapper multiplies by the pest keep; the pest block is out of `_yieldModifierFromNutrients`. Another group's carry-over is `pestGeneralist` (`src/carry/PestCarry.lua`). Saved in XML and the ledger table; `pestDamagePct` and `pestOutlook` in the three field streams and the bridge. Seven new keys in all 27 translation files.
- [x] The old tier growth, season and crop tables, the rain bonus, the 30-day season-scaled residual and the insecticide point subtraction with its daily cap are removed. The multi-tank coverage hold carries the active tank's product name.
- [~] In game (owed): the TESTING row of the PR; no run yet.
- [ ] Open: no resistance build-up from repeated sprays; one generic natural-enemy term; air temperature for soil pests; a new save has no pest history; a skip longer than 10 days loses the extra days (`MAX_DAILY_CATCHUP`); the code stays in `SoilFertilitySystem.lua` (150 test files load it).

## Sidecars without StateLedger (2026-12-11)
- [x] Mask, compost batches and Water Record have an own file (bar 52 assertions, 22 of 22 mutants killed).
- [~] In game (owed): save and reload with StateLedger absent; check the three files are written and the state returns.
- [ ] Known gaps, not part of this change: `lastUpdateMonotonicDay` is still not saved; `saveSoilData` is still callable from the console and the settings screen outside the career save, and now writes these three files too.

## The no-rain leach starts at field capacity on the millimetre scale (2026-12-12, #1244)
- [x] `applyRainEffects` reads `getFieldWater(fieldId).fieldCapacity` once per field on a real day; `RAIN.IRRIGATION_LEACH_FIELD_CAPACITY_DEFAULT` (0.8) when the read gives nothing; 0.55 when Seasonal Crop Stress has no `getFieldWater`.
- [x] Bar `SF-1244-leach_field_capacity_entry_test.lua` and 16 hand mutants, all killed.
- [~] In game (owed): the TESTING row for this PR.
- [ ] Known gaps, not part of this change: the rain-day amplifier (kept by D3) reads the millimetre moisture; `IRRIGATION_RATE_LEACH_REF` (0.018) on the filled-day path needs its own check after part A merges; the time basis of the leach (#1201, #1202).
## The bale hooks and every early hook are undone when the mod unloads (2026-12-12)
- [x] `HookManager.installBaleBirthHook`, `installBaleDeleteHook` and `installBaleStorageFrame` write a row each. `uninstallAll` runs on any manager that holds rows or a client-join listener, not only after `installAll` finished.
- [x] Bar `SF-T7-hook_cleanup_spec_test.lua` (46 assertions; development fails 6 and then stops on a nil row) and 14 hand mutants, all killed.
- [~] In game (owed): unload and reload the mod in one session and read the wrapper depth.
- [ ] Known gap, not part of this change: a hook installed outside `HookManager` is not looked at.

## Soybean and pea lose no yield to low soil N, and the Soil screens stop asking for N (#1192) (2026-12-06)
- [x] `Constants.lua`: `SoilConstants.N_EXEMPT_CROPS = { soybean, pea, peas }`. `src/NExempt.lua` (new, sourced after Constants): `isExemptCropName`, `isExemptFruitIndex`, `isStanding`. Not `CROP_ROTATION.LEGUMES`, which also holds green beans, field beans and the forage legumes.
- [x] `SoilFertilitySystem:_nutrientPenalty(cropName, n, p, k, tierOverride)`: the one N/P/K penalty, N deficit 0 for an exempt crop, average over three. `_yieldModifierFromNutrients`, `computeYieldModifier`, ZoneYield's baseline and capture, `getFieldInfo.yieldEfficiency` and the console forecast call it.
- [x] `computeMowerYieldModifier(fieldId, fruitTypeIndex, outputFillTypeIndex)`: an exempt input fruit counts N as 0 on every output; its own tier only for its grain windrow (`<FRUIT>_CUT`), the tolerant tier for STRAW and any other output.
- [x] `ZoneYield`: save marker `#legumeNExempt` (XML and the StateLedger table). A block without it reopens READY soybean and pea receipts to PENDING; FROZEN receipts and other fruits are left alone.
- [x] `SoilFertilitySystem`: `_readLiveCrop(fieldId)`, `_nitrogenExemptFor(fruit, state)`, `isNitrogenExemptNow(fieldId)`; `getFieldInfo` returns `nitrogenExempt`; N status "Good", no N term in FERT, `getFieldUrgency` N deficit 0; `_vmComputeUrgency(field, fieldId)` and `_vmDisplayValues(field, fieldId)`.
- [x] `TargetApplication:getCropNutrientRelationship`: N "IDEAL" with `exempt = true`.
- [x] UI: `SoilHUD`, `SoilSprayerInfoPanel`, `SoilMapOverlay`, `SoilPDAScreen`, `RfPdaSoilPanel`, `RfPdaSoilMerge`, `SoilTreatmentDialog`, `SoilTreatmentRates`, `SoilFieldDetailDialog`, `SoilGuideDialog`, `SoilSettingsGUI`. None keeps a crop list. Keys `sf_n_fixed_by_crop`, `sf_treat_n_not_needed`, `sf_pda_target_n_not_needed`, `sf_guide_p3_23b`.
- [x] `tools/test/lua/prelude.lua`: `setXMLBool` / `getXMLBool` (nil for a missing path, as the engine).
- [~] Owed: a multiplayer client read of the flag.
- [ ] Known limits: one read point per field (the screens change back when the centre is cut); in growth mode off a sown crop never leaves state 1, so it is never exempt; the N map layer colours do not change; a merged PDA block's PRODUCTS plan is the lead field's; after a load of an old save, the captured yield layer keeps its old cells until the next capture (the cutter does not read them for a reopened receipt).
- [ ] Known gaps, not part of this change: N removal at a soybean or pea harvest is unchanged; pea has no row in `CROP_EXTRACTION`. AUTO, the player tools and FarmTablet come in their own pull requests; until they merge, AUTO and the legacy rate still size a dose on N.

## Rate keys only with a fertilizer applicator (2026-12-13)
- [x] `SoilFertilityManager.lua`: `SoilFertilityManager.hasPlayerApplicator()` (the driven vehicle, then its attacher-joint tree, as `SoilHUD:getCurrentSprayer`); `SF_RATE_UP`, `SF_RATE_DOWN`, `SF_TOGGLE_AUTO` and `SF_VARIABLE_RATE` in `SF_VEHICLE_SPECS` take presence tests: `SoilFertilityManager.rateKeysPresent` (calls it) for the first three, `SoilFertilityManager.variableRateKeyPresent` (calls the new `hasSensorVehicle`, the lookup of `onVariableRateInput`) for variable rate. A class field, not a file local, because the offline bench chunk is at Lua's 200-local limit.
- [x] `RSF-F201-soil_input_context_test.lua` seats its player in a sprayer, so its full cab set count holds.
- [x] `SoilFertilityManager:_updateRateKeyPresence` (called from `update`): twice a second it compares the two answers with the ones the last rebuild registered (kept by the presence tests) and, on a difference, calls `requestActionEventUpdate` on the root vehicle once for each wanted set. Not for a passenger (`getIsEnteredForInput`), and a set whose action is missing from the modDesc is left out of the comparison. The engine rebuilds the VEHICLE context on entry, detach, a selection change and the attach of a lowerable implement (its lower action), but not on the attach of an implement that needs no lowering while the selection stays.
- [x] One new bar (53 assertions) and 26 of 26 mutants killed.
- [~] Owed: in game, attach and detach a spreader with the key help open; multiplayer client.
- [~] Owed: an in-game attach of a spreader to a tractor whose selection does not change, with the key help open.
## Active Map Layer option labels from the map's layer keys (2026-12-13)
- [x] `SoilSettingsPanel.lua`: `mapLayerLabelKeys()` builds the `activeMapLayer` option list from `SoilMapOverlay.LAYER_KEYS[0..12]`; the middle label of a multi option is drawn with `labelW` as its fit width; the range comment says 0 to 12.
- [x] One new bar (20 assertions) and 14 of 14 mutants killed.
- [~] Owed: an in-game look at the panel with the Yield and Organic status layers.
- [ ] Known gap, not part of this change: the keys `sf_layer_1` to `sf_layer_12` stay in the 27 language files with no reader.
## Soil Monitor, rate panel and work trails follow the game HUD (2026-12-13)
- [x] `SoilHUD:draw`: returns while `g_currentMission.hud:getIsVisible()` is false, outside edit mode (covers the monitor, the rate panel and the work trails).
- [x] `SoilMapOverlay:onDrawMinimap` (the fallback centroid dots): returns while the HUD is hidden.
- [x] `SoilMasterHUDBridge.drawCabTools` (MasterHUD hide-all): the rate strip it draws follows the game HUD too, outside edit mode.
- [x] One new bar (18 assertions) and 17 of 17 mutants killed.
- [~] Owed: an in-game check with the HUD hidden in a sprayer.
## Version dialog names the Read the Dirt action (2026-12-13)
- [x] `xml/gui/SoilVersionDialog.xml`: the Read the Dirt Explore line names the action, no chord.
- [x] Two comments that gave Shift+G as the default are corrected (`SoilVersionDialog.lua`, `SoilFertilityManager.lua`).
- [x] One new bar (8 assertions) and 13 of 13 mutants killed.
- [ ] Known gap, not part of this change: the Explore column is English-only XML; `SoilLiveHint.ACTION_KEYS.SF_HANDFUL` still names G, which only matters for an old changelog line.
## Crop-biomass probe skips idle tools (perf, 2026-12-12)

- [x] `HookManager:_anyWorkAreaActive(veh)`; the probe returns after resetting its stash when it is false. A tool whose work areas cannot be asked is sampled as before.
- [x] Bar `sf_perf_biomass_probe_idle_test.lua` (position and density reads counted); battery `mutate_sf_perf_biomass_probe_idle.py`.
## Rain leach once a second (perf, 2026-12-12)
- [x] `onEnvironmentUpdate` sums the leach time and the leach-time weighted rain scale per frame and calls `applyRainEffects` once per `SoilConstants.RAIN.RAIN_LEACH_INTERVAL_MS` (1000 real ms), once per `IRRIGATION_LEACH_MAX_GAME_MS` of game time, and when the rain ends (`_flushRainLeach`).
- [x] Bar `sf_perf_rain_leach_batch_test.lua` (pass counts and totals against the per-frame calls); battery `mutate_sf_perf_rain_leach_batch.py`. `sf_leach_game_time_test.lua` closes the open window before it reads the total.
- [~] Owed: multiplayer; other maps.

## 2026-12-12: mineral phosphorus on a compressed scale (#1263)

- [x] The eight mineral P coefficients (MAP, LIQUID_MAP, DAP, LIQUID_DAP, POLIFOSKA, FERTILIZER, LIQUIDFERTILIZER, STARTER) are 0.27 of the old value. One 1.0x MAP pass adds 25 points = 15 ppm, was 92.6 = 55.6. Real pass about 5.9 ppm (Iowa State PM 1688, Ohio State BMP fact sheet: 20 kg P2O5 per ppm), so the game pass is 2.6 times real on purpose.
- [x] N and K of every product, organic P, harvest removal, rates and prices are unchanged. The AUTO weights move (P is a smaller share of FERTILIZER and POLIFOSKA); the target dose for MAP is 270 kg/ha per 30 point P need.
- [x] Bars: `SF-1263-phosphorus_scale_spec_test.lua`, `SF-1263-phosphorus_auto_rate_spec_test.lua`; `mutate_sf1263_phosphorus_scale.py`.
- [x] The cab panel's trace-nutrient rule is 20 % of the largest (was 8 %), so MAP, DAP and POLIFOSKA show the same rows as before; their N is now 10 to 18 % of P.
- [~] Not fixed here: potassium has the same problem (own proposal); organic P has no source.

## 2026-12-13: every spray route reports its input to organic certification

- [x] `src/SoilFertilitySystem.lua`: `_reportOrganicInput`; `onHerbicideAppliedDirect` takes the product name (4th argument); `onInsecticideAppliedDirect` and `applyNamedFungicide` call it. `src/hooks/HookManager.lua`: both herbicide call sites pass the fill type name.
- [~] Owed: multiplayer; a real herbicide on a vehicle in game.

## 2026-12-15: getFieldConditions, one read of the ground state (#1252, decision R-144)

- [x] `src/FieldConditions.lua`: `SoilFertilitySystem:getFieldConditions(x, z)` returns `{ fieldId, mm, tawMm, fieldCapacity, aboveFcMm, frozen, compaction, sources }`, reached through `g_currentMission.soilFertilityManager.soilSystem`. `mm` and `tawMm` pass through from Seasonal Crop Stress `getFieldWater`; `aboveFcMm` is `max(0, mm - tawMm)`, derived here. Anything without a source is nil. A point outside a field is nil and creates no field. A client answers from local data or nil; no sync. Console command `sfFieldConditions [x z]`. No Soil rule reads it.
- [x] Bar `SF-1252-field_conditions_test.lua`; battery `tools/test/mutate_1252_field_conditions.py`.
- [~] Owed: compaction pixels on a client (not verified); a read of a real field in game.

## 2026-12-15: the growth hold and the growth credit are switched off (#1198)

- [x] `src/GrowthBlock.lua` and `src/GrowthCredit.lua`: `WRITES_ENABLED = false`; `isLive()` returns false while it is not true. The SF-53, SF-78 and SF-1128 bars set it on to keep testing the machinery.
- [ ] Known gap: if an effect is ever kept, replace the write with the row-run `DensityMapModifier` write (one parallelogram per row run, BETWEEN filter), and clear the credit banks first.
- [~] Owed: multiplayer; an old save with an envelope or banks, in game.

## 2026-12-15: two read getters for the machine in use (#1285)

- [x] `src/SoilFertilityManager.lua`: `getSprayerView`, `getHarvestView`. `src/ui/SoilSprayerInfoPanel.lua`: `activeNutrientRows` (the 8 % filter, shared with draw).
- [x] Bar `SF-1285-machine_views_test.lua`; battery `mutate_sf_1285_machine_views.py`.
- [~] Owed: multiplayer client.
## 2026-12-15: catch-up docs for PRs #1267, #1270 and #1279
- [x] `src/network/NetworkEvents.lua`: `sfWriteSessionTail` and `sfReadSessionTail` on the batch and update events, values clamped to 0..1 with NaN handled (PR #1267).
- [x] `src/utils/SoilUtils.lua`: `getFieldByFarmlandId` by `farmland.id`; the three client paint call sites use it (PR #1270).
- [x] `src/SoilFertilityManager.lua`: `_soilActivated` set only on activate success; `src/settings/SoilSettingsGUI.lua`: `SoilEnable` short-circuits while running (PR #1279, issue #1277).

## 2026-12-16: catch-up docs for PRs #1253, #1254 and #1292-#1316

- [x] `SoilFertilitySystem.lua` and `Constants.lua`: drilling risky ground from 0.75 on the millimetre scale, old 0.5 without Seasonal Crop Stress's field water (PR #1253).
- [x] `CD15Day.lua` and `CD15Model.lua`: disease wet threshold 0.7 on the millimetre scale, old 0.75 fallthrough, weather fallback unchanged (PR #1254).
- [x] `SoilSettingsPanel.lua`: admin result strip, scrollbar proportions (PR #1292).
- [x] `SoilMapOverlay.lua` and `SoilMinimapLayer.lua`: reset-then-delete on unload (PR #1297).
- [x] `SoilFertilitySystem.lua` `_resolveCropAreaHa`: bound near-1ha polygon area (PR #1298).
- [x] `SoilMapOverlay.lua`: layer cycle wraps to Off (PR #1299).
- [x] `SoilTreatmentDialog.lua`: disease advice gated on a scout result; one new key in all 26 languages (PR #1303).
- [x] `SoilVersionDialog.lua` and its XML: live Read the Dirt chord line (PR #1307).
- [x] `SoilHUD.lua`: localized compaction label in Field Info Needs (PR #1308).
- [x] `Constants.lua` positions and `SoilSprayerInfoPanel.lua`: default placement clear of the key help (PR #1316).
- [~] Owed: in-game checks per each PR's TESTING row.

## 2026-12-17: catch-up docs for PRs #1295, #1300, #1301, #1311 and #1312

- [x] `src/hooks/HookManager.lua` (`installSprayerAreaHook`): the secondary replay skips a local unit that holds the pass product when `workAreaParameters.sprayVehicle` is nil, the engine's external fill (PR #1295).
- [x] `src/ui/SoilHUD.lua`: `SoilHUD.farmlandHasField` and its one-table cache; the farmland fallback of `detectCurrentFieldId` needs a field on that farmland (PR #1300).
- [x] `src/PositionalPH.lua` (`_phPassStrip`): per cell sub-step bank `field._phStripPending`, refused write sets `pass.held` for the current pass only (PR #1301).
- [x] `src/integrations/SoilTopographyBridge.lua`, `src/integrations/SoilStateLedgerBridge.lua` and `src/SoilFertilityManager.lua`: pending topography block kept while the cache is not initialized, `applyPending` after the rebuild, primary block kept while Soil is not initialized (PR #1311).
- [x] `src/MaterialDown.lua` (`pendingSaveEnvelope`), `src/integrations/SoilMaterialDownBridge.lua` (`saveStore` pending case), `src/SoilFertilityManager.lua` (`saveSoilData` never initialized branch) and `src/YardLadder.lua` (`reconcileRegisteredBales`) (PR #1312).
- [~] Owed: in-game checks per each PR's TESTING row; multiplayer.

## 2026-12-17: packed zone cells in the StateLedger block (#1275)

- [x] `src/SoilFertilitySystem.lua`: `packZoneCells`, `unpackZoneCells`, `ZONE_PACK_FORMAT`; `getSoilStateTable` writes `zonePacked`, `zonePackedCount` and `zonePackedFormat`; `applySoilStateTable` reads both shapes and marks `_zoneXmlFallback`; `_readZoneCellsXML` is the one reader the XML load and the fallback share.
- [x] `src/SoilFertilityManager.lua`: `_restoreZoneCellsFromXML`, called from the ledger branch of `loadSoilData`.
- [x] Bars: `stateledger_roundtrip_test.lua`, `SF-1275-zone_fallback_manager_test.lua`, `SF-1275-zone_ledger_path_test.lua`; battery `mutate_1275_zone_packed.py`.
- [ ] Known gap: the topography block (#1275, stop saving it) waits for an in-game check that the saved table is never applied.
- [~] Owed: the save and load time in game; a long packed string in one XML attribute in the engine; multiplayer.

## 2026-12-16: every fill type in the fertilizer categories gets a spray type

- [x] `HookManager.lua` `installSprayTypeEffectsHook`: category members added to the fertilizer slots, own-slot rule, late registration through `FillTypeManager.addFillTypeToCategory`.
- [~] Owed: in-game A/B with a custom fill type registered late; multiplayer.
- [ ] The base game FERTILIZER category contents are not read from a source; the exclusion list covers manure, digestate and lime.

## 2026-12-17: sfSprayerDebug console command

- [x] `src/main.lua` registers `sfSprayerDebug` on a table target; `ftNamesOf` prints name strings, index arrays and index sets.
- [ ] Owed: in-game run on a sprayer with spray types, to see a real `fillTypes` list and the swath width path.

## 2026-12-18: the narrow-tool N/P/K dot keeps a dose below one raw step

- [x] `SoilFertilitySystem.lua`: `_addStripBanked` (the organic matter bank, keyed by layer) and the N/P/K dot in `applyFertilizer` goes through it.
- [ ] Owed: an in-game check with a tool that has no boom line. The pH dot fallback write and the boom strip writes are unchanged.

## 2026-12-18: lime from a narrow tool moves the field's pH

- [x] `PositionalPH.lua` `_phApplyField` takes an optional `isTrueLime`; the narrow-tool pH dot in `SoilFertilitySystem.lua` `applyFertilizer` calls it at field scope.
- [ ] Owed: an in-game check with a tool that has no boom line (which shipped tools reach the dot is not measured). A local dose from the tool's width and travel is not built.

## 2026-12-18: the pH field report is the whole-parcel mean (#1304)

- [x] `PositionalPH.lua` `_ensurePHReport` and `_phReportIsCurrent`: the whole-parcel mean with the pixels the polygon read does not return counted at the frozen seed; the cache is keyed on the area, the grain and the seed.
- [ ] Owed: an in-game check at the current development, and a trace of the report path on a multiplayer client.

## 2026-12-18: the narrow-tool dot defers for as long as a boom pass is open

- [x] `SoilFertilitySystem.lua` `applyFertilizer`: the dot's `boomRecent` guard uses `PositionalPH.PASS_GAP_MS` (inclusive) instead of a fixed 500 ms, for all five layers.
- [ ] Owed: an in-game check with a boom sprayer that pauses for a few hundred milliseconds and resumes.

## 2026-12-19: a tedder pass over bare ground no longer reads every cell (#1322)

- [x] `GroundNativeObserver.lua` `prepare`: a pickup first calls `pickupFindsNothing`, one read of its type over `pickupProbeArea` (the oriented rectangle that holds every cell `envelopeCells` names). An empty answer, for an envelope the full path would read, gives a record with no cells. `envelopeCells` takes a `countOnly` flag so that check builds no tables.
- [ ] Owed: the same shortcut for the other machines that ask for a pickup every frame (windrower, mower) was not measured; the observer is shared, so they take it too, but only the tedder was driven in game.
- [ ] Known gap: with material in reach the full read still costs about 4 ms per frame on the tedder (development: 11 ms). Reading only the cells that hold the picked-up type is not built.

## 2026-12-20: windrower, mower and baler over a windrow read fewer cells (#1322)

- [x] `GroundNativeObserver.lua`: `typesPresent` (one read per other type over the probe rectangle), `readCell` takes the present set, `prepare` and `complete` skip empty cells after a pickup.
- [ ] Owed: multiplayer, other mower and baler models; a second run per side for the windrower.

## 2026-12-19: the moisture band refresh runs per field inside the daily batch (perf, #1276)

- [x] `SpatialNutrients:refreshAllBands` (every field, in the day-rollover frame) is replaced by `refreshFieldBands(sys, fieldId, field)`, called from the daily batch and `_drainDailyBatchSync` once per field, outside the repeat loop. Active set only. `onFieldOwnershipChanged` refreshes a bought field at once and `clearFieldBands` drops a sold field's bands (server only; an NPC-managed field stays active and keeps them).
- [x] `refreshBands` widens its grid step until the bounding box holds at most `MAX_SAMPLE_POINTS` (100) points.
- [x] Bar `SF-1276-band_refresh_batch_test.lua` (through `updateDailySoil`, `update(dt)`, `_drainDailyBatchSync` and `onFieldOwnershipChanged`); battery `mutate_1276_band_refresh.py`.
- [~] Not part of this change (decided on #1276): the spread refresh after a load, the cached band shapes `_snBandHull`, and a time budget for the daily batch.

## 2026-12-21: the cached band shapes follow the bands (#1346 item 1)

- [x] `SpatialNutrients.lua`: `_retireBandCache` from `refreshFieldBands` and `clearFieldBands` (now `clearFieldBands(soilSystem, field)`). Bar `SF-1346-band_cache_test.lua`; battery `mutate_1346_band_cache.py`.
- [ ] #1346 items 2 and 3: the spread refresh after a load, a measured time budget for the daily batch.

## 2026-12-19: the late-day drain of the daily soil batch runs by a clock budget (perf)

- [x] `_drainDailyBatchSync` (kept name) is called each frame by `update()` while a day waits in `_dailyDeferred`; it runs `DAILY_DRAIN_BUDGET_MS` (2 ms) and at most `DAILY_BATCH_SIZE` field passes (a field standing in for N days is N passes), at least one field, and keeps its cursor before each pass. `updateDailySoil` queues a day that arrives behind a pending batch with its day, season and repeat (`_startDeferredDay` starts it).
- [x] The normal batch loop stops at `DAILY_BUDGET_MS` (1 ms) or the pass cap. `_flushDailyBacklog` runs from `saveToXMLFile`.
- [x] Bar `SF-perf-daily_rollover_test.lua` (digest equal to a whole-batch oracle at four clock speeds, a stopped and a missing clock, a sleep through three nights, duplicates, the gap between two batches, a raising pass, the flush, a client); battery `mutate_perf_daily_rollover.py`.
- [~] Not done: a cap on the length of `_dailyDeferred`; the late drain still waits for no weed or host read (as the one-frame drain did).

## 2026-12-19: the growth step no longer reads every capture region in one frame

- [x] `ZoneYield.lua`: `_readPrecheck`, `_beginRead`, `_readSlice`, `_finishRead`, `_advanceReads`; `advanceJobs` runs the read stage first. `_queueFarmland` is gone. The SF-1206, SF-1128 and sf14 bars call `_advanceReads` after the step.
- [~] Owed: multiplayer client and host; a 16x map; the frozen-regrowth thaw test in `_finishRead` is still one unsliced call per farmland.
- [ ] Known gap: a harvest that cuts a field while its read is in progress is read as cut for the regions not yet visited.

## 2026-12-19: the fungicide catalog says what real products do (#1261)

- [x] `Constants.lua` (`DISEASE_CATEGORY_DEFAULT`, the catalog rows, the `ergot` category), `DiseaseSystem.lua` (`baseRate`, `recommend` `noControl`), `SoilFertilitySystem.lua` (no window at control 0 on `applyNamedFungicide` and `onFungicideAppliedDirect`), the four readers, two new text keys in all 27 translation files (English text in the others, marked [EN]).
- [ ] Owed: a Pro Staff issue for its disease flush, which still charges its fee for a `best` that does nothing; a Dairy Core issue for the herd penalty on lucerne verticillium (the pressure can no longer be controlled); translations of the two new keys.
