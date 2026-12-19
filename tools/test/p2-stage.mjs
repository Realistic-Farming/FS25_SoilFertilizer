import { existsSync } from "node:fs";
import { join } from "node:path";
// Explicit review stage. Later slices advance this with their source and load lines.
export const P2_STAGE = "integrated";
export const STORE = "src/grid/SoilFineGrid.lua";
export const RECEIPT = "src/grid/SoilApplicationReceipt.lua";
export const STORE_BARS = [
  "SOIL-2M-P1-fine_grid_geometry_test.lua",
  "SOIL-2M-P1C-record_integrity_and_migration_test.lua",
  "SOIL-2M-P2B-fine_store_gate_test.lua",
];
export const RECEIPT_BARS = [
  "SOIL-2M-P2C-receipt_gate_test.lua",
  "SOIL-2M-P2C-ownership_event_test.lua",
  "SOIL-2M-P2C-permit_boundary_test.lua",
];
if (!["foundation", "store", "receipt", "integrated"].includes(P2_STAGE)) throw new Error("Unknown 2 m stage");
export function deferredBar(name) {
  if (P2_STAGE === "foundation" && STORE_BARS.includes(name)) return STORE;
  if (P2_STAGE !== "receipt" && P2_STAGE !== "integrated" && RECEIPT_BARS.includes(name)) return RECEIPT;
  return null;
}
// A missing module must not silently turn an implemented stage back into a
// deferred one. The individual gates separately check wiring and consumers.
export function assertStage(root) {
  for (const [path, required] of [[STORE, P2_STAGE !== "foundation"], [RECEIPT, P2_STAGE === "receipt" || P2_STAGE === "integrated"]]) {
    if (existsSync(join(root, path)) !== required)
      throw new Error("2 m stage " + P2_STAGE + " has inconsistent module " + path);
  }
}
