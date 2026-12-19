import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
const LUA = join(dirname(fileURLToPath(import.meta.url)), "lua");
// p2-selection.mjs - the single definition of the Lua selection each named P2 composite runs.
//
// Both composites import their runner arguments from here, and tools/test/p2b-store-gate.mjs asks
// each composite (`--list-selection`) what it would run and checks the two sets are the intended,
// independent ones. A selection that drifts is therefore a red control, not a silent change of what
// a green means.
//
//   P2-A   the accepted P2-A composite: every test that reaches src/maps/SoilValueMaps.lua, MINUS
//          the P2-B store gate bar. The P2-B bar names SoilValueMaps in its text, so the runner's
//          text selection pulls it in; it is excluded by its EXACT file name so the accepted P2-A
//          selection stays exactly the accepted P2-A selection and cannot go red for the store.
//   P2-B   the broader composite: every test that reaches the inventory selector, which is the two
//          adopted Phase 1 bars, the P2-A authority bar and the P2-B gate bar.
export const P2B_BAR = "SOIL-2M-P2B-fine_store_gate_test.lua";
export const P2A_LUA_ARGS = ["--loads", "src/maps/SoilValueMaps.lua", "--exclude-test", P2B_BAR];
// These composition tests reach the same inventory and store. Keep the
// historical isolated gates exact. The default full run exercises them all.
const COMPOSITION_TESTS = [
  "SOIL-2M-CDE-career-roundtrip_test.lua",
  "SOIL-2M-P2D-field_membership_test.lua",
  "SOIL-2M-P2D-legacy_load_winner_test.lua",
  "SOIL-2M-P2D-startup_owner_test.lua",
  "SOIL-2M-P2E-display_view_sync_test.lua",
  "SOIL-2M-NPK-staged-retry_test.lua",
  "SOIL-2M-legacy-byte-budget_test.lua",
  "SOIL-2M-P2E-held-kit-projection_test.lua",
  // E owns the native fine-grid display transport; keep it out of the C receipt/ownership composite.
  "SOIL-2M-P2E-production_view_owner_test.lua",
  "SOIL-2M-SPOT-shared_plan_gate_test.lua",
  "SOIL-2M-SPOT-stock_mineral_rig_test.lua",
  "SOIL-budget-refusal-observation_test.lua",
];
export const P2B_LUA_ARGS = ["--loads", "src/config/AuthorityDisposition.lua",
  ...COMPOSITION_TESTS.filter((name) => existsSync(join(LUA, name)) &&
    readFileSync(join(LUA, name), "utf8").includes("src/config/AuthorityDisposition.lua")).flatMap((name) => ["--exclude-test", name])];
//   P2-C   the receipt design, ownership event and direct pre-work permit files: every test that reaches src/grid/SoilFineGrid.lua, MINUS the two
//          adopted Phase 1 bars, P2-B store gate bar and the separate permanent-gate entry test. The P2-B composite already runs its own bar.
//          P2-C bar never names the P2-A or P2-B selector paths, so it can enter neither of those
//          selections; the exclusions below keep this third set to the new bar by EXACT file name, so a
//          green or red here means the receipt and nothing else.
export const P2C_BAR = "SOIL-2M-P2C-receipt_gate_test.lua";
//   The second P2-C file drives the REAL ownership event (HookManager to SoilFertilitySystem:onFieldOwnershipChanged)
//   into the fine-grid permission revision. It names the store on its load line and never a P2-A or P2-B selector
//   path, so it joins this set and neither accepted one.
export const P2C_OWNERSHIP_TEST = "SOIL-2M-P2C-ownership_event_test.lua";
export const P2C_PERMIT_TEST = "SOIL-2M-P2C-permit_boundary_test.lua";
export const P2C_FILES = [P2C_BAR, P2C_OWNERSHIP_TEST, P2C_PERMIT_TEST];
const P2C_EXCLUDED_CANDIDATES = [
  "SOIL-2M-P1-fine_grid_geometry_test.lua",
  "SOIL-2M-P1C-record_integrity_and_migration_test.lua",
  P2B_BAR,
  "RSF-F226-R8-permanent_gate_entry_spec_test.lua",
  "SOIL-2M-P2D-career_bundle_test.lua",
  "SOIL-2M-P2D-field_membership_test.lua",
  // The read-only crop diagnostic uses grid coordinates. The default
  // full run and crop-reader selection still exercise it.
  "SOIL-2M-SPOT-riverbend_semantic_crop_test.lua",
  // These independent controls are still included in the default full suite.
  "SOIL-work_trail_spot_authority_test.lua",
  "SOIL-map-window-diagnostic-dedupe_test.lua",
  ...COMPOSITION_TESTS,
];
// Exclude only named files present in this checkout and reached by the store selector.
export const P2C_EXCLUDED_BARS = [...new Set(P2C_EXCLUDED_CANDIDATES)].filter((name) => {
  const path = join(LUA, name);
  if (!existsSync(path)) return false;
  const text = readFileSync(path, "utf8");
  return text.includes("src/grid/SoilFineGrid.lua") || /^--!load:.*src\/main\.lua/m.test(text);
});
export const P2C_LUA_ARGS = ["--loads", "src/grid/SoilFineGrid.lua", ...P2C_EXCLUDED_BARS.flatMap((n) => ["--exclude-test", n])];
