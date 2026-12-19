# 2 m foundation review boundary

This foundation adds the authority inventory and phase-specific test entry points. Runtime storage lands in the store phase. Application receipts land in the receipt and integrated phases.

The ordinary foundation suite runs P2-A and reports later-stage Lua tests as deferred. The optional P2-B and P2-C inventory checks remain available in their owning phases. The named composites fail if the current stage does not support the required tests. Integrated builds run all three gates.

The inventory describes existing readers, writers and storage alongside the planned changes. The gates check layer coverage and selected invariants against `SoilValueMaps.LAYER_DEFS`. They also check declared retirements and native-map references against source. Grain, persistence and every writer or reader are not independently verified by these checks.

Legacy value-map pixels are typically 2 m and are 4 m on 16x maps. The authority test reads `unknownRaw` directly from the layer registry. It requires those layers to preserve the unknown state by refusing interpolation, including disease pressure and material wetness.
