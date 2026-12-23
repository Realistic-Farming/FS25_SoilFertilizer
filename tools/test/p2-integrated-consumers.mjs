// The integrated D/E tree has reviewed save, view and spot consumers.
// Count AST references by relative path and kind so comments and line shifts
// do not alter the contract. The gates still scan the entire tree and reject
// parse errors. Before the complete D/E wiring exists, require zero consumers.
// This inventory does not authorize gameplay activation.
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { P2_STAGE } from "./p2-stage.mjs";

const HERE = dirname(fileURLToPath(import.meta.url));
const manifest = JSON.parse(readFileSync(join(HERE, P2_STAGE === "integrated" ? "p2-scoped-consumers.json" : "p2-integrated-consumers.json"), "utf8"));
const INTEGRATED_WIRING = [
  "src/grid/SoilFineGridSave.lua",
  "src/grid/SoilFineGridMissionOwner.lua",
  "src/grid/SoilApplicationReceipt.lua",
  "src/network/SoilFineGridViewOwner.lua",
];

export function referenceInventory(hits) {
  const inventory = {};
  for (const hit of hits) {
    const m = /^(.*):\d+ \(([^)]+)\)$/.exec(hit);
    if (!m) throw new Error("invalid scanner reference: " + hit);
    const [, path, kind] = m;
    const kinds = inventory[path] ?? (inventory[path] = {});
    kinds[kind] = (kinds[kind] ?? 0) + 1;
  }
  return inventory;
}

export function verifyIntegratedConsumers(root, gate, actual, mainOrder) {
  const spec = manifest.gates[gate];
  if (!spec) return ["missing integrated consumer contract: " + gate];
  const order = Array.isArray(mainOrder) ? mainOrder : [];
  const integrated = INTEGRATED_WIRING.every((path) => order.filter((p) => p === path).length === 1);
  if (P2_STAGE === "integrated") {
    const required = [...INTEGRATED_WIRING, "src/grid/SoilFineGrid.lua",
      "src/target/SoilSpotCycleCapture.lua", "src/target/SoilSpotIncidentJournal.lua",
      "src/grid/SoilSpotGeometry.lua", "src/grid/SoilSpotNativePainter.lua",
      "src/target/SoilSpotAuthority.lua", "src/network/SoilFineGridViewSync.lua",
      "src/ground/SoilNativeSave.lua", "src/save/SoilScalarSnapshot.lua"];
    const missing = required.filter((path) => order.filter((p) => p === path).length !== 1);
    if (missing.length) return ["scoped C/D/E wiring missing or duplicated: " + missing.join(", ")];
    if (order.indexOf("src/target/SoilSpotIncidentJournal.lua") > order.indexOf("src/grid/SoilApplicationReceipt.lua"))
      return ["incident journal must load before receipt"];
  }
  if (!integrated) return actual.length === 0 ? [] : ["pre-integration consumers: " + actual.join(", ")];

  const got = referenceInventory(actual);
  const problems = [];
  for (const path of new Set([...Object.keys(spec), ...Object.keys(got)])) {
    const wantKinds = spec[path] ?? {}, gotKinds = got[path] ?? {};
    for (const kind of new Set([...Object.keys(wantKinds), ...Object.keys(gotKinds)])) {
      const want = wantKinds[kind] ?? 0, count = gotKinds[kind] ?? 0;
      if (want !== count) problems.push(path + " (" + kind + "): " + count + " expected " + want);
    }
  }
  return problems;
}
