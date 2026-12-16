// run-p2b.mjs - the named composite P2-B command (GO-20261128-BRIAN-SOIL-2M-P2B-RED-GATE).
//
// One command, every half of the P2-B proof, exits non-zero when any half does:
//   1. the Lua bars via the normal runner's --loads selection over the inventory selector: the two
//      adopted Phase 1 bars (128 named rows), the P2-A authority bar and the P2-B gate bar
//   2. the P2-A Node retirement gate (the six at-cutover paths stay live, AST-verified)
//   3. the P2-B Node gate (adoption provenance, module/load-line pairing, no live consumer)
// RED until the SoilFineGrid store exists: half 1 reports a named ABSENT row for every store
// contract. Halves 2 and 3 are green today and must stay green: they are the activation barrier.
// The full suite (run-tests.mjs with no --loads) also invokes both Node gates mandatorily; this
// composite exists so slice work can run exactly the P2-B proof by name:
//   node tools/test/run-p2b.mjs
// The Lua selection comes from p2-selection.mjs, the same module run-p2a.mjs uses, and the P2-B
// Node gate checks the two selections are the intended independent sets. `--list-selection`
// prints what this composite would run and exits 0.
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { P2B_LUA_ARGS } from "./p2-selection.mjs";
import { P2_STAGE } from "./p2-stage.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const run = (label, args) => {
  console.log("=== " + label + " ===");
  const r = spawnSync(process.execPath, args, { stdio: "inherit" });
  return r.status === 0;
};

if (process.argv.includes("--list-selection")) {
  const r = spawnSync(process.execPath, [join(HERE, "run-tests.mjs"), ...P2B_LUA_ARGS, "--list-selection"], { stdio: "inherit" });
  process.exit(r.status === 0 ? 0 : 1);
}

if (P2_STAGE === "foundation") {
  console.error("P2-B requires the store phase; current 2 m stage is foundation.");
  process.exit(1);
}

const luaOk = run("P2-B Lua bars (via the runner's --loads selection)",
  [join(HERE, "run-tests.mjs"), ...P2B_LUA_ARGS, "--require-phase-bars"]);
const p2aOk = run("P2-A Node retirement gate (activation barrier: six at-cutover paths)",
  [join(HERE, "p2a-retirement-gate.mjs")]);
const p2bOk = run("P2-B Node gate (provenance, pairing, no live consumer)",
  [join(HERE, "p2b-store-gate.mjs")]);

console.log("\nP2-B composite: Lua " + (luaOk ? "PASS" : "FAIL") +
  ", P2-A Node " + (p2aOk ? "PASS" : "FAIL") +
  ", P2-B Node " + (p2bOk ? "PASS" : "FAIL"));
process.exit(luaOk && p2aOk && p2bOk ? 0 : 1);
