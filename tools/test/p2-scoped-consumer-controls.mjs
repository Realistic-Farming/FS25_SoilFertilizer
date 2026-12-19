import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { verifyIntegratedConsumers } from "./p2-integrated-consumers.mjs";
const spec = JSON.parse(readFileSync(new URL("./p2-scoped-consumers.json", import.meta.url), "utf8"));
const order = [
  "src/grid/SoilFineGridSave.lua", "src/grid/SoilFineGridMissionOwner.lua",
  "src/target/SoilSpotIncidentJournal.lua", "src/grid/SoilApplicationReceipt.lua", "src/network/SoilFineGridViewOwner.lua",
  "src/grid/SoilFineGrid.lua", "src/target/SoilSpotCycleCapture.lua",
  "src/grid/SoilSpotGeometry.lua",
  "src/grid/SoilSpotNativePainter.lua", "src/target/SoilSpotAuthority.lua",
  "src/network/SoilFineGridViewSync.lua", "src/ground/SoilNativeSave.lua",
  "src/save/SoilScalarSnapshot.lua"
];
let count = 0;
for (const gate of ["p2b", "p2c"]) {
  const hits = Object.entries(spec.gates[gate]).flatMap(([path, kinds]) =>
    Object.entries(kinds).flatMap(([kind, n]) => Array(n).fill(path + ":1 (" + kind + ")")));
  const check = (h, o = order) => verifyIntegratedConsumers(".", gate, h, o);
  assert.deepEqual(check(hits), []); count++;
  assert.ok(check([...hits, "src/extra/Unapproved.lua:8 (identifier)"]).length); count++;
  assert.ok(check(hits.slice(1)).length); count++;
  assert.ok(check([...hits, hits[0]]).length); count++;
  assert.ok(check(hits, order.filter(p => p !== "src/ground/SoilNativeSave.lua")).length); count++;
  assert.ok(check(hits, [...order, "src/grid/SoilApplicationReceipt.lua"]).length); count++;
  const reversed = [...order]; const a = reversed.indexOf("src/target/SoilSpotIncidentJournal.lua");
  const b = reversed.indexOf("src/grid/SoilApplicationReceipt.lua");
  [reversed[a], reversed[b]] = [reversed[b], reversed[a]];
  assert.ok(check(hits, reversed).length); count++;
}
console.log("Scoped inventory controls: " + count + " passed");
