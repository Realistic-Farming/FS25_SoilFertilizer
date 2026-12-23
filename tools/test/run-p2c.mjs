// run-p2c.mjs - the named composite P2-C command (QUEUE-20261130-BRIAN-SOIL-2M-P2C-CHECKPOINT).
//
// One command, every half of the P2-C design/test checkpoint, exits non-zero when any half does:
//   1. the Lua half via the normal runner's --loads selection: the three P2-C files alone,
//      tools/test/lua/SOIL-2M-P2C-receipt_gate_test.lua (the receipt) and SOIL-2M-P2C-ownership_event_test.lua
//      (the real ownership event reaching the fine-grid permission revision); the Phase 1 bars and the P2-B
//      bar are excluded by exact file name, see p2-selection.mjs
//   2. the P2-A Node retirement gate (the six at-cutover paths stay live, AST-verified)
//   3. the P2-B Node gate (adoption provenance, pairing, no live consumer of the store)
//   4. the P2-C Node gate (bar hygiene, fault-map coverage, selection independence, no live consumer
//      of the receipt, the 2M-P2CDE-ACTIVATION barrier text)
// RED until the SoilApplicationReceipt module exists AND the ownership event reaches the store: half 1 reports a
// named ABSENT row for every receipt contract and a REAL row for each ownership case the shipped hook fails, and
// the reference models, the controls and every fault model stay green. Halves
// 2, 3 and 4 are green today and must stay green: they are the activation barrier.
//   node tools/test/run-p2c.mjs
// `--list-selection` prints what this composite would run and exits 0.
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { P2C_LUA_ARGS } from "./p2-selection.mjs";
import { P2_STAGE } from "./p2-stage.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const run = (label, args) => {
  console.log("=== " + label + " ===");
  const r = spawnSync(process.execPath, args, { stdio: "inherit" });
  return r.status === 0;
};

if (process.argv.includes("--list-selection")) {
  const r = spawnSync(process.execPath, [join(HERE, "run-tests.mjs"), ...P2C_LUA_ARGS, "--list-selection"], { stdio: "inherit" });
  process.exit(r.status === 0 ? 0 : 1);
}

if (P2_STAGE !== "receipt" && P2_STAGE !== "integrated") {
  console.error("P2-C requires the receipt phase; current 2 m stage is " + P2_STAGE + ".");
  process.exit(1);
}

const luaOk = run("P2-C Lua bar (via the runner's --loads selection)",
  [join(HERE, "run-tests.mjs"), ...P2C_LUA_ARGS, "--require-phase-bars"]);
const p2aOk = run("P2-A Node retirement gate (activation barrier: six at-cutover paths)",
  [join(HERE, "p2a-retirement-gate.mjs")]);
const p2bOk = run("P2-B Node gate (provenance, pairing, no live consumer of the store)",
  [join(HERE, "p2b-store-gate.mjs")]);
const p2cOk = run("P2-C Node gate (bar hygiene, fault map, ownership test, layer domain, selection, no live consumer of the receipt)",
  [join(HERE, "p2c-receipt-gate.mjs")]);

console.log("\nP2-C composite: Lua " + (luaOk ? "PASS" : "FAIL") +
  ", P2-A Node " + (p2aOk ? "PASS" : "FAIL") +
  ", P2-B Node " + (p2bOk ? "PASS" : "FAIL") +
  ", P2-C Node " + (p2cOk ? "PASS" : "FAIL"));
process.exit(luaOk && p2aOk && p2bOk && p2cOk ? 0 : 1);
