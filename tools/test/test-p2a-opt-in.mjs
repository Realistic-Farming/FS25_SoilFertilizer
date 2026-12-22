// Run with node tools/test/test-p2a-opt-in.mjs. Use the real entry points,
// with just the 2 m phase bars in an isolated checkout beneath node_modules' parent.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "../..");
const root = mkdtempSync(join(here, ".p2a-opt-in-"));
const suite = join(root, "tools/test");

function run(entry, status) {
  const child = spawnSync(process.execPath, [join(suite, entry)], { cwd: root, encoding: "utf8" });
  if (child.error) throw child.error;
  const log = child.stdout + child.stderr;
  console.log(entry, "exit", child.status, log.split(/\r?\n/).filter(line =>
    /FAIL  |P2-A composite:|passed, \d+ failed across/.test(line)).join("\n"));
  assert.equal(child.status, status, log.slice(-1500));
  return log;
}

try {
  for (const file of readdirSync(repo).filter(f => f === "src" || /\.(xml|lua)$/.test(f))) {
    cpSync(join(repo, file), join(root, file), { recursive: true });
  }
  for (const file of readdirSync(here).filter(f => /\.(mjs|json)$/.test(f))) {
    cpSync(join(here, file), join(suite, file));
  }
  // The integrated receipt tests load the planner from test fixtures.
  cpSync(join(here, "fixtures"), join(suite, "fixtures"), { recursive: true });
  cpSync(join(here, "lua"), join(suite, "lua"), {
    recursive: true,
    filter: path => !path.endsWith("_test.lua") || /^SOIL-2M-P[12][ABC]?-/.test(basename(path)),
  });

  run("p2a-retirement-gate.mjs", 0);
  const path = join(root, "src/NeighbourCrossing.lua");
  const source = readFileSync(path, "utf8");
  const cue = "local cell = other.zoneData and other.zoneData[cellKey]";
  assert.equal(source.split(cue).length, 2);
  writeFileSync(path, source.replace(cue, "local cell = nil"));

  const ordinary = run("run-tests.mjs", 0);
  assert.match(ordinary, /SOIL-2M-P2A-authority_disposition_gate_test\.lua/);
  assert.doesNotMatch(ordinary, /P2-A retirement gate/i);
  const named = run("run-p2a.mjs", 1);
  assert.match(named, /P2-A composite: Lua PASS, Node FAIL/);
  for (const log of [named, run("p2a-retirement-gate.mjs", 1)]) {
    assert.match(log, /FAIL  .*NeighbourCrossing/);
  }
  console.log("PASS default Lua retained, explicit retirement checks reject missing legacy read");
} finally {
  rmSync(root, { recursive: true, force: true });
}
