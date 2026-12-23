# 2 m foundation review boundary

This foundation adds the authority inventory and phase-specific test entry points. Runtime storage lands in the store phase. Application receipts land in the receipt and integrated phases.

The default suite runs the P2-A Lua authority test and defers later Lua tests until their phases. Run `node tools/test/run-p2a.mjs` explicitly for the P2-A retirement scan and at the 2 m cutover. The default suite still enforces the P2-B and P2-C Node checks in their owning phases. Named composites fail if the current stage lacks a required test.

Run `node tools/test/test-p2a-opt-in.mjs` to check both entry points against an isolated change to a legacy read.

The inventory describes existing readers, writers and storage alongside the planned changes. The gates check layer coverage and selected invariants against `SoilValueMaps.LAYER_DEFS`. They also check declared retirements and native-map references against source. Grain, persistence and every writer or reader are not independently verified by these checks.

Legacy value-map pixels are typically 2 m and are 4 m on 16x maps. The authority test reads `unknownRaw` directly from the layer registry. It requires those layers to preserve the unknown state by refusing interpolation, including disease pressure and material wetness.
