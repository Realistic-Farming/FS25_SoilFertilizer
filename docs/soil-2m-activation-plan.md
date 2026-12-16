# 2 m foundation review boundary

This note describes only the reviewed foundation head `c638222946b6ab3e2a72aafe0b73a2cf9bc6ae07`, based on development `14c966661d7e7f0d509589884bd55866044f0157`. It is a test-and-review foundation; it does not contain the runtime fine-grid store or application receipt. Their bars are deferred to the store and receipt stages, where the named P2 composites are responsible for running them.

## What this head establishes

- `AuthorityDisposition.lua` records reviewed expectations for legacy values, map layers and retirements. Its rows are an inventory aid, not proof that every writer, grain and save/load claim is mechanically checked.
- The reviewed head's P2-A, P2-B and P2-C Node gates pass. The P2-A Lua selection is 76 files and 5,505 assertions. The full Lua run reported 14,248 passing assertions; its only abort was `om_213_organic_premium_test.lua`, which requires the sibling MarketDynamics checkout. No in-game or multiplayer test applies to this test-only stage.
- Swatty's review sampled 11 referenced P2-B writer/reader functions and about the first 330 lines of the 1,239-line P2-A gate. The 7,122-line P2-B gate and 5,530-line P2-C gate were sampled rather than read in full. Treat that as a bounded review, not a complete source audit.
- Six of seven newly added Lua bars are deferred at this stage. Dedicated `run-p2a.mjs`, `run-p2b.mjs` and `run-p2c.mjs` commands define the phase-specific checks. A general focused `--loads` run may report deferred bars as skipped; a named phase run must fail if its enrolled bar or owner is missing.

## Inventory and sentinel limits

The disposition inventory's checked scope is not universal. The reviewed controls mechanically check native-map rows and retirements; they do not prove every declared writer function, cell grain, or save/load disposition. In the review, changing the N/P/K/OM writer to a nonexistent function, changing nitrogen grain to `40 m zone`, and changing nitrogen save/load status to `not-persisted` survived the P2-A checks. Do not describe those fields as AST-derived or fully checked unless the gate is extended and those mutations fail.

Every layer row says `2 m cell`, while `SoilValueMaps` supports a 16x map at 4 m per pixel. `diseasePressure` and `materialWetness` also use `unknownRaw` sentinels. Unknown is a state, so a linear interpolation rule must not interpolate through that sentinel. Keep these as explicit inventory limits until the phase that owns the relevant implementation adds source-backed checks.

## Phase boundary

The foundation suite keeps P2-A retirement checks. P2-B store inventory is run by the store composite, and P2-C receipt inventory by the receipt composite; neither broad inventory runs as an unconditional foundation-suite check. Each composite still fails closed when its phase prerequisites or required bars are absent. The activation decision remains held until the relevant save, ownership, receipt and view contracts are independently accepted.
