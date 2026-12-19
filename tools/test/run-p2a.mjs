// run-p2a.mjs - the named composite P2-A command (RF-SOIL-2M-P2A-NODE-BOUNDARY-CORRECTION).
//
// One command, both halves of the P2-A proof, exits non-zero when either half does:
//   1. the Lua gate bar via the normal runner's --loads selection over SoilValueMaps
//   2. the Node retirement gate (runtime-enumerated, AST-verified)
// The full suite (run-tests.mjs with no --loads) ALSO invokes the Node gate mandatorily; this
// composite exists so slice work can run exactly the P2-A proof by name:
//   node tools/test/run-p2a.mjs
// The Lua selection is the accepted P2-A selection, defined once in p2-selection.mjs: the P2-B
// store gate bar is excluded by exact file name, so this composite does not go red for a store
// the P2-A slice never asked for. `--list-selection` prints what it would run and exits 0.
import { spawnSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { P2A_LUA_ARGS } from "./p2-selection.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const run = (label, args) => {
  console.log("=== " + label + " ===");
  const r = spawnSync(process.execPath, args, { stdio: "inherit" });
  return r.status === 0;
};

if (process.argv.includes("--list-selection")) {
  const r = spawnSync(process.execPath, [join(HERE, "run-tests.mjs"), ...P2A_LUA_ARGS, "--list-selection"], { stdio: "inherit" });
  process.exit(r.status === 0 ? 0 : 1);
}

const luaOk = run("P2-A Lua gate (via the runner's --loads selection, P2-B bar excluded by exact name)",
  [join(HERE, "run-tests.mjs"), ...P2A_LUA_ARGS, "--require-phase-bars"]);
const nodeOk = run("P2-A Node retirement gate",
  [join(HERE, "p2a-retirement-gate.mjs")]);

console.log("\nP2-A composite: Lua " + (luaOk ? "PASS" : "FAIL") +
  ", Node " + (nodeOk ? "PASS" : "FAIL"));
process.exit(luaOk && nodeOk ? 0 : 1);
